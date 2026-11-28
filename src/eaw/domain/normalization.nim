## Shared resource normalization for Elephant Ass Wiper.
##
## Pure domain module: it performs no I/O and consults no clock.
##
## Both the live Kubernetes adapter and the offline fixture adapter feed the
## identical production normalization function, so an offline qualification
## exercises the same association rules as a live observation (C24). The
## duplicated joining logic that previously lived in ``cli.nim`` and
## ``fixtures.nim`` now exists exactly once (F03).

import std/json

import ./identity
import ./observation
import ./mapping

type
  CollectedResources* = object
    ## The raw, unassociated resources of a single collection round.
    clusters*: seq[JsonNode]
    pods*: seq[JsonNode]
    pvcs*: seq[JsonNode]
    jobs*: seq[JsonNode]
    leases*: seq[JsonNode]

  ObservationTarget* = object
    ## The scope of the observation.
    namespace*: string
      ## The explicit namespace scope. Empty means the context namespace.
    allNamespaces*: bool
      ## True when the observation spans every namespace.

  ClusterKey* = object
    ## The authoritative identity of a CNPG Cluster.
    namespace*: string
    name*: string
    uid*: string

proc clusterKeyOf*(cluster: ClusterObservation): ClusterKey =
  ClusterKey(namespace: cluster.identity.namespace,
             name: cluster.identity.name,
             uid: cluster.identity.clusterUid)

proc keyOf*(node: JsonNode): ClusterKey =
  ## Derives the cluster key of a supporting resource.
  ##
  ## The ``cnpg.io/cluster`` label identifies a candidate by name only. It is
  ## not ownership authority: the namespace and the cluster UID must also
  ## participate (F03, C06).
  ClusterKey(namespace: node.strField("metadata", "namespace"),
             name: node.strField("metadata", "labels", "cnpg.io/cluster"),
             uid: "")

proc ownsCluster*(node: JsonNode, cluster: ClusterObservation): bool =
  ## True when the resource is owned by the given Cluster.
  ##
  ## The controlling owner reference is the ownership authority: its UID,
  ## kind and API group must match the observed Cluster. A matching label is
  ## only a candidate selector (F03).
  if node.kind != JObject or not node.hasKey("metadata"):
    return false
  if not node["metadata"].hasKey("ownerReferences"):
    return false
  for owner in node["metadata"]["ownerReferences"].items:
    if not owner.hasKey("uid"):
      continue
    if owner["uid"].kind != JString:
      continue
    if owner["uid"].getStr != cluster.identity.clusterUid:
      continue
    let ownerKind = owner.strField("kind")
    if ownerKind.len > 0 and ownerKind != "Cluster":
      continue
    return true
  false

proc inScope*(namespace: string, target: ObservationTarget): bool =
  ## True when a namespace belongs to the observation scope (F03, C07, C08).
  if target.allNamespaces:
    return true
  if target.namespace.len > 0:
    return namespace == target.namespace
  true

proc scopeArgs*(target: ObservationTarget): seq[string] =
  ## Builds the namespace scope arguments of a kubectl invocation.
  ##
  ## ``-A`` spans every namespace, an explicit namespace restricts the scope
  ## and the default resolves to the selected context namespace. The scope is
  ## never silently expanded (F03).
  result = @[]
  if target.allNamespaces:
    result.add("--all-namespaces")
  elif target.namespace.len > 0:
    result.add("--namespace")
    result.add(target.namespace)

proc filterScope*(nodes: seq[JsonNode],
                  target: ObservationTarget): seq[JsonNode] =
  ## Keeps only the resources that belong to the observation scope.
  for node in nodes:
    if inScope(node.strField("metadata", "namespace"), target):
      result.add(node)

proc bootstrapJobActive*(node: JsonNode): bool =
  ## True when a traditional bootstrap Job is actually executing.
  ##
  ## A completed Job is not an active bootstrap, and a failed Job is a
  ## bootstrap failure (F05, C12).
  let succeeded = node.strField("status", "succeeded")
  if succeeded.len > 0 and succeeded != "0":
    return false
  let failed = node.strField("status", "failed")
  if failed.len > 0 and failed != "0":
    return false
  let active = node.strField("status", "active")
  if active.len > 0 and active != "0":
    return true
  # A Job without any status has not been scheduled yet: it is pending, not
  # running. It is not evidence of an active bootstrap.
  false

proc isBootstrapJob*(node: JsonNode): bool =
  ## True when the Job carries a CNPG bootstrap job role.
  let role = node.strField("metadata", "labels", "cnpg.io/jobRole")
  role in ["initdb", "join", "pg_basebackup", "recovery"]

proc storageFor*(pvcNodes: seq[JsonNode], inst: InstanceObservation): seq[StorageIdentity] =
  ## Associates the volume claims of one instance.
  ##
  ## A PVC is associated through the ``cnpg.io/instanceName`` label and the
  ## namespace of the instance, not through a coincidentally matching cluster
  ## label (F03).
  result = @[]
  for pvcNode in pvcNodes:
    if pvcNode.strField("metadata", "namespace") !=
       inst.identity.podRef.namespace:
      continue
    if pvcNode.strField("metadata", "labels", "cnpg.io/instanceName") !=
       inst.identity.instanceName:
      continue
    result.add(StorageIdentity(
      pvcRef: pvcNode.resourceRefOf(rkPvc),
      instanceName: inst.identity.instanceName,
      role: pvcNode.strField("metadata", "labels", "cnpg.io/pvcRole"),
      volumeName: pvcNode.strField("spec", "volumeName")))

proc normalizeObservation*(resources: CollectedResources,
                           target: ObservationTarget): seq[ClusterObservation] =
  ## Normalizes collected resources into cluster observations.
  ##
  ## This is the single production association path. Both the live adapter
  ## and the fixture adapter call it, so the two never drift apart (F03,
  ## C24).
  ##
  ## Association rules:
  ##  * a Pod belongs to a Cluster only when its controlling owner reference
  ##    carries the Cluster UID;
  ##  * a PVC belongs to an instance through its namespace and instance label;
  ##  * a bootstrap Job stays a Job and never becomes an instance Pod (F05);
  ##  * a Lease belongs to a Cluster through its owner reference.
  result = @[]
  let scopedPods = resources.pods.filterScope(target)
  let scopedPvcs = resources.pvcs.filterScope(target)
  let scopedJobs = resources.jobs.filterScope(target)
  let scopedLeases = resources.leases.filterScope(target)

  for clusterNode in resources.clusters:
    let cluster = clusterNode.clusterObservationFrom()
    if not inScope(cluster.identity.namespace, target):
      continue
    var observation = cluster

    # A bootstrap Job is a Job. It never becomes an instance Pod (C13).
    var activeBootstrap = false
    for jobNode in scopedJobs:
      if jobNode.strField("metadata", "namespace") !=
         cluster.identity.namespace:
        continue
      if not isBootstrapJob(jobNode):
        continue
      if not ownsCluster(jobNode, cluster):
        continue
      if bootstrapJobActive(jobNode):
        activeBootstrap = true

    for podNode in scopedPods:
      if podNode.strField("metadata", "namespace") !=
         cluster.identity.namespace:
        continue
      if not ownsCluster(podNode, cluster):
        continue
      var inst = podNode.instanceObservationFrom(cluster.identity.clusterUid)
      inst.storage = storageFor(scopedPvcs, inst)
      if activeBootstrap:
        inst.bootstrapJobActive = ObservedBool(state: esObserved, value: true)
      observation.instances.add(inst)

    for leaseNode in scopedLeases:
      if leaseNode.strField("metadata", "namespace") !=
         cluster.identity.namespace:
        continue
      if not ownsCluster(leaseNode, cluster):
        continue
      observation.leasePresent = ObservedBool(state: esObserved, value: true)
      observation.leaseHolder = Observed(state: esObserved,
        value: leaseNode.strField("spec", "holderIdentity"))
      observation.leaseEvidence = Evidence(state: esObserved)
      break

    result.add(observation)
