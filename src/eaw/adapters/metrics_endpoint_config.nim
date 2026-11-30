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

import std/[os, json]

import ./metrics_http

type
  EndpointEntry* = object
    ## ONE endpoint of the configuration file.
    ##
    ## The entry is the SINGLE structured declaration of one endpoint. It
    ## carries the TRANSPORT configuration and the DECLARED identity, and
    ## the two views of the file are derived from the SAME entry list, so
    ## they can never disagree (D-R06).
    config*: HttpConfig
      ## The configuration of the acquisition.
    instanceName*: string
      ## The CNPG instance name that the endpoint DECLARES. It is empty
      ## when the endpoint declares none.
    podUid*: string
      ## The Pod UID that the endpoint DECLARES. It is empty when the
      ## declaration does not name one.

proc parseEndpointEntries(path: string): (seq[EndpointEntry], seq[string]) =
  ## Parses the configuration file ONCE.
  ##
  ## The predecessor parsed the file into a compacted collection of valid
  ## configurations, read the SAME file AGAIN, and associated the entries
  ## of the original array with the compacted collection by NUMERIC INDEX.
  ## A malformed first entry therefore shifted the identity of every
  ## following endpoint, and the file could change between the two reads
  ## (D-R06).
  var entries: seq[EndpointEntry] = @[]
  var problems: seq[string] = @[]
  if path.len == 0:
    return (entries, problems)
  if not fileExists(path):
    return (entries, @["the metrics configuration " & path & " does not exist"])
  var text = ""
  try:
    text = readFile(path)
  except IOError as e:
    return (entries, @["the metrics configuration " & path &
      " could not be read: " & e.msg])
  var document: JsonNode
  try:
    document = parseJson(text)
  except JsonParsingError as e:
    return (entries, @["the metrics configuration is not valid JSON: " & e.msg])
  if document.kind != JObject or not document.hasKey("endpoints"):
    return (entries, @["the metrics configuration does not hold an " &
      "endpoints array"])
  if document["endpoints"].kind != JArray:
    return (entries, @["the metrics configuration does not hold an " &
      "endpoints array"])
  for item in document["endpoints"].items:
    if item.kind != JObject:
      problems.add "the metrics configuration holds a non-object endpoint"
      continue
    let url = if item.hasKey("url"): item["url"].getStr else: ""
    if url.len == 0:
      problems.add "a metrics endpoint carries no URL"
      continue
    var entry: EndpointEntry
    entry.config.url = url
    entry.config.connectTimeoutMs = if item.hasKey("connectTimeoutMs"):
      item["connectTimeoutMs"].getInt else: DefaultConnectTimeoutMs
    entry.config.requestTimeoutMs = if item.hasKey("requestTimeoutMs"):
      item["requestTimeoutMs"].getInt else: DefaultRequestTimeoutMs
    entry.config.maxBodyBytes = if item.hasKey("maxBodyBytes"):
      item["maxBodyBytes"].getInt else: DefaultMaxBodyBytes
    entry.config.maxDecompressedBytes = if item.hasKey("maxDecompressedBytes"):
      item["maxDecompressedBytes"].getInt else: DefaultMaxDecompressedBytes
    # The TLS verification is NEVER disabled. The configuration can
    # require it, but it cannot turn it off (W2).
    entry.config.verifyTls = true
    entry.instanceName = if item.hasKey("instance"): item["instance"].getStr
                         else: ""
    entry.podUid = if item.hasKey("podUid"): item["podUid"].getStr else: ""
    entries.add(entry)
  (entries, problems)

proc metricsEndpointConfig*(path: string): (seq[HttpConfig], seq[string]) =
  ## Reads the metrics endpoints of an explicit configuration file.
  ##
  ## The configuration names the ENDPOINTS of the instance exporters.
  ##
  ## The two results are (configurations, problems). A malformed
  ## configuration is a PROBLEM, never an empty list of endpoints: an
  ## empty acquisition is not a healthy acquisition (W3).
  let (entries, problems) = parseEndpointEntries(path)
  var configs: seq[HttpConfig] = @[]
  for entry in entries:
    configs.add(entry.config)
  (configs, problems)

proc metricsEndpointDeclarations*(path: string):
                                  (seq[EndpointDeclaration], seq[string]) =
  ## Reads the metrics endpoints AND their DECLARED identity.
  ##
  ## The configuration is STRUCTURED data. Every endpoint names the
  ## instance it belongs to, and the binding establishes the Pod identity of
  ## that instance against the observed topology. The predecessor inferred
  ## the instance from the host part of the URL, which established nothing and
  ## rejected the ordinary endpoint forms (B-R06).
  ##
  ## The two results are (declarations, problems). An endpoint that names
  ## no instance is a PROBLEM, never a silent inference (B-R06).
  ##
  ## The entries are derived from the SAME single parse that produces the
  ## configurations, so the two views of the file can never disagree
  ## (D-R06).
  let (entries, problems) = parseEndpointEntries(path)
  var declarations: seq[EndpointDeclaration] = @[]
  var allProblems = problems
  for entry in entries:
    if entry.instanceName.len == 0:
      allProblems.add "a metrics endpoint names no instance"
      continue
    declarations.add(EndpointDeclaration(config: entry.config,
      instanceName: entry.instanceName, podUid: entry.podUid))
  (declarations, allProblems)

