## The offline telemetry fixture adapter for Elephant Ass Wiper.
##
## A telemetry fixture directory holds one exposition file per observed
## instance, plus a manifest that binds every exposition to the instance
## that it belongs to.
##
## The fixture path and the HTTP path feed the IDENTICAL collection and
## assessment logic: both call ``collectInstance`` and both feed
## ``assessTelemetry``. A fixture therefore qualifies the same production
## rules that a live observation exercises (W2, M119).
##
## A missing or malformed fixture file is reported as unavailable or
## invalid evidence. It is never an observed zero.

import std/[os, strutils, json]

import ./metrics_parser
import ./metrics_collector
import ../domain/telemetry
import ../domain/observation

type
  FixtureError* = object
    ## A structured fixture loading failure.
    message*: string
    path*: string

const
  FileManifest* = "telemetry.json"
    ## The manifest of a telemetry fixture directory.

proc unavailableInstance(instanceName: string; podUid: string;
                         clusterUid: string; observedAt: string;
                         collectionId: string; detail: string): InstanceTelemetry =
  ## An instance whose telemetry could not be collected.
  var provenance: TelemetryProvenance
  provenance.clusterUid = clusterUid
  provenance.podUid = podUid
  provenance.instanceName = instanceName
  provenance.source = "fixture"
  provenance.observedAt = observedAt
  provenance.collectionId = collectionId
  var inst: InstanceTelemetry
  inst.instanceName = instanceName
  inst.podUid = podUid
  inst.available = unavailableFlag(detail, provenance)
  inst

proc loadInstanceFixture*(path: string; instanceName: string;
                          podUid: string; clusterUid: string;
                          observedAt: string; collectionId: string;
                          source: string): (InstanceTelemetry, seq[MetricSample],
                                            string) =
  ## Loads the exposition of one instance from a fixture file.
  ##
  ## The three results are (telemetry, samples, detail). A missing file,
  ## an unreadable file, a malformed exposition and an oversized exposition
  ## are four DISTINCT failures (W2, W3).
  if not fileExists(path):
    return (unavailableInstance(instanceName, podUid, clusterUid, observedAt,
      collectionId, "the metrics fixture is missing"), @[],
      "the metrics fixture " & path & " is missing")
  var text = ""
  try:
    text = readFile(path)
  except IOError as e:
    return (unavailableInstance(instanceName, podUid, clusterUid, observedAt,
      collectionId, "the metrics fixture could not be read"), @[],
      "the metrics fixture " & path & " could not be read: " & e.msg)
  let parsed = parseExposition(text)
  if parsed.truncated:
    return (unavailableInstance(instanceName, podUid, clusterUid, observedAt,
      collectionId, "the metrics fixture exceeded the configured bound"), @[],
      "the metrics fixture " & path & " exceeded the bound")
  if parsed.outcome == poMalformed:
    return (unavailableInstance(instanceName, podUid, clusterUid, observedAt,
      collectionId, "the metrics fixture is not a valid exposition"), @[],
      "the metrics fixture " & path & " is not a valid exposition")
  let inst = collectInstance(parsed.samples, instanceName, podUid, clusterUid,
    observedAt, collectionId, source)
  (inst, parsed.samples, "")

proc applySenderDimensions*(samples: seq[MetricSample];
                            collection: var TelemetryCollection) =
  ## Attributes the sender dimensions of the PRIMARY to their standbys.
  ##
  ## The ``pg_stat_replication`` query is executed on the primary only, and
  ## the ``application_name`` label of a row names the STANDBY that the row
  ## describes. The sender dimensions therefore belong to that standby, and
  ## never to the primary that reported them (W4).
  ##
  ## A standby whose sender dimensions were not reported keeps its MISSING
  ## state. An absent sender series is never an observed zero (W3).
  for index in 0 ..< collection.instances.len:
    let inst = collection.instances[index]
    var provenance: TelemetryProvenance
    provenance.clusterUid = collection.clusterUid
    provenance.podUid = inst.podUid
    provenance.instanceName = inst.instanceName
    provenance.source = "fixture"
    provenance.observedAt = collection.observedAt
    provenance.collectionId = collection.collectionId
    discard applySenderDimensions(samples, inst.instanceName,
      collection.instances[index], provenance)

proc loadTelemetryFixture*(directory: string; clusterUid: string;
                            observedAt: string; collectionId: string):
                           (bool, TelemetryCollection, string) =
  ## Loads a telemetry fixture directory into a telemetry collection.
  ##
  ## The manifest names every instance and its exposition file. An instance
  ## whose file is missing is reported as unavailable, and the OTHER
  ## instances are still collected: the outcome of every instance is
  ## independent (W2).
  var collection: TelemetryCollection
  collection.clusterUid = clusterUid
  collection.collectionId = collectionId
  collection.observedAt = observedAt
  collection.archiveBackend = abUnknown
  collection.archiveBackendDetail =
    "the fixture does not configure an archive backend"
  var primarySamples: seq[MetricSample] = @[]

  if not dirExists(directory):
    return (false, collection,
      "the telemetry fixture directory " & directory & " does not exist")
  let manifestPath = directory / FileManifest
  if not fileExists(manifestPath):
    return (false, collection,
      "the telemetry fixture manifest " & manifestPath & " is missing")
  var manifest: JsonNode
  try:
    manifest = parseJson(readFile(manifestPath))
  except JsonParsingError as e:
    return (false, collection,
      "the telemetry fixture manifest is not valid JSON: " & e.msg)
  if manifest.kind != JObject or not manifest.hasKey("instances"):
    return (false, collection,
      "the telemetry fixture manifest does not hold an instances array")
  if manifest["instances"].kind != JArray:
    return (false, collection,
      "the telemetry fixture manifest does not hold an instances array")

  for item in manifest["instances"].items:
    if item.kind != JObject:
      return (false, collection,
        "the telemetry fixture manifest holds a non-object instance")
    let name = if item.hasKey("instance"): item["instance"].getStr else: ""
    let file = if item.hasKey("file"): item["file"].getStr else: ""
    let podUid = if item.hasKey("podUid"): item["podUid"].getStr else: ""
    if name.len == 0 or file.len == 0:
      return (false, collection,
        "the telemetry fixture manifest holds an instance without a name or a file")
    let (inst, samples, detail) = loadInstanceFixture(directory / file, name,
      podUid, clusterUid, observedAt, collectionId, "fixture")
    collection.instances.add(inst)
    # The sender dimensions of the primary are attributed to their
    # standbys. The exposition of the PRIMARY is the one that carries
    # them: it is the instance that is NOT in recovery.
    if samples.len > 0 and inst.inRecovery.isKnown and
       not inst.inRecovery.value:
      primarySamples = samples
    if detail.len > 0:
      collection.collectionErrors.add(detail)
  # The sender dimensions are attributed after every instance was loaded,
  # because a standby may be listed before the primary.
  applySenderDimensions(primarySamples, collection)
  (true, collection, "")
