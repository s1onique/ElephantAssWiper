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

import std/[os, json]

import ./metrics_parser
import ./metrics_collector
import ./metrics_contract
import ./telemetry_finalize
import ../domain/observation
import ../domain/telemetry
import ../domain/archive_backend
import ../domain/acquisition_identity
import ../domain/endpoint_authority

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
  var inst = collectInstance(parsed.samples, instanceName, podUid, clusterUid,
    observedAt, collectionId, source)
  # The ENDPOINT AUTHORITY of an OFFLINE fixture. The fixture is read from
  # the local filesystem, so there is no HTTP peer that could be mistaken
  # for another Pod: the association is established by the fixture itself.
  # The HTTP path derives the authority from the observed peer instead
  # (B-R04).
  inst.endpointAuthority = eaEndpointVerified
  (inst, parsed.samples, "")

proc loadTelemetryFixture*(directory: string; cluster: ClusterObservation;
                            observedAt: string; collectionId: string):
                           (bool, TelemetryCollection, string) =
  ## Loads a telemetry fixture directory into a telemetry collection.
  ##
  ## The manifest names every instance and its exposition file. An instance
  ## whose file is missing is reported as unavailable, and the OTHER
  ## instances are still collected: the outcome of every instance is
  ## independent (W2).
  ##
  ## The manifest ALSO declares the archive backend of the cluster. That
  ## declaration is the authority on which backend produces which metric,
  ## and it is read from the manifest rather than assumed (M1-F08).
  ##
  ## The ACQUISITION IDENTITY is ESTABLISHED EXPLICITLY. The predecessor
  ## left it at its default value, and the default value happened to be
  ## ``avEstablished``. The collection therefore carried an ESTABLISHED
  ## acquisition identity that it never established at all (D-R01).
  var collection: TelemetryCollection
  collection.clusterUid = cluster.identity.clusterUid
  collection.collectionId = collectionId
  collection.observedAt = observedAt
  # The acquisition is bounded by the topology that the fixture describes.
  # The fixture is a CONSISTENT snapshot of ONE topology, so the
  # observation before and the observation after the collection agree.
  collection.acquisitionIdentity = establishAcquisitionIdentity(cluster, cluster)
  collection.archiveBackend = abUnknown
  collection.archiveBackendDetail =
    "the fixture does not configure an archive backend"
  var primarySamples: seq[MetricSample] = @[]
  # The REPORTING instance. Its identity is recorded separately from the
  # standbys that the reported rows describe, so that the primary side
  # evidence keeps the identity of the primary that reported it (B-R08).
  var reportingInstanceName = ""
  var reportingPodUid = ""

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

  # The archive backend of the cluster. The manifest declares it, and the
  # declaration is read BEFORE the instances so that the assessment knows
  # which backend produced which metric (M1-F08).
  let backendName = if manifest.hasKey("archiveBackend"):
    manifest["archiveBackend"].getStr else: ""
  let (backend, backendDetail) = parseArchiveBackendName(backendName)
  collection.archiveBackend = backend
  collection.archiveBackendDetail = backendDetail

  # The OBSERVED cluster configuration of the fixture. The manifest may
  # declare the operator managed slot prefix; without a declaration the
  # default prefix applies (B-R14).
  var configuration: ClusterConfiguration
  configuration.observed = true
  configuration.archiveBackendName = backendName
  configuration.managedSlotPrefix = if manifest.hasKey("managedSlotPrefix"):
    manifest["managedSlotPrefix"].getStr else: ManagedSlotPrefix
  configuration.detail = backendDetail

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
      podUid, collection.clusterUid, observedAt, collectionId, "fixture")
    collection.instances.add(inst)
    # The sender dimensions of the primary are attributed to their
    # standbys. The exposition of the PRIMARY is the one that carries
    # them: it is the instance that is NOT in recovery.
    if samples.len > 0 and inst.inRecovery.isKnown and
       not inst.inRecovery.value:
      primarySamples = samples
      reportingInstanceName = inst.instanceName
      reportingPodUid = inst.podUid
    if detail.len > 0:
      collection.collectionErrors.add(detail)
  # The collection is finalized by the SHARED finalization, exactly like the
  # operational HTTP path. The two paths therefore differ only in their
  # provenance, and the qualification of one qualifies the other (B-R08).
  finalizeCollection(collection, primarySamples, configuration,
    reportingInstanceName, reportingPodUid)
  (true, collection, "")
