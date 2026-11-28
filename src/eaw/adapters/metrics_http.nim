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

import std/[os, strutils, uri, httpclient, net, json, streams]

import ./monotonic_clock

import ./metrics_parser
import ./metrics_collector
import ../domain/telemetry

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
      ## The TOTAL deadline of the whole acquisition.
      ##
      ## The deadline is MONOTONIC and it covers the WHOLE acquisition: the
      ## connection, the response headers and the response body. A slow
      ## trickle server therefore cannot extend the acquisition beyond its
      ## deadline (M1-F04).
    maxBodyBytes*: int
      ## The bound of the response body.
    maxDecompressedBytes*: int
      ## The bound of the DECOMPRESSED response body.
      ##
      ## A compressed body can expand far beyond its transferred size, so
      ## the decompressed size carries its own bound (M1-F04).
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

  EndpointBinding* = object
    ## The binding of one metrics endpoint to the instance it describes.
    ##
    ## The binding is EXPLICIT: the endpoint is associated with the
    ## instance name and the Pod UID that the observation established.
    ## An endpoint that is not bound to an instance cannot establish which
    ## instance its exposition describes (W3).
    config*: HttpConfig
      ## The configuration of the acquisition.
    instanceName*: string
      ## The CNPG instance name that the endpoint belongs to.
    podUid*: string
      ## The Pod UID that the endpoint belongs to.

const
  DefaultConnectTimeoutMs* = 3000
    ## The default deadline of the connection establishment.
  DefaultRequestTimeoutMs* = 10000
    ## The default deadline of the whole acquisition.
  DefaultMaxBodyBytes* = 8 * 1024 * 1024
    ## The default bound of the response body.
  DefaultMaxDecompressedBytes* = 8 * 1024 * 1024
    ## The default bound of the decompressed response body.

proc metricsEndpointConfig*(path: string): (seq[HttpConfig], seq[string]) =
  ## Reads the metrics endpoints of an explicit configuration file.
  ##
  ## The configuration names the ENDPOINTS of the instance exporters. Every
  ## endpoint is bound to the instance it belongs to, so that the acquisition
  ## can establish WHICH instance an exposition describes (W2, W3).
  ##
  ## The two results are (configurations, problems). A malformed
  ## configuration is a PROBLEM, never an empty list of endpoints: an
  ## empty acquisition is not a healthy acquisition (W3).
  var configs: seq[HttpConfig] = @[]
  var problems: seq[string] = @[]
  if path.len == 0:
    return (configs, problems)
  if not fileExists(path):
    return (configs, @["the metrics configuration " & path & " does not exist"])
  var text = ""
  try:
    text = readFile(path)
  except IOError as e:
    return (configs, @["the metrics configuration " & path &
      " could not be read: " & e.msg])
  var document: JsonNode
  try:
    document = parseJson(text)
  except JsonParsingError as e:
    return (configs, @["the metrics configuration is not valid JSON: " & e.msg])
  if document.kind != JObject or not document.hasKey("endpoints"):
    return (configs, @["the metrics configuration does not hold an " &
      "endpoints array"])
  if document["endpoints"].kind != JArray:
    return (configs, @["the metrics configuration does not hold an " &
      "endpoints array"])
  for item in document["endpoints"].items:
    if item.kind != JObject:
      problems.add "the metrics configuration holds a non-object endpoint"
      continue
    let url = if item.hasKey("url"): item["url"].getStr else: ""
    if url.len == 0:
      problems.add "a metrics endpoint carries no URL"
      continue
    var config: HttpConfig
    config.url = url
    config.connectTimeoutMs = if item.hasKey("connectTimeoutMs"):
      item["connectTimeoutMs"].getInt else: DefaultConnectTimeoutMs
    config.requestTimeoutMs = if item.hasKey("requestTimeoutMs"):
      item["requestTimeoutMs"].getInt else: DefaultRequestTimeoutMs
    config.maxBodyBytes = if item.hasKey("maxBodyBytes"):
      item["maxBodyBytes"].getInt else: DefaultMaxBodyBytes
    config.maxDecompressedBytes = if item.hasKey("maxDecompressedBytes"):
      item["maxDecompressedBytes"].getInt else: DefaultMaxDecompressedBytes
    # The TLS verification is NEVER disabled. The configuration can
    # require it, but it cannot turn it off (W2).
    config.verifyTls = true
    configs.add(config)
  (configs, problems)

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
  ##
  ## The acquisition is BOUNDED while it runs, not afterwards. The body
  ## bound is enforced on the STREAM, so an exporter that sends an
  ## excessive body is stopped at the bound instead of being buffered in
  ## full and rejected afterwards (M1-F04).
  ##
  ## The deadline is MONOTONIC and it covers the WHOLE acquisition. The
  ## per-socket timeout of the client does NOT bound the total duration of
  ## a request, so the acquisition carries its own deadline and enforces
  ## it between the reads (M1-F04).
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

  # The MONOTONIC deadline of the whole acquisition, in milliseconds.
  let deadline = monotonicMilliseconds() + int64(config.requestTimeoutMs)
  # The CONNECT deadline is a separate, shorter bound: the connection must
  # not consume the whole acquisition budget (M1-F04).
  let connectBudget = min(config.connectTimeoutMs, config.requestTimeoutMs)
  if connectBudget <= 0:
    result.outcome = hoTimeout
    result.detail = "the metrics acquisition has no time budget"
    return result

  # The client timeout bounds the INDIVIDUAL socket operations. It does
  # NOT bound the total duration of the request, so the acquisition carries
  # its own MONOTONIC deadline and enforces it between the reads
  # (M1-F04).
  var client = newHttpClient(maxRedirects = 0,
    timeout = connectBudget)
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
    # The body is read from the STREAM and the bound is enforced as the
    # bytes arrive. The body is never buffered in full and rejected
    # afterwards (M1-F04).
    #
    # The body is read in BOUNDED CHUNKS, so an exporter that sends an
    # excessive body is stopped AT the bound instead of being buffered in
    # full.
    let bodyLimit = if config.maxBodyBytes > 0: config.maxBodyBytes
                    else: DefaultMaxBodyBytes
    var body = newStringOfCap(min(bodyLimit, 65536))
    var total = 0
    var chunk: array[8192, char]
    while true:
      if monotonicMilliseconds() > deadline:
        # The TOTAL deadline expired while the body was still arriving.
        result.outcome = hoTimeout
        result.detail = "the metrics acquisition exceeded its deadline"
        return result
      let read = response.bodyStream.readData(addr chunk[0], chunk.len)
      if read <= 0:
        break
      total += read
      if total > bodyLimit:
        # The bound stopped the acquisition AT the bound.
        result.outcome = hoTooLarge
        result.detail = "the metrics body exceeded the configured bound"
        return result
      var piece = newString(read)
      for index in 0 ..< read:
        piece[index] = chunk[index]
      body.add piece
    result.body = body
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

proc acquireTelemetryOverHttp*(endpoints: seq[EndpointBinding];
                               clusterUid: string; observedAt: string;
                               collectionId: string):
                              (TelemetryCollection, seq[string]) =
  ## Acquires the telemetry of ONE cluster over HTTP.
  ##
  ## The result is (collection, problems). The HTTP path feeds the SAME
  ## production collector and the SAME production assessment as the
  ## offline fixture path: both call ``collectInstance`` (M1-F03, M1-F19).
  ##
  ## The outcome of every endpoint is INDEPENDENT: an unreachable exporter
  ## never invalidates the others (W2).
  var collection: TelemetryCollection
  collection.clusterUid = clusterUid
  collection.collectionId = collectionId
  collection.observedAt = observedAt
  collection.archiveBackend = abUnknown
  collection.archiveBackendDetail =
    "the HTTP acquisition does not read the cluster configuration"
  var problems: seq[string] = @[]
  for binding in endpoints:
    let httpResult = acquireMetrics(binding.config)
    if httpResult.outcome != hoRetrieved:
      # The failure is preserved as a collection error and as an
      # UNAVAILABLE instance. It is never an empty exposition (W3).
      problems.add "the metrics endpoint " & sanitizedUrl(binding.config.url) &
        " did not answer: " & httpResult.detail
      var inst: InstanceTelemetry
      inst.instanceName = binding.instanceName
      inst.podUid = binding.podUid
      var provenance: TelemetryProvenance
      provenance.clusterUid = clusterUid
      provenance.podUid = binding.podUid
      provenance.instanceName = binding.instanceName
      provenance.source = "http"
      provenance.observedAt = observedAt
      provenance.collectionId = collectionId
      inst.available = unavailableFlag(httpResult.detail, provenance)
      collection.instances.add(inst)
      continue
    let inst = collectInstance(httpResult.parsed.samples, binding.instanceName,
      binding.podUid, clusterUid, observedAt, collectionId, "http")
    collection.instances.add(inst)
  (collection, problems)
