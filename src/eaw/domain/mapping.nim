## CloudNativePG-specific mapping for Elephant Ass Wiper.
##
## Translates raw Kubernetes JSON into the pure domain observation types.
## This module is version aware: the CNPG operator changes its lifecycle
## semantics between releases, and EAW must never assume a hardcoded
## internal structure.

import std/[json, strutils, tables]

import ./identity
import ./observation
import ./compatibility

const
  LabelCluster* = "cnpg.io/cluster"
  LabelInstanceName* = "cnpg.io/instanceName"
  LabelInstanceRole* = "cnpg.io/instanceRole"
  LabelPodRole* = "cnpg.io/podRole"
  LabelPvcRole* = "cnpg.io/pvcRole"
  LabelLegacyRole* = "role"
  AnnotationOperatorVersion* = "cnpg.io/operatorVersion"
  AnnotationHibernation* = "cnpg.io/hibernation"
  AnnotationFencedInstances* = "cnpg.io/fencedInstances"
  AnnotationUnrecoverable* = "alpha.cnpg.io/unrecoverable"

  # CNPG 1.31+ reports diverged instances natively.
  MinVersionWithDivergence* = "1.31.0"

proc strField*(node: JsonNode, path: varargs[string]): string =
  ## Reads a nested string field, returning "" when absent.
  var current = node
  for key in path:
    if current.kind != JObject or not current.hasKey(key):
      return ""
    current = current[key]
  if current.kind == JString:
    current.getStr()
  elif current.kind == JInt:
    $current.getInt
  else:
    ""

proc boolField*(node: JsonNode, path: varargs[string]): bool =
  ## Reads a nested boolean field, returning false when absent.
  var current = node
  for key in path:
    if current.kind != JObject or not current.hasKey(key):
      return false
    current = current[key]
  if current.kind == JBool:
    current.getBool
  else:
    false

proc intEvidenceState(node: JsonNode): EvidenceState =
  ## The evidence state of an integer shaped field.
  ##
  ## A field of the wrong type is invalid evidence. It must never become an
  ## observed zero (C05, F02).
  if node.kind != JInt:
    return esInvalid
  esObserved

proc intField(node: JsonNode, path: varargs[string]): int =
  ## Reads a nested integer field, returning 0 when absent.
  var current = node
  for key in path:
    if current.kind != JObject or not current.hasKey(key):
      return 0
    current = current[key]
  if current.kind == JInt:
    current.getInt
  else:
    0

proc labelOf*(node: JsonNode, label: string): string =
  ## Reads a metadata label.
  strField(node, "metadata", "labels", label)

proc annotationOf*(node: JsonNode, annotation: string): string =
  ## Reads a metadata annotation.
  strField(node, "metadata", "annotations", annotation)

proc resourceRefOf*(node: JsonNode, kind: ResourceKind): ResourceRef =
  ## Builds a resource reference from a Kubernetes object.
  result.kind = kind
  result.namespace = strField(node, "metadata", "namespace")
  result.name = strField(node, "metadata", "name")
  result.uid = strField(node, "metadata", "uid")
  result.resourceVersion = strField(node, "metadata", "resourceVersion")
  result.generation = int64(intField(node, "metadata", "generation"))

proc podPhaseOf(node: JsonNode): PodPhase =
  ## Maps the Kubernetes Pod phase onto the domain Pod phase.
  case strField(node, "status", "phase")
  of "Pending": ppPending
  of "Running": ppRunning
  of "Succeeded": ppSucceeded
  of "Failed": ppFailed
  else: ppUnknown

proc readyConditionOf(node: JsonNode): ObservedBool =
  ## Reads the Pod Ready condition.
  if node.kind != JObject or not node.hasKey("status"):
    return ObservedBool(state: esMissing, detail: "pod status was not reported")
  if not node["status"].hasKey("conditions"):
    return ObservedBool(state: esMissing, detail: "pod conditions were not reported")
  for cond in node["status"]["conditions"].items:
    if strField(cond, "type") == "Ready":
      let status = strField(cond, "status")
      case status
      of "True": return ObservedBool(state: esObserved, value: true)
      of "False": return ObservedBool(state: esObserved, value: false)
      else: return ObservedBool(state: esConflicting,
                                 detail: "readiness condition is " & status)
  ObservedBool(state: esMissing, detail: "no Ready condition was reported")

proc ownerInfo(node: JsonNode): (string, string, string) =
  ## Returns (ownerUid, ownerKind, ownerName) of the controlling owner.
  if node.kind != JObject or not node.hasKey("metadata"):
    return ("", "", "")
  if not node["metadata"].hasKey("ownerReferences"):
    return ("", "", "")
  for owner in node["metadata"]["ownerReferences"].items:
    if boolField(owner, "controller"):
      return (strField(owner, "uid"), strField(owner, "kind"),
              strField(owner, "name"))
  ("", "", "")

proc parseFencedInstances*(value: string): (seq[string], bool, bool) =
  ## Parses the ``cnpg.io/fencedInstances`` annotation.
  ##
  ## The annotation holds a JSON list of instance names. The wildcard form
  ## ``["*"]`` fences every instance of the cluster (C17).
  ##
  ## A malformed value is NOT an empty list: that would silently report every
  ## instance as unfenced. The malformed value is reported as conflicting
  ## evidence instead (F07, C16, A19).
  ##
  ## The three results are (instances, wildcard, wellFormed).
  if value.len == 0:
    return (@[], false, true)
  try:
    let node = parseJson(value)
    if node.kind != JArray:
      return (@[], false, false)
    var names: seq[string] = @[]
    var wildcard = false
    for item in node.items:
      if item.kind != JString:
        return (@[], false, false)
      let name = item.getStr
      if name == "*":
        wildcard = true
      names.add name
    (names, wildcard, true)
  except JsonParsingError:
    (@[], false, false)

proc initContainerState*(node: JsonNode, containerName: string): Observed =
  ## Reads the execution state of a named init container.
  ##
  ## A completed init container is not evidence of an active bootstrap (F05,
  ## C14). The container is only reported as running or pending while it is
  ## actually executing.
  if node.kind != JObject or not node.hasKey("status"):
    return Observed(state: esMissing, detail: "pod status was not reported")
  if not node["status"].hasKey("initContainerStatuses"):
    return Observed(state: esMissing,
      detail: "init container statuses were not reported")
  for entry in node["status"]["initContainerStatuses"].items:
    if strField(entry, "name") != containerName:
      continue
    if not entry.hasKey("state"):
      return Observed(state: esMissing,
        detail: "the init container state was not reported")
    let stateNode = entry["state"]
    if stateNode.kind != JObject:
      return Observed(state: esInvalid,
        detail: "the init container state is malformed")
    for key in stateNode.keys:
      if key.len > 0:
        return Observed(state: esObserved, value: key)
    return Observed(state: esMissing,
      detail: "the init container state was not reported")
  Observed(state: esMissing, detail: "the init container was not reported")

proc clusterObservationFrom*(node: JsonNode): ClusterObservation =
  ## Maps a CNPG Cluster object onto the domain observation.
  var cluster: ClusterObservation
  cluster.identity.clusterRef = resourceRefOf(node, rkCnpgCluster)
  cluster.identity.namespace = cluster.identity.clusterRef.namespace
  cluster.identity.name = cluster.identity.clusterRef.name
  cluster.identity.clusterUid = cluster.identity.clusterRef.uid
  cluster.identity.generation = cluster.identity.clusterRef.generation
  cluster.identity.resourceVersion = cluster.identity.clusterRef.resourceVersion
  cluster.identity.operatorVersion = annotationOf(node, AnnotationOperatorVersion)
  cluster.identity.cnpgApiVersion = strField(node, "apiVersion")

  # Desired topology.
  if node.kind == JObject and node.hasKey("spec"):
    if node["spec"].hasKey("instances"):
      cluster.desiredInstances = ObservedInt(state: esObserved,
        value: intField(node, "spec", "instances"))
    else:
      cluster.desiredInstances = ObservedInt(state: esMissing,
        detail: "spec.instances was not reported")
  else:
    cluster.desiredInstances = ObservedInt(state: esMissing,
      detail: "cluster spec was not reported")

  # Reported status.
  if node.kind == JObject and node.hasKey("status"):
    # A wrongly typed field is invalid evidence, never an observed zero
    # (C05, F02).
    if node["status"].hasKey("instances"):
      cluster.statusInstances = ObservedInt(state: intEvidenceState(
        node["status"]["instances"]), value: intField(node, "status", "instances"))
    if node["status"].hasKey("readyInstances"):
      cluster.readyInstances = ObservedInt(state: intEvidenceState(
        node["status"]["readyInstances"]),
        value: intField(node, "status", "readyInstances"))
    if node["status"].hasKey("phase"):
      cluster.phase = Observed(state: esObserved,
        value: strField(node, "status", "phase"))
      cluster.phaseReason = Observed(state: esObserved,
        value: strField(node, "status", "phaseReason"))
    else:
      cluster.phase = Observed(state: esMissing, detail: "status.phase was not reported")
    if node["status"].hasKey("currentPrimary"):
      cluster.currentPrimary = Observed(state: esObserved,
        value: strField(node, "status", "currentPrimary"))
    else:
      cluster.currentPrimary = Observed(state: esMissing,
        detail: "status.currentPrimary was not reported")
    if node["status"].hasKey("targetPrimary"):
      cluster.targetPrimary = Observed(state: esObserved,
        value: strField(node, "status", "targetPrimary"))
    else:
      cluster.targetPrimary = Observed(state: esMissing,
        detail: "status.targetPrimary was not reported")
    if node["status"].hasKey("divergedInstances"):
      for name, _ in node["status"]["divergedInstances"].pairs:
        cluster.divergedInstances.add(name)
    cluster.reconciledGeneration = int64(intField(node, "status",
      "observedGeneration"))
  else:
    cluster.phase = Observed(state: esMissing, detail: "cluster status was not reported")
    cluster.currentPrimary = Observed(state: esMissing,
      detail: "cluster status was not reported")
    cluster.targetPrimary = Observed(state: esMissing,
      detail: "cluster status was not reported")

  # Hibernation.
  let hibernation = annotationOf(node, AnnotationHibernation)
  if hibernation.len > 0:
    cluster.hibernated = ObservedBool(state: esObserved,
      value: hibernation.toLowerAscii == "on")
  else:
    cluster.hibernated = ObservedBool(state: esObserved, value: false)

  # Fencing. A malformed annotation is conflicting evidence, never an
  # authoritative "no instance is fenced" (F07, C16).
  let fencingValue = annotationOf(node, AnnotationFencedInstances)
  let (fencedNames, fencingWildcard, fencingWellFormed) =
    parseFencedInstances(fencingValue)
  cluster.fencedInstances = fencedNames
  cluster.fencingWildcard = ObservedBool(state: esObserved,
    value: fencingWildcard)
  if fencingValue.len == 0:
    cluster.fencingEvidence = Evidence(state: esObserved,
      detail: "no instance is administratively fenced")
  elif fencingWellFormed:
    cluster.fencingEvidence = Evidence(state: esObserved)
  else:
    cluster.fencingEvidence = Evidence(state: esConflicting,
      detail: "the fenced instances annotation is malformed")

  # Native divergence detection is a capability. Its absence is not the
  # absence of diverged instances (F07, C20).
  let divergenceCapability = capabilityForVersion(cluster.identity.operatorVersion,
    CapabilityDivergence)
  cluster.capabilities.add(divergenceCapability)
  cluster.divergenceEvidence =
    if divergenceCapability.support == csSupported:
      Evidence(state: esObserved)
    elif divergenceCapability.support == csUnsupported:
      Evidence(state: esUnsupported,
        detail: "the deployed operator does not report divergence natively")
    else:
      Evidence(state: esUnknown,
        detail: "the divergence detection capability is unknown")

  # The reconciliation generation is only authoritative when the operator
  # reported it (F07).
  if node.kind == JObject and node.hasKey("status") and
     node["status"].hasKey("observedGeneration"):
    cluster.reconciledGenerationEvidence = Evidence(state: esObserved)
  else:
    cluster.reconciledGenerationEvidence = Evidence(state: esMissing,
      detail: "status.observedGeneration was not reported")

  # The primary Lease capability depends on the deployed operator contract.
  let leaseCapability = capabilityForVersion(cluster.identity.operatorVersion,
    CapabilityPrimaryLease)
  cluster.capabilities.add(leaseCapability)

  # Instance status roll-up reported by the operator.
  if node.kind == JObject and node.hasKey("status"):
    if node["status"].hasKey("instancesStatus"):
      for status, names in node["status"]["instancesStatus"].pairs:
        if names.kind != JArray:
          continue
        for name in names.items:
          if name.kind == JString:
            cluster.instanceStatus[name.getStr] = status
  cluster

proc instanceObservationFrom*(node: JsonNode,
                              clusterUid: string): InstanceObservation =
  ## Maps a Pod onto the domain instance observation.
  var inst: InstanceObservation
  inst.identity.podRef = resourceRefOf(node, rkPod)
  let instanceName = labelOf(node, LabelInstanceName)
  if instanceName.len > 0:
    inst.identity.instanceName = instanceName
  else:
    inst.identity.instanceName = inst.identity.podRef.name
  inst.phase = podPhaseOf(node)
  inst.ready = readyConditionOf(node)

  let role = labelOf(node, LabelInstanceRole)
  if role.len > 0:
    inst.instanceRoleLabel = Observed(state: esObserved, value: role)
  else:
    inst.instanceRoleLabel = Observed(state: esMissing,
      detail: "cnpg.io/instanceRole label was not reported")
  let legacyRole = labelOf(node, LabelLegacyRole)
  if legacyRole.len > 0:
    inst.legacyRoleLabel = Observed(state: esObserved, value: legacyRole)
  else:
    inst.legacyRoleLabel = Observed(state: esMissing,
      detail: "deprecated role label was not reported")

  let nodeName = strField(node, "spec", "nodeName")
  if nodeName.len > 0:
    inst.nodeName = Observed(state: esObserved, value: nodeName)
  else:
    inst.nodeName = Observed(state: esMissing, detail: "node name was not reported")

  # The Pod ADDRESS. The address is the evidence that ties an HTTP peer
  # to this Pod, and an unobserved address never establishes a peer
  # (B-R04).
  let podAddress = strField(node, "status", "podIP")
  if podAddress.len > 0:
    inst.identity.podAddress = podAddress

  let (ownerUid, ownerKind, ownerName) = ownerInfo(node)
  inst.identity.ownerClusterUid = ownerUid
  inst.identity.ownerKind = ownerKind
  inst.identity.ownerName = ownerName
  if ownerUid.len == 0:
    inst.ownedByCluster = ObservedBool(state: esMissing,
      detail: "pod has no controlling owner reference")
  elif clusterUid.len == 0:
    inst.ownedByCluster = ObservedBool(state: esUnavailable,
      detail: "cluster identity is unknown")
  elif ownerUid == clusterUid:
    inst.ownedByCluster = ObservedBool(state: esObserved, value: true)
  else:
    inst.ownedByCluster = ObservedBool(state: esConflicting,
      detail: "pod owner reference does not match the observed cluster")

  inst.fenced = ObservedBool(state: esObserved, value: false)

  # The Pod deletion timestamp. A terminating instance is never a stable,
  # healthy instance (F07, C18).
  if node.kind == JObject and node.hasKey("metadata") and
     node["metadata"].hasKey("deletionTimestamp"):
    let deletion = strField(node, "metadata", "deletionTimestamp")
    inst.deleting = ObservedBool(state: esObserved, value: deletion.len > 0)
    inst.deletionTimestampPresent = deletion.len > 0
  else:
    inst.deleting = ObservedBool(state: esObserved, value: false)
    inst.deletionTimestampPresent = false

  # Only init containers are bootstrap evidence. Regular and ephemeral
  # containers are not (F05).
  if node.kind == JObject and node.hasKey("spec"):
    if node["spec"].hasKey("initContainers"):
      for container in node["spec"]["initContainers"].items:
        inst.initContainers.add(strField(container, "name"))

  # CNPG 1.31+ bootstrap evidence: the documented init container name plus
  # the bootstrap pending annotation (F05, C15).
  inst.bootstrapContainerState =
    initContainerState(node, BootstrapInitContainerName)
  let pending = annotationOf(node, AnnotationBootstrapPending)
  if pending.len > 0:
    inst.bootstrapPending = ObservedBool(state: esObserved,
      value: pending.toLowerAscii == "true")
  else:
    inst.bootstrapPending = ObservedBool(state: esMissing,
      detail: "the bootstrap pending annotation was not reported")
  inst.bootstrapEvidence = Evidence(state: esMissing,
    detail: "no bootstrap evidence was reported")
  inst
