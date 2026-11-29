## The configuration of the metrics endpoints for Elephant Ass Wiper.
##
## The configuration is STRUCTURED data. Every endpoint names the instance
## it belongs to, and the binding establishes the Pod identity of that
## instance against the observed topology. The predecessor inferred the
## instance from the host part of the URL, which established nothing and
## rejected the ordinary endpoint forms (B-R06).
##
## The parsing lives in its own module so that the acquisition module stays
## within the source length limit. The module reads a FILE and reports the
## PROBLEMS that it found: a malformed configuration is a problem, never an
## empty list of endpoints (W3).

import std/[os, strutils, json]

import ./metrics_http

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

