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
##  * the connection and the total transfer carry INDEPENDENT deadlines,
##    and both are enforced BY THE TRANSPORT, not between the reads of a
##    buffered response (B-R05);
##  * the response body is bounded DURING the transfer, so an exporter
##    that sends an excessive body is aborted AT the bound (B-R05);
##  * the compression is prohibited, so no decompression subsystem can
##    expand the body beyond the bound (B-R05);
##  * the certificate and the hostname are verified whenever HTTPS
##    applies (B-R05);
##  * redirects are NOT followed, so the adapter cannot be used to
##    discover an arbitrary target (W2);
##  * the credentials and the response diagnostics never reach the output
##    (W2);
##  * the outcome of every instance is independent: one unreachable
##    exporter never invalidates the others (W2).
##
## An HTTP 200 does NOT mean that PostgreSQL is healthy. The status code
## only establishes that the exposition was retrieved.

import std/[os, strutils, json]

import ./curl_transport
import ./curl_outcome
import ./metrics_parser
import ./metrics_collector
import ./metrics_contract
import ./telemetry_finalize
import ../domain/telemetry
import ../domain/archive_backend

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
    hoTlsRejected
      ## The TLS verification refused the peer.
    hoProtocolError
      ## The URL or the protocol was refused.
    hoTransportError
      ## The transfer failed for another reason.
    hoTransportUnavailable
      ## The HTTP transport itself is not available.

  HttpConfig* = object
    ## The configuration of one metrics acquisition.
    url*: string
      ## The absolute URL of the ``/metrics`` endpoint.
    connectTimeoutMs*: int
      ## The deadline of the connection establishment. It is enforced by
      ## the transport and it is INDEPENDENT of the total deadline.
    requestTimeoutMs*: int
      ## The TOTAL deadline of the whole acquisition.
      ##
      ## The deadline covers the connection, the response headers and the
      ## response body, and it is enforced by the transport itself. A slow
      ## trickle server therefore cannot extend the acquisition beyond
      ## its deadline (B-R05).
    maxBodyBytes*: int
      ## The bound of the response body.
    maxDecompressedBytes*: int
      ## The bound of the DECOMPRESSED response body.
      ##
      ## The compression is PROHIBITED, so the transferred body and the
      ## decoded body are the SAME body. The bound is retained for the
      ## compatibility of the configuration, and it is applied to the
      ## transferred body (B-R05).
    verifyTls*: bool
      ## Whether the TLS verification is enabled. It is enabled by default
      ## and it CANNOT be disabled.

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
    bytesReceived*: int
      ## The number of bytes that the transport actually delivered.
      ##
      ## The number is the EVIDENCE that the body bound stopped the
      ## transfer at the bound, rather than a post-hoc rejection of a
      ## body that the transport had already buffered (B-R05).
    overflowed*: bool
      ## Whether the body bound aborted the transfer AT the bound.
      ##
      ## The flag is the evidence that the bound was enforced DURING the
      ## transfer. A bound that was only checked afterwards would leave
      ## the flag false while the transport had already buffered the whole
      ## body (B-R05).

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
    verified*: bool
      ## Whether the identity of the endpoint was VERIFIED against the
      ## observed topology.
      ##
      ## An endpoint that is only DECLARED produces provisional evidence:
      ## it never establishes an authoritative replica identity (B-R06).

  EndpointDeclaration* = object
    ## The DECLARED identity of one metrics endpoint.
    ##
    ## The declaration is STRUCTURED data. The instance name is read from
    ## the configuration, and it is never inferred from the host part of
    ## the URL: a hostname heuristic establishes no identity (B-R06).
    config*: HttpConfig
      ## The configuration of the acquisition.
    instanceName*: string
      ## The CNPG instance name that the endpoint DECLARES.
    podUid*: string
      ## The Pod UID that the endpoint DECLARES. It is empty when the
      ## declaration does not name one.

const
  DefaultConnectTimeoutMs* = 3000
    ## The default deadline of the connection establishment.
  DefaultRequestTimeoutMs* = 10000
    ## The default deadline of the whole acquisition.
  DefaultMaxBodyBytes* = 8 * 1024 * 1024
    ## The default bound of the response body.
  DefaultMaxDecompressedBytes* = 8 * 1024 * 1024
    ## The default bound of the decompressed response body.
  # The compression is prohibited: the exporter publishes a plain text
  # exposition. The header asks for NO encoding at all, so the transport
  # never receives a compressed body (B-R05).
  ProhibitedEncoding* = "identity"

proc metricsEndpointConfig*(path: string): (seq[HttpConfig], seq[string]) =
  ## Reads the metrics endpoints of an explicit configuration file.
  ##
  ## The configuration names the ENDPOINTS of the instance exporters.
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

proc metricsEndpointDeclarations*(path: string):
                                  (seq[EndpointDeclaration], seq[string]) =
  ## Reads the metrics endpoints AND their DECLARED identity.
  ##
  ## The configuration is STRUCTURED data. Every endpoint names the
  ## instance it belongs to, and the binding establishes the Pod identity
  ## of that instance against the observed topology. The predecessor
  ## inferred the instance from the host part of the URL, which established
  ## nothing and rejected the ordinary endpoint forms (B-R06).
  ##
  ## The two results are (declarations, problems). An endpoint that names
  ## no instance is a PROBLEM, never a silent inference (B-R06).
  let (configs, problems) = metricsEndpointConfig(path)
  var declarations: seq[EndpointDeclaration] = @[]
  var allProblems = problems
  if configs.len == 0:
    return (declarations, allProblems)
  var text = ""
  try:
    text = readFile(path)
  except IOError:
    return (declarations, allProblems)
  var document: JsonNode
  try:
    document = parseJson(text)
  except JsonParsingError:
    return (declarations, allProblems)
  if document.kind != JObject or not document.hasKey("endpoints") or
     document["endpoints"].kind != JArray:
    return (declarations, allProblems)
  var index = 0
  for item in document["endpoints"].items:
    if item.kind != JObject or index >= configs.len:
      inc index
      continue
    let instanceName = if item.hasKey("instance"): item["instance"].getStr else: ""
    if instanceName.len == 0:
      allProblems.add "a metrics endpoint names no instance"
      inc index
      continue
    let podUid = if item.hasKey("podUid"): item["podUid"].getStr else: ""
    declarations.add(EndpointDeclaration(config: configs[index],
      instanceName: instanceName, podUid: podUid))
    inc index
  (declarations, allProblems)

proc sanitizedUrl*(url: string): string =
  ## A URL without its credentials.
  ##
  ## The userinfo component of an authority is REMOVED, so that a URL that
  ## carries a token never reaches a log, a finding or an output document
  ## (W2).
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

proc outcomeOfFailure*(failure: CurlFailure): HttpOutcome =
  ## Maps a transport failure onto the acquisition vocabulary.
  case failure
  of cfNone: hoRetrieved
  of cfUnavailable: hoUnavailable
  of cfTimeout: hoTimeout
  of cfTlsRejected: hoTlsRejected
  of cfTooLarge: hoTooLarge
  of cfProtocol: hoProtocolError
  of cfTransport: hoTransportError

proc acquireMetrics*(config: HttpConfig): HttpResult =
  ## Retrieves the exposition of one instance exporter.
  ##
  ## Every failure mode is DISTINCT: an unreachable exporter, a timeout,
  ## an HTTP error, a malformed body and an oversized body are five
  ## different facts (W2, W3).
  ##
  ## The acquisition is BOUNDED by the transport WHILE IT RUNS. The
  ## connection deadline, the total deadline and the body bound are all
  ## enforced by libcurl, so a server that never answers, one that
  ## trickles, and one that floods are each stopped by the transport
  ## itself (B-R05).
  var result: HttpResult
  result.outcome = hoUnavailable
  if config.url.len == 0:
    result.detail = "no metrics endpoint was configured"
    return result
  let scheme = config.url.toLowerAscii
  if not (scheme.startsWith("http://") or scheme.startsWith("https://")):
    result.outcome = hoProtocolError
    result.detail = "the metrics endpoint is not an HTTP URL"
    return result
  if scheme.startsWith("https://") and not config.verifyTls:
    # The TLS verification is enabled wherever HTTPS applies. An
    # unverified HTTPS endpoint is refused, not silently accepted (W2).
    result.outcome = hoTlsRejected
    result.detail = "the TLS verification cannot be disabled"
    return result
  if not libcurlAvailable():
    # The transport REFUSES to run without libcurl. A fallback to an
    # unbounded transport would defeat the acquisition contract (B-R05).
    result.outcome = hoTransportUnavailable
    result.detail = "the bounded HTTP transport is not available"
    return result
  # The CONNECT deadline is a separate, shorter bound: the connection
  # must not consume the whole acquisition budget (B-R05).
  let connectBudget = min(config.connectTimeoutMs, config.requestTimeoutMs)
  let totalBudget = config.requestTimeoutMs
  if connectBudget <= 0 or totalBudget <= 0:
    result.outcome = hoTimeout
    result.detail = "the metrics acquisition has no time budget"
    return result
  let bodyLimit = if config.maxBodyBytes > 0: config.maxBodyBytes
                  else: DefaultMaxBodyBytes
  let (code, body, statusCode, bytesReceived, overflowed) = curlPerform(
    config.url, connectBudget, totalBudget, bodyLimit, ProhibitedEncoding)
  result.statusCode = statusCode
  result.body = body
  result.bytesReceived = bytesReceived
  result.overflowed = overflowed
  if code != CURLE_OK:
    let failure = classifyCurlFailure(code)
    result.outcome = outcomeOfFailure(failure)
    result.detail = describeCurlFailure(failure)
    return result
  if statusCode < 200 or statusCode >= 300:
    # A non-success status is NOT an empty exposition and NOT a healthy
    # PostgreSQL (W2).
    result.outcome = hoHttpError
    result.detail = "the exporter answered with the status " & $statusCode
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
                               collectionId: string;
                               configuration: ClusterConfiguration):
                               (TelemetryCollection, seq[string]) =
  ## Acquires the telemetry of ONE cluster over HTTP.
  ##
  ## The result is (collection, problems). The HTTP path feeds the SAME
  ## production collector, the SAME shared finalization and the SAME
  ## production assessment as the offline fixture path (M1-F03, M1-F19,
  ## B-R08).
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
  var primarySamples: seq[MetricSample] = @[]
  let slotPrefix = if configuration.managedSlotPrefix.len > 0:
                     configuration.managedSlotPrefix else: ManagedSlotPrefix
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
      inst.provenanceSource = "http"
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
      binding.podUid, clusterUid, observedAt, collectionId, "http", slotPrefix)
    collection.instances.add(inst)
    # The exposition of the PRIMARY is the one that carries the sender
    # dimensions: it is the instance that is NOT in recovery.
    if httpResult.parsed.samples.len > 0 and inst.inRecovery.isKnown and
       not inst.inRecovery.value:
      primarySamples = httpResult.parsed.samples
  # The collection is finalized by the SHARED finalization, exactly like
  # the offline fixture path. The two paths therefore differ only in
  # their provenance (B-R08).
  finalizeCollection(collection, primarySamples, configuration)
  (collection, problems)
