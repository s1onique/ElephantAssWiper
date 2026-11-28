## Offline fixture adapter for Elephant Ass Wiper.
##
## A fixture directory contains the same JSON documents that the live
## adapter would collect. Both paths feed the identical production
## normalization function, so an offline qualification is meaningful (C24).
##
## A missing or empty fixture file is NOT an authoritative Kubernetes list: it
## is reported as unavailable evidence. A successful empty collection and an
## unavailable collection remain distinguishable throughout the pipeline
## (F02, C03).

import std/[os, json, strutils]

import ../domain/identity
import ../domain/observation
import ../domain/normalization
import ../domain/mapping

type
  FixtureError* = object
    ## A structured fixture loading failure.
    message*: string
    path*: string

const
  FileClusters* = "clusters.json"
  FilePods* = "pods.json"
  FilePvcs* = "pvcs.json"
  FileJobs* = "jobs.json"
  FileLeases* = "leases.json"
  FileManifest* = "fixture.json"

  ResourceClusters* = "clusters"
  ResourcePods* = "pods"
  ResourcePvcs* = "persistentvolumeclaims"
  ResourceJobs* = "jobs"
  ResourceLeases* = "leases"

proc readItems(path: string, resource: string):
             (EvidenceState, seq[JsonNode], string) =
  ## Reads a Kubernetes list document from a fixture file.
  ##
  ## The three results are (state, items, detail). A missing or empty file is
  ## ``esUnavailable``: it is not an authoritative empty list (F02, C03).
  if not fileExists(path):
    return (esUnavailable, @[], "the fixture file " & path & " is missing")
  try:
    let text = readFile(path)
    if text.strip().len == 0:
      return (esUnavailable, @[], "the fixture file " & path & " is empty")
    let node = parseJson(text)
    if node.kind != JObject or not node.hasKey("items"):
      return (esInvalid, @[], "fixture " & path & " is not a Kubernetes list")
    if node["items"].kind != JArray:
      return (esInvalid, @[], "fixture " & path & " does not hold an items array")
    var items: seq[JsonNode] = @[]
    for item in node["items"].items:
      if item.kind != JObject:
        return (esInvalid, @[], "fixture " & path & " holds a non-object item")
      items.add(item)
    (esObserved, items, "")
  except JsonParsingError as e:
    (esInvalid, @[], "fixture " & path & " is not valid JSON: " & e.msg)
  except IOError as e:
    (esUnavailable, @[], "fixture " & path & " could not be read: " & e.msg)

proc loadFixture*(directory: string): (bool, ClusterCollection, string) =
  ## Loads a fixture directory into a cluster collection.
  ##
  ## The returned boolean reports success. On failure the message describes
  ## the problem in a sanitized, credential-free way.
  var collection: ClusterCollection
  collection.source = skFixture
  collection.contextName = ""
  collection.observedAt = ""
  if not dirExists(directory):
    return (false, collection, "fixture directory " & directory & " does not exist")

  let manifestPath = directory / FileManifest
  if fileExists(manifestPath):
    try:
      let manifest = parseJson(readFile(manifestPath))
      collection.observedAt = manifest.strField("observedAt")
    except JsonParsingError:
      discard

  var resources: CollectedResources
  var collections: seq[ResourceCollection] = @[]
  var fatal = ""

  let (clusterState, clusterNodes, clusterErr) =
    readItems(directory / FileClusters, ResourceClusters)
  collections.add(ResourceCollection(resource: ResourceClusters,
    state: clusterState, items: clusterNodes.len, detail: clusterErr))
  if clusterState == esInvalid:
    return (false, collection, clusterErr)
  resources.clusters = clusterNodes

  let podState = readItems(directory / FilePods, ResourcePods)
  collections.add(ResourceCollection(resource: ResourcePods,
    state: podState[0], items: podState[1].len, detail: podState[2]))
  resources.pods = podState[1]
  if podState[0] == esInvalid and fatal.len == 0:
    fatal = podState[2]

  let pvcState = readItems(directory / FilePvcs, ResourcePvcs)
  collections.add(ResourceCollection(resource: ResourcePvcs,
    state: pvcState[0], items: pvcState[1].len, detail: pvcState[2]))
  resources.pvcs = pvcState[1]
  if pvcState[0] == esInvalid and fatal.len == 0:
    fatal = pvcState[2]

  let jobState = readItems(directory / FileJobs, ResourceJobs)
  collections.add(ResourceCollection(resource: ResourceJobs,
    state: jobState[0], items: jobState[1].len, detail: jobState[2]))
  resources.jobs = jobState[1]
  if jobState[0] == esInvalid and fatal.len == 0:
    fatal = jobState[2]

  let leaseState = readItems(directory / FileLeases, ResourceLeases)
  collections.add(ResourceCollection(resource: ResourceLeases,
    state: leaseState[0], items: leaseState[1].len, detail: leaseState[2]))
  resources.leases = leaseState[1]
  if leaseState[0] == esInvalid and fatal.len == 0:
    fatal = leaseState[2]

  if fatal.len > 0:
    return (false, collection, fatal)

  collection.collections = collections
  var target: ObservationTarget
  target.allNamespaces = true
  let normalized = normalizeObservation(resources, target)
  for cluster in normalized:
    var observed = cluster
    observed.collections = collections
    collection.clusters.add(observed)
  (true, collection, "")
