## Offline fixture adapter for Elephant Ass Wiper.
##
## A fixture directory contains the same JSON documents that the live
## adapter would collect. Both paths feed the identical production
## assessment code, so an offline qualification is meaningful.

import std/[os, json, strutils, tables]

import ../domain/identity
import ../domain/observation
import ./cnpg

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

proc readItems(path: string): (bool, seq[JsonNode], string) =
  ## Reads a Kubernetes list document from a fixture file.
  if not fileExists(path):
    return (true, @[], "")
  try:
    let text = readFile(path)
    if text.strip().len == 0:
      return (true, @[], "")
    let node = parseJson(text)
    if node.kind != JObject or not node.hasKey("items"):
      return (false, @[], "fixture " & path & " is not a Kubernetes list")
    var items: seq[JsonNode] = @[]
    for item in node["items"].items:
      items.add(item)
    (true, items, "")
  except JsonParsingError as e:
    (false, @[], "fixture " & path & " is not valid JSON: " & e.msg)
  except IOError as e:
    (false, @[], "fixture " & path & " could not be read: " & e.msg)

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

  let (okClusters, clusterNodes, errClusters) =
    readItems(directory / FileClusters)
  if not okClusters:
    return (false, collection, errClusters)
  let (okPods, podNodes, errPods) = readItems(directory / FilePods)
  if not okPods:
    return (false, collection, errPods)
  let (okPvcs, pvcNodes, errPvcs) = readItems(directory / FilePvcs)
  if not okPvcs:
    return (false, collection, errPvcs)
  let (okJobs, jobNodes, errJobs) = readItems(directory / FileJobs)
  if not okJobs:
    return (false, collection, errJobs)
  let (okLeases, leaseNodes, errLeases) = readItems(directory / FileLeases)
  if not okLeases:
    return (false, collection, errLeases)

  # Group the Pods and PVCs per cluster.
  var podsByCluster = initTable[string, seq[JsonNode]]()
  var pvcsByCluster = initTable[string, seq[JsonNode]]()
  var jobsByCluster = initTable[string, seq[JsonNode]]()
  var leasesByCluster = initTable[string, seq[JsonNode]]()

  for node in podNodes:
    let clusterName = node.labelOf(LabelCluster)
    if clusterName.len > 0:
      podsByCluster.mgetOrPut(clusterName, @[]).add(node)
  for node in pvcNodes:
    let clusterName = node.labelOf(LabelCluster)
    if clusterName.len > 0:
      pvcsByCluster.mgetOrPut(clusterName, @[]).add(node)
  for node in jobNodes:
    let clusterName = node.labelOf(LabelCluster)
    if clusterName.len > 0:
      jobsByCluster.mgetOrPut(clusterName, @[]).add(node)
  for node in leaseNodes:
    let clusterName = node.labelOf(LabelCluster)
    if clusterName.len > 0:
      leasesByCluster.mgetOrPut(clusterName, @[]).add(node)

  for node in clusterNodes:
    var cluster = node.clusterObservationFrom()
    let clusterName = cluster.identity.name
    for podNode in podsByCluster.getOrDefault(clusterName, @[]):
      var inst = podNode.instanceObservationFrom(cluster.identity.clusterUid)
      for pvcNode in pvcsByCluster.getOrDefault(clusterName, @[]):
        let instanceName = pvcNode.labelOf(LabelInstanceName)
        if instanceName == inst.identity.instanceName:
          inst.storage.add(StorageIdentity(
            pvcRef: pvcNode.resourceRefOf(rkPvc),
            instanceName: instanceName,
            role: pvcNode.labelOf(LabelPvcRole),
            volumeName: strField(pvcNode, "spec", "volumeName")))
      for jobNode in jobsByCluster.getOrDefault(clusterName, @[]):
        let jobInstance = jobNode.labelOf(LabelInstanceName)
        let jobRole = jobNode.labelOf("cnpg.io/jobRole")
        if jobInstance == inst.identity.instanceName and
           jobRole in ["initdb", "join", "pg_basebackup", "recovery"]:
          inst.bootstrapJobActive = ObservedBool(state: esObserved, value: true)
      cluster.instances.add(inst)
    for jobNode in jobsByCluster.getOrDefault(clusterName, @[]):
      let jobRole = jobNode.labelOf("cnpg.io/jobRole")
      if jobRole in ["initdb", "join", "pg_basebackup", "recovery"]:
        cluster.instances.add(InstanceObservation(
          identity: PodIdentity(
            instanceName: jobNode.labelOf(LabelInstanceName),
            podRef: jobNode.resourceRefOf(rkJob)),
          phase: ppPending,
          ready: ObservedBool(state: esMissing,
            detail: "bootstrap job does not report pod readiness"),
          instanceRoleLabel: Observed(state: esMissing,
            detail: "bootstrap job does not carry an instance role"),
          legacyRoleLabel: Observed(state: esMissing,
            detail: "bootstrap job does not carry a role label"),
          nodeName: Observed(state: esMissing,
            detail: "bootstrap job does not report a node"),
          ownedByCluster: Evidence(state: esObserved),
          fenced: ObservedBool(state: esObserved, value: false),
          bootstrapJobActive: ObservedBool(state: esObserved, value: true)))
    let leases = leasesByCluster.getOrDefault(clusterName, @[])
    if leases.len > 0:
      cluster.leasePresent = ObservedBool(state: esObserved, value: true)
      cluster.leaseHolder = Observed(state: esObserved,
        value: leases[0].strField("spec", "holderIdentity"))
    else:
      cluster.leasePresent = ObservedBool(state: esMissing,
        detail: "no primary lease was observed")
      cluster.leaseHolder = Observed(state: esMissing,
        detail: "no primary lease was observed")
    collection.clusters.add(cluster)

  (true, collection, "")
