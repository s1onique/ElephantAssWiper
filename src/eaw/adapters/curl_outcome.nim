## The classification of the libcurl error codes.
##
## The transport reports a libcurl error code, and the acquisition
## vocabulary of EAW reports what the evidence MEANS. The two are not the
## same thing: a peer that failed the certificate verification is a
## REJECTION, and a connection that was refused is UNAVAILABLE, and
## neither of them is an empty exposition (B-R05).
##
## The classification lives in its own module because the transport module
## is about the mechanics of the transfer, and the vocabulary belongs to
## the acquisition.

import ./curl_transport

type
  CurlFailure* = enum
    ## The meaning of a libcurl error code for the acquisition.
    cfNone
      ## The transfer succeeded.
    cfUnavailable
      ## The exporter could not be reached.
    cfTimeout
      ## The deadline expired before the response arrived.
    cfTlsRejected
      ## The TLS verification rejected the peer.
    cfTooLarge
      ## The body exceeded the configured bound.
    cfProtocol
      ## The URL or the protocol was refused.
    cfTransport
      ## The transfer failed for another reason.

proc classifyCurlFailure*(code: CURLcode): CurlFailure =
  ## Maps a libcurl error code onto the acquisition vocabulary.
  ##
  ## The mapping is EXPLICIT: an unknown code is a transport failure, and
  ## it is never silently treated as a success or as an empty result
  ## (B-R05).
  case code
  of CURLE_OK:
    cfNone
  of CURLE_OPERATION_TIMEDOUT, CURLE_GOT_NOTHING, CURLE_RECV_ERROR,
     CURLE_SEND_ERROR:
    # The deadline expired, or the peer stopped answering.
    cfTimeout
  of CURLE_COULDNT_CONNECT, CURLE_COULDNT_RESOLVE_HOST:
    # The exporter could not be reached at all.
    cfUnavailable
  of CURLE_SSL_CONNECT_ERROR, CURLE_PEER_FAILED_VERIFICATION,
     CURLE_SSL_CACERT_BADFILE, CURLE_SSL_CIPHER:
    # The certificate or the hostname verification refused the peer.
    cfTlsRejected
  of CURLE_WRITE_ERROR, CURLE_ABORTED_BY_CALLBACK, CURLE_FILESIZE_EXCEEDED:
    # The write callback aborted the transfer at the bound. libcurl
    # reports a SHORT write as ``CURLE_WRITE_ERROR`` (23), and it reports
    # an explicit abort as ``CURLE_ABORTED_BY_CALLBACK`` (42). Both are
    # the body bound stopping the transfer (B-R05).
    cfTooLarge
  of CURLE_URL_MALFORMAT, CURLE_UNSUPPORTED_PROTOCOL:
    # The URL or the protocol is not acceptable.
    cfProtocol
  else:
    cfTransport

proc describeCurlFailure*(failure: CurlFailure): string =
  ## A short, sanitized explanation of a transport failure.
  ##
  ## The explanation never carries the URL, so a credential in an
  ## authority can never reach a log or an output document (W2).
  case failure
  of cfNone: "the transfer succeeded"
  of cfUnavailable: "the metrics exporter could not be reached"
  of cfTimeout: "the metrics acquisition exceeded its deadline"
  of cfTlsRejected: "the TLS verification rejected the metrics exporter"
  of cfTooLarge: "the metrics body exceeded the configured bound"
  of cfProtocol: "the metrics endpoint is not an acceptable HTTP URL"
  of cfTransport: "the metrics transfer failed"
