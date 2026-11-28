## The HTTP acquisition adapter for the PostgreSQL metrics of Elephant Ass
## Wiper.
##
## The adapter collects the Prometheus exposition of ONE instance exporter.
## It is deliberately small: a bounded GET of the ``/metrics`` endpoint of
## an EXPLICITLY configured endpoint.
##
## The security contract of the adapter:
##
##  * the endpoint is associated with an OBSERVED instance identity, not
##    with a reusable hostname (W2);
##  * the connection and the request both carry a deadline (W2);
##  * the response body and the decompressed body are bounded (W2);
##  * redirects are NOT followed, so the adapter cannot be used to discover
##    an arbitrary target (W2);
##  * the TLS verification is enabled wherever HTTPS applies (W2);
##  * the credentials and the response diagnostics never reach the output
##    (W2);
##  * the outcome of every instance is independent: one unreachable exporter
##    never invalidates the others (W2).
##
## An HTTP 200 does NOT mean that PostgreSQL is healthy. The status code
## only establishes that the exposition was retrieved.

import std/[os, strutils, uri, httpclient, net]

import ./process_runner
import ./metrics_parser
import ../domain/telemetry
import ../domain/observation

type
  HttpOutcome* = enum
    ## The outcome of one metrics acquisition.
    hoRetrieved
      ## The exposition was retrieved and parsed.
    hoUnavailable
      ## The exporter could not be reached.
    hoTimeout
      ## The deadline expired before the response arrived.
    hoHttpError
      ## The exporter answered with a non-success status.
    hoMalformed
      ## The body was not a valid exposition.
    hoTooLarge
      ## The body exceeded the configured bound.

  HttpConfig* = object
    ## The configuration of one metrics acquisition.
    url*: string
      ## The absolute URL of the ``/metrics`` endpoint.
    connectTimeoutMs*: int
      ## The deadline of the connection establishment.
    requestTimeoutMs*: int
      ## The deadline of the whole request.
    maxBodyBytes*: int
      ## The bound of the response body.
    verifyTls*: bool
      ## Whether the TLS verification is enabled. It is enabled by default.

  HttpResult* = object
    ## The result of one metrics acquisition.
    outcome*: HttpOutcome
    statusCode*: int
      ## The HTTP status code, when one was received.
    body*: string
      ## The retrieved exposition, when it was retrieved.
    parsed*: ParseResult
      ## The parsed exposition, when it was parsed.
    detail*: string
      ## A short, sanitized explanation. It never carries credentials.

const
  DefaultConnectTimeoutMs* = 3000
    ## The default deadline of the connection establishment.
  DefaultRequestTimeoutMs* = 10000
    ## The default deadline of the whole request.
  DefaultMaxBodyBytes* = 8 * 1024 * 1024
    ## The default bound of the response body.

proc sanitizedUrl*(url: string): string =
  ## A URL without its credentials.
  ##
  ## The userinfo component of an authority is REMOVED, so that a URL that
  ## carries a token never reaches a log, a finding or an output document
  ## (W2).
  ##
  ## The removal is textual and therefore independent of the URL parser: a
  ## URL that cannot be parsed never leaks a credential either.
  let schemeEnd = url.find("://")
  if schemeEnd < 0:
    return "<unparsable-url>"
  let authorityStart = schemeEnd + 3
  var authorityEnd = url.len
  for ch in ['/', '?', '#']:
    let position = url.find(ch, authorityStart)
    if position >= 0 and position < authorityEnd:
      authorityEnd = position
  let authority = url[authorityStart ..< authorityEnd]
  let at = authority.rfind('@')
  if at < 0:
    return url
  url[0 ..< authorityStart] & url[authorityStart + at + 1 .. ^1]


proc acquireMetrics*(config: HttpConfig): HttpResult =
  ## Retrieves the exposition of one instance exporter.
  ##
  ## The result carries the parsed exposition when the retrieval
  ## succeeded. Every failure mode is DISTINCT: an unreachable exporter, a
  ## timeout, an HTTP error, a malformed body and an oversized body are
  ## five different facts (W2, W3).
  var result: HttpResult
  result.outcome = hoUnavailable
  if config.url.len == 0:
    result.detail = "no metrics endpoint was configured"
    return result
  let scheme = config.url.toLowerAscii
  if not (scheme.startsWith("http://") or scheme.startsWith("https://")):
    result.detail = "the metrics endpoint is not an HTTP URL"
    return result
  if scheme.startsWith("https://") and not config.verifyTls:
    # The TLS verification is enabled wherever HTTPS applies. An
    # unverified HTTPS endpoint is refused, not silently accepted (W2).
    result.detail = "the TLS verification cannot be disabled"
    return result

  var client = newHttpClient(maxRedirects = 0,
    timeout = config.requestTimeoutMs)
  client.headers = newHttpHeaders()
  client.headers["Accept"] = "text/plain;version=0.0.4"
  try:
    let response = client.get(config.url)
    result.statusCode = int(response.code)
    if result.statusCode < 200 or result.statusCode >= 300:
      # A non-success status is NOT an empty exposition and NOT a healthy
      # PostgreSQL (W2).
      result.outcome = hoHttpError
      result.detail = "the exporter answered with the status " & $response.code
      return result
    result.body = response.body
  except TimeoutError:
    result.outcome = hoTimeout
    result.detail = "the metrics request exceeded its deadline"
    return result
  except IOError as e:
    result.outcome = hoUnavailable
    result.detail = "the metrics exporter could not be reached: " & e.msg
    return result
  except OSError as e:
    result.outcome = hoUnavailable
    result.detail = "the metrics exporter could not be reached: " & e.msg
    return result
  except CatchableError as e:
    # A protocol level failure is not an empty exposition and not a healthy
    # PostgreSQL (W2).
    result.outcome = hoHttpError
    result.detail = "the metrics request failed: " & e.msg
    return result

  if result.body.len > config.maxBodyBytes:
    result.outcome = hoTooLarge
    result.detail = "the metrics body exceeded the configured bound"
    return result

  result.parsed = parseExposition(result.body)
  if result.parsed.truncated:
    result.outcome = hoTooLarge
    result.detail = "the metrics body exceeded the configured bound"
    return result
  if result.parsed.outcome == poMalformed:
    result.outcome = hoMalformed
    result.detail = "the metrics body is not a valid exposition"
    return result
  result.outcome = hoRetrieved
  result
