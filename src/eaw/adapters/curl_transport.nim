## The libcurl transport of Elephant Ass Wiper.
##
## The HTTP acquisition must be bounded WHILE IT RUNS. The synchronous
## client of the standard library parses the response body into a buffer
## before it hands the response over, so the size and the deadline of the
## body can only be checked AFTER the transport already acquired it. A
## server that never answers, or one that streams forever, therefore
## consumes the whole budget of the caller (B-R05).
##
## libcurl provides the mechanisms that the contract needs:
##
##  * ``CURLOPT_CONNECTTIMEOUT_MS`` bounds the connection establishment
##    independently of the total transfer budget;
##  * ``CURLOPT_TIMEOUT_MS`` bounds the WHOLE transfer, including the
##    response headers and the body;
##  * ``CURLOPT_WRITEFUNCTION`` receives the body in chunks WHILE the
##    response is being received, so the size bound can ABORT the transfer
##    at the bound instead of buffering the whole body first;
##  * ``CURLOPT_SSL_VERIFYPEER`` and ``CURLOPT_SSL_VERIFYHOST`` establish
##    the certificate and the hostname verification;
##  * ``CURLOPT_FOLLOWLOCATION`` stays disabled, so a redirect is never
##    followed;
##  * ``CURLOPT_PROTOCOLS`` restricts the transfer to HTTP and HTTPS.
##
## The compression is PROHIBITED: the exporter publishes a plain text
## exposition, and a decompression subsystem would enlarge the attack
## surface without any operational need (B-R05).
##
## The binding is deliberately minimal and it is the ONLY place in the tree
## that talks to libcurl. The rest of EAW remains Nim. The variadic
## ``curl_easy_setopt`` is invoked from a small C shim, because a Nim
## ``importc`` declaration cannot reproduce the variadic ABI that libcurl
## expects.

{.passL: "-lcurl".}
{.compile: "curl_shim.c".}

type
  CURLcode* = cint

  CurlResult* = object
    ## The result of one transfer, as the shim reports it.
    code*: CURLcode
      ## The libcurl error code. Zero means success.
    status*: clong
      ## The HTTP status code, when one was received.
    received*: culong
      ## The number of bytes that the transport delivered.
    overflowed*: bool
      ## True when the body bound aborted the transfer AT the bound.

  CurlShimResult = object
    code*: cint
    status*: clong
    received*: culong
    overflowed*: culong
    rejectedEncoding*: cint
    peerAddress*: array[64, char]

proc eaw_curl_perform(url: cstring; connectTimeoutMs: clong;
                      totalTimeoutMs: clong; bodyLimit: clong;
                      acceptEncoding: cstring; caBundle: cstring;
                      bodyOut: ptr ptr char;
                      bodyLengthOut: ptr culong): CurlShimResult
  {.importc: "eaw_curl_perform", cdecl.}

proc eaw_curl_version(): cstring {.importc: "eaw_curl_version", cdecl.}

proc eaw_curl_has_async_dns(): cint {.importc: "eaw_curl_has_async_dns", cdecl.}

proc eaw_curl_has_synchronous_resolver(): cint
  {.importc: "eaw_curl_has_synchronous_resolver", cdecl.}

proc eaw_curl_resolver_backend(): cstring
  {.importc: "eaw_curl_resolver_backend", cdecl.}

proc eaw_curl_free_body(body: ptr char) {.importc: "eaw_curl_free_body", cdecl.}

const
  # The libcurl error codes that the adapter distinguishes. They are the
  # stable public ABI of libcurl.
  CURLE_OK* = 0
  CURLE_UNSUPPORTED_PROTOCOL* = 1
  CURLE_URL_MALFORMAT* = 3
  CURLE_COULDNT_RESOLVE_HOST* = 6
  CURLE_COULDNT_CONNECT* = 7
  CURLE_SSL_CONNECT_ERROR* = 35
  CURLE_ABORTED_BY_CALLBACK* = 42
  CURLE_OPERATION_TIMEDOUT* = 28
  CURLE_SSL_CACERT_BADFILE* = 77
  CURLE_PEER_FAILED_VERIFICATION* = 60
  CURLE_SSL_CIPHER* = 59
  CURLE_GOT_NOTHING* = 52
  CURLE_SEND_ERROR* = 55
  CURLE_RECV_ERROR* = 56
  CURLE_FILESIZE_EXCEEDED* = 63
  CURLE_HTTP* = 22
  CURLE_FAILED_INIT* = 2
  CURLE_WRITE_ERROR* = 23

proc libcurlAvailable*(): bool =
  ## Whether the libcurl runtime can be used.
  ##
  ## The adapter REFUSES to run without it. A silent fallback to an
  ## unbounded transport would defeat the acquisition contract (B-R05).
  let version = eaw_curl_version()
  version != nil and version != ""

proc libcurlVersion*(): string =
  ## The version of the linked libcurl.
  let version = eaw_curl_version()
  if version.isNil:
    return ""
  $version

proc libcurlResolverCapability*(): string =
  ## The resolver capability of the linked libcurl.
  ##
  ## The capability is READ from the linked library and never assumed. The
  ## predecessor returned a CONSTANT explanatory string, which asserted a
  ## universal total deadline guarantee that the library does not provide:
  ## with ``CURLOPT_NOSIGNAL`` and a SYNCHRONOUS resolver, the name
  ## resolution cannot be interrupted by the deadline (B-R10).
  ##
  ## The report therefore states the ACTUAL capability: whether the linked
  ## resolver runs the resolution asynchronously, and how many name servers
  ## it uses. An asynchronous resolver is INTERRUPTIBLE by the total
  ## deadline; a synchronous one is not.
  let asynchronous = eaw_curl_has_async_dns() != 0
  let synchronous = eaw_curl_has_synchronous_resolver() != 0
  var report = "the linked libcurl "
  report.add libcurlVersion()
  if asynchronous:
    report.add " resolves names asynchronously, so the total deadline " &
      "interrupts a name resolution"
  elif synchronous:
    report.add " resolves names synchronously, so a name resolution is " &
      "not interrupted by the total deadline; an acquisition therefore " &
      "addresses the exporter by its Pod IP"
  else:
    report.add " reports an unknown resolver capability"
  let backend = eaw_curl_resolver_backend()
  if not backend.isNil and backend.len > 0:
    report.add "; the resolver backend is " & $backend
  result = report

proc curlPerform*(url: string; connectTimeoutMs: int; totalTimeoutMs: int;
                  bodyLimit: int; acceptEncoding: string;
                  caBundle: string = ""):
                  (CURLcode, string, int, int, bool, bool, string) =
  ## Performs ONE bounded HTTP GET.
  ##
  ## The result is (code, body, statusCode, bytesReceived, overflowed,
  ## rejectedEncoding, peerAddress). The body is bounded DURING the
  ## transfer, and the transfer itself carries an independent connection
  ## deadline and an independent total deadline.
  ##
  ## The body is always released, so a failed transfer cannot leak the
  ## buffer that it allocated (B-R05).
  ##
  ## The last result reports that the peer announced a COMPRESSED
  ## response. The compression is prohibited, so such a response is
  ## rejected and never decompressed (B-R12).
  ##
  ## The peer address is the address that the peer actually answered on.
  ## It is empty when the transfer failed, because there was no peer
  ## (B-R04).
  var bodyPointer: ptr char = nil
  var bodyLength: culong = 0
  let urlPointer = url.cstring
  let encodingPointer = acceptEncoding.cstring
  let caBundlePointer = caBundle.cstring
  let shim = eaw_curl_perform(urlPointer, clong(connectTimeoutMs),
    clong(totalTimeoutMs), clong(bodyLimit), encodingPointer, caBundlePointer,
    addr bodyPointer, addr bodyLength)
  var body = ""
  if bodyPointer != nil:
    body = newString(int(bodyLength))
    if bodyLength > 0:
      copyMem(addr body[0], bodyPointer, int(bodyLength))
    # The body was allocated by the C library, so it is released by the C
    # library. Releasing it with the allocator of the Nim runtime would
    # corrupt the heap of the process (B-R05).
    eaw_curl_free_body(bodyPointer)
  var peer = ""
  var peerLength = 0
  while peerLength < shim.peerAddress.len - 1 and
        shim.peerAddress[peerLength] != '\0':
    peerLength += 1
  if peerLength > 0:
    peer = newString(peerLength)
    copyMem(addr peer[0], addr shim.peerAddress[0], peerLength)
  (CURLcode(shim.code), body, int(shim.status), int(shim.received),
    shim.overflowed != 0, shim.rejectedEncoding != 0, peer)
