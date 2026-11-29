## Shared resource normalization for Elephant Ass Wiper.
##
## Pure domain module: it performs no I/O and consults no clock.
##
## Both the live Kubernetes adapter and the offline fixture adapter feed the
## identical production normalization function, so an offline qualification
## exercises the same association rules as a live observation (C24). The
## duplicated joining logic that previously lived in ``cli.nim`` and
## ``fixtures.nim`` now exists exactly once (F03).

import std/[json, strutils]

import ./identity
import ./observation
import ./mapping
import ./lease
import ./cluster_configuration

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
  ## kind, API group and controller relationship must match the observed
  ## Cluster. A matching label is only a candidate selector (F03, R08).
  ##
  ## An owner reference that names the right UID but the wrong kind, the
  ## wrong API group, or that is not the controller, is NOT ownership.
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
    # The owner reference must be the CONTROLLING one. A non-controlling
    # reference to the same object is not ownership (R08).
    if not owner.boolField("controller"):
      continue
    let ownerKind = owner.strField("kind")
    if ownerKind.len > 0 and ownerKind != "Cluster":
      continue
    # The API group must be the CNPG group. An object of a different group
    # that happens to carry the same UID is not owned by the Cluster (R08).
    let ownerApi = owner.strField("apiVersion")
    if ownerApi.len > 0 and not ownerApi.startsWith("postgresql.cnpg.io/"):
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
  ## A Job is TERMINAL when its ``Complete`` or ``Failed`` condition is
  ## true. A Job that merely reports a nonzero failed-Pod count is
  ## RETRYING: it is still active and must not be read as a terminal
  ## failure (R09).
  ##
  ## The conditions are the authority. The counters are a fallback for a
  ## Job that reports no conditions at all.
  var sawCondition = false
  if node.kind == JObject and node.hasKey("status") and
     node["status"].kind == JObject and
     node["status"].hasKey("conditions") and
     node["status"]["conditions"].kind == JArray:
    for condition in node["status"]["conditions"].items:
      let conditionType = condition.strField("type")
      let status = condition.strField("status")
      if conditionType.len == 0 or status.len == 0:
        continue
      sawCondition = true
      if conditionType == "Complete" and status == "True":
        return false
      if conditionType == "Failed" and status == "True":
        return false
    if sawCondition:
      # The Job reports conditions and is neither Complete nor Failed: it
      # is still running or still retrying.
      return true
  # A Job without any condition is judged by its counters.
  let active = node.strField("status", "active")
  if active.len > 0 and active != "0":
    return true
  let succeeded = node.strField("status", "succeeded")
  if succeeded.len > 0 and succeeded != "0":
    return false
  let failed = node.strField("status", "failed")
  if failed.len > 0 and failed != "0":
    # A nonzero failed count without a terminal condition is a retrying
    # Job, not a failed one (R09).
    return true
  # A Job without any status has not been scheduled yet: it is pending, not
  # running. It is not evidence of an active bootstrap.
  false

proc isBootstrapJob*(node: JsonNode): bool =
  ## True when the Job carries a CNPG bootstrap job role.
  let role = node.strField("metadata", "labels", "cnpg.io/jobRole")
  role in ["initdb", "join", "pg_basebackup", "recovery"]

proc podClaimReferences*(podNode: JsonNode): seq[string] =
  ## The names of the PersistentVolumeClaims that a Pod actually mounts.
  ##
  ## The volume-claim reference is the ONLY storage identity authority: a
  ## label is a candidate selector, not an association. A PVC that carries a
  ## matching instance label but is mounted by no Pod is not the storage of
  ## that instance (R08).
  if podNode.kind != JObject:
    return @[]
  if not podNode.hasKey("spec"):
    return @[]
  if not podNode["spec"].hasKey("volumes"):
    return @[]
  if podNode["spec"]["volumes"].kind != JArray:
    return @[]
  for volume in podNode["spec"]["volumes"].items:
    if volume.kind != JObject:
      continue
    if not volume.hasKey("persistentVolumeClaim"):
      continue
    let claim = volume["persistentVolumeClaim"]
    if claim.kind != JObject:
      continue
    let name = claim.strField("claimName")
    if name.len > 0:
      result.add name

proc leaseCandidates*(leaseNodes: seq[JsonNode], cluster: ClusterObservation):
                 seq[JsonNode] =
  ## The candidate primary Leases of a Cluster.
  ##
  ## A Lease belongs to a Cluster through its controlling owner reference.
  ## The expected Lease NAME is the Cluster name, because the CNPG primary
  ## Lease is named after the cluster (R09).
  result = @[]
  for leaseNode in leaseNodes:
    if leaseNode.strField("metadata", "namespace") !=
       cluster.identity.namespace:
      continue
    if not ownsCluster(leaseNode, cluster):
      continue
    result.add leaseNode

proc collectLease*(leaseNodes: seq[JsonNode],
                   cluster: ClusterObservation;
                   observedAtUnix: int64 = 0): LeaseObservation =
  ## Reconciles the primary Lease evidence of a Cluster.
  ##
  ## The reconciliation is explicit (R09, B05):
  ##
  ##  * the expected Lease name is the Cluster name;
  ##  * several candidate Leases are a conflict, not a "first match wins";
  ##  * a single candidate with the WRONG name is NOT the primary Lease of
  ##    this Cluster, and it never establishes a primary identity;
  ##  * the holder is compared with the observed primary;
  ##  * the renew time and the lease duration determine the freshness, and
  ##    the freshness is EVALUATED against the observation time.
  var observation: LeaseObservation
  observation.present = ObservedBool(state: esUnobserved,
    detail: "no primary Lease was observed")
  observation.expired = ObservedBool(state: esUnobserved,
    detail: "the Lease freshness was not evaluated")
  observation.nameMatchesCluster = ObservedBool(state: esUnobserved,
    detail: "no candidate Lease was observed")
  let candidates = leaseCandidates(leaseNodes, cluster)
  observation.duplicateCandidates = candidates.len

  if candidates.len == 0:
    return observation

  # The expected Lease is the one named after the Cluster.
  var expected: seq[JsonNode] = @[]
  for leaseNode in candidates:
    if leaseNode.strField("metadata", "name") == cluster.identity.name:
      expected.add leaseNode

  var selected = expected
  if selected.len == 0:
    # No Lease carries the expected name. Since CNPG 1.30 the primary
    # election uses a Lease named after the Cluster, so a Lease with
    # another name is NOT the primary Lease of this Cluster. The candidate
    # is reported as contradictory evidence, never as a silent first match
    # (B05).
    selected = candidates
    observation.holderConflicts = candidates.len > 1
    observation.nameMatchesCluster = ObservedBool(state: esObserved,
      value: false)
  else:
    observation.nameMatchesCluster = ObservedBool(state: esObserved,
      value: true)

  var holders: seq[string] = @[]
  for leaseNode in selected:
    let holder = leaseNode.strField("spec", "holderIdentity")
    if holder.len > 0 and holder notin holders:
      holders.add holder
  if holders.len > 1:
    # Two candidate Leases disagree about the holder (R09).
    observation.holderConflicts = true

  observation.present = ObservedBool(state: esObserved, value: true)
  observation.name = selected[0].strField("metadata", "name")
  let holder = selected[0].strField("spec", "holderIdentity")
  if holder.len > 0:
    observation.holder = Observed(state: esObserved, value: holder)
  else:
    observation.holder = Observed(state: esMissing,
      detail: "the Lease reports no holder identity")

  let renew = selected[0].strField("spec", "renewTime")
  if renew.len > 0:
    observation.renewTime = Observed(state: esObserved, value: renew)
  else:
    observation.renewTime = Observed(state: esMissing,
      detail: "the Lease reports no renew time")

  let duration = selected[0].strField("spec", "leaseDurationSeconds")
  var durationSeconds = 0
  if duration.len > 0:
    try:
      durationSeconds = parseInt(duration)
      observation.leaseDurationSeconds = ObservedInt(state: esObserved,
        value: durationSeconds)
    except ValueError:
      observation.leaseDurationSeconds = ObservedInt(state: esInvalid,
        detail: "the Lease duration is not an integer")
  else:
    observation.leaseDurationSeconds = ObservedInt(state: esMissing,
      detail: "the Lease reports no duration")

  # The freshness is EVALUATED, not merely recorded (B05).
  #
  # The observation time is an INPUT: the domain never reads a clock. An
  # expired Lease does not establish a primary identity, so the expiry is
  # carried into the lifecycle classification.
  let renewText = selected[0].strField("spec", "renewTime")
  let expiry = leaseExpiryUnix(renewText, durationSeconds)
  if expiry > 0:
    observation.expiresAt = Observed(state: esObserved,
      value: $expiry)
  else:
    observation.expiresAt = Observed(state: esMissing,
      detail: "the Lease expiry could not be computed")
  let freshness = evaluateLeaseFreshness(renewText, durationSeconds,
    observedAtUnix)
  case freshness
  of ltoFresh:
    observation.expired = ObservedBool(state: esObserved, value: false)
  of ltoExpired:
    observation.expired = ObservedBool(state: esObserved, value: true)
  of ltoMalformed:
    observation.expired = ObservedBool(state: esInvalid,
      detail: "the Lease timestamps are malformed")
  of ltoUndetermined:
    observation.expired = ObservedBool(state: esUnobserved,
      detail: "the Lease freshness could not be determined")

  observation

proc storageFor*(pvcNodes: seq[JsonNode], inst: InstanceObservation;
                 claims: seq[string]): seq[StorageIdentity] =
  ## Associates the volume claims that an instance Pod actually mounts.
  ##
  ## A PVC is associated through the Pod volume-claim reference and the
  ## namespace of the instance. The instance label is NOT an association:
  ## a foreign or orphaned PVC that carries a matching label is never
  ## accepted as the storage of the instance (R08).
  ##
  ## A claim that the Pod references but that was not collected is not
  ## silently dropped: the observation records it as a missing resource
  ## (R08).
  result = @[]
  for claimName in claims:
    var found = false
    for pvcNode in pvcNodes:
      if pvcNode.strField("metadata", "namespace") !=
         inst.identity.podRef.namespace:
        continue
      if pvcNode.strField("metadata", "name") != claimName:
        continue
      found = true
      result.add(StorageIdentity(
        pvcRef: pvcNode.resourceRefOf(rkPvc),
        instanceName: inst.identity.instanceName,
        role: pvcNode.strField("metadata", "labels", "cnpg.io/pvcRole"),
        volumeName: pvcNode.strField("spec", "volumeName")))
      break
    if not found:
      # The Pod mounts a claim that was not observed. The claim is
      # recorded as missing evidence, never as an absent resource.
      result.add(StorageIdentity(
        pvcRef: ResourceRef(kind: rkPvc,
          namespace: inst.identity.podRef.namespace, name: claimName),
        instanceName: inst.identity.instanceName, role: "", volumeName: ""))

proc normalizeObservation*(resources: CollectedResources;
                           target: ObservationTarget;
                           observedAtUnix: int64 = 0): seq[ClusterObservation] =
  ## Normalizes collected resources into cluster observations.
  ##
  ## The observation time is an INPUT. The domain never reads a clock: the
  ## Lease freshness is evaluated against the time that the collector
  ## recorded (B05).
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
    # The OBSERVED configuration of the Cluster. The archive backend and
    # the managed slot prefix are derived from the observed specification,
    # never from a default and never from a synthetic manifest (B-R11).
    observation.configuration = clusterConfigurationOf(clusterNode)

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
        # A Pod in the namespace that the Cluster does not own is a
        # CONTRADICTORY candidate. It is recorded as a finding, never
        # silently discarded: its absence would otherwise make the
        # instance count look like a scale operation (R08).
        var ownerUid = ""
        if podNode.hasKey("metadata") and
           podNode["metadata"].hasKey("ownerReferences"):
          for owner in podNode["metadata"]["ownerReferences"].items:
            let uid = owner.strField("uid")
            if uid.len > 0:
              ownerUid = uid
              break
        observation.foreignPods.add(podNode.strField("metadata", "name"))
        observation.foreignPodOwners.add(ownerUid)
        continue
      var inst = podNode.instanceObservationFrom(cluster.identity.clusterUid)
      # The storage identity comes from the Pod volume-claim references,
      # never from the instance label (R08).
      inst.storage = storageFor(scopedPvcs, inst, podClaimReferences(podNode))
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

    # The primary Lease is reconciled explicitly. A conflicting holder, a
    # duplicate candidate and an unexpected Lease name are recorded, not
    # hidden (R09).
    observation.lease = collectLease(scopedLeases, cluster, observedAtUnix)
    if observation.lease.holderConflicts:
      observation.leaseEvidence = Evidence(state: esConflicting,
        detail: "the primary Lease candidates disagree about the holder")
      observation.leaseHolder = Observed(state: esConflicting,
        detail: "the primary Lease candidates disagree about the holder")
    elif observation.lease.present.isKnown:
      observation.leasePresent = observation.lease.present
      observation.leaseHolder = observation.lease.holder
      observation.leaseEvidence = Evidence(state: esObserved)
    # A Lease whose name is not the name of the Cluster is not the primary
    # Lease of this Cluster (B05).
    if observation.lease.nameMatchesCluster.isKnown and
       not observation.lease.nameMatchesCluster.value:
      observation.leaseEvidence = Evidence(state: esConflicting,
        detail: "the primary Lease does not carry the name of the cluster")
      observation.leaseHolder = Observed(state: esConflicting,
        detail: "the primary Lease does not carry the name of the cluster")
    # An EXPIRED Lease does not establish a primary identity (B05).
    if observation.lease.expired.isKnown and observation.lease.expired.value:
      observation.leaseEvidence = Evidence(state: esConflicting,
        detail: "the primary Lease was expired at the observation time")
      observation.leaseHolder = Observed(state: esConflicting,
        detail: "the primary Lease was expired at the observation time")

    result.add(observation)
