## Lifecycle classification for Elephant Ass Wiper.
##
## Pure domain module. Classification is conservative: an unknown operator
## phase, a missing primary identity or conflicting role evidence never
## resolves to a healthy lifecycle.

import std/tables

import ./identity, ./observation

type
  ClusterLifecycle* = enum
    ## The lifecycle of a CNPG Cluster as derived from observed evidence.
    clUnknown
    clHealthy
    clDegraded
    clBootstrapping
    clScaling
    clUpdating
    clFailover
    clSwitchover
    clMaintenance
    clHibernated

  InstanceRole* = enum
    ## The role of an instance. Current-primary and target-primary membership
    ## are tracked separately so that neither is lost.
    irUnknown
    irPrimary
    irTargetPrimary
    irReplica
    irUnhealthy
    irDiverged

  LifecycleEvidence* = object
    ## The facts that drove a lifecycle classification.
    phaseText*: string
    phaseRecognized*: bool
    currentPrimary*: string
    targetPrimary*: string
    primaryEvidence*: EvidenceState
    conflictingRoleEvidence*: bool
    ownershipConflict*: bool
    missingPrimary*: bool
    duplicateInstance*: bool
    bootstrapping*: bool
    updating*: bool
    scaling*: bool
    transitioning*: bool
    maintenance*: bool
    hibernated*: bool
    diverged*: bool
    allReady*: bool
    anyNotReady*: bool
    desiredInstances*: int
    observedInstances*: int

const
  PhasesHealthy* = "Cluster in healthy state"
  PhasesSwitchover* = "Switchover in progress"
  PhasesFailover* = "Failing over"
  PhasesFirstPrimary* = "Setting up primary"
  PhasesCreatingReplica* = "Creating a new replica"
  PhasesUpgrade* = "Upgrading cluster"
  PhasesMajorUpgrade* = "Upgrading Postgres major version"
  PhasesUpgradeDelayed* = "Cluster upgrade delayed"
  PhasesWaitingForUser* = "Waiting for user action"
  PhasesInplacePrimaryRestart* = "Primary instance is being restarted in-place"
  PhasesInplaceDeletePrimaryRestart* = "Primary instance is being restarted without a switchover"
  PhasesUnknownPlugin* = "Cluster cannot proceed to reconciliation due to an unknown plugin being required"
  PhasesFailurePlugin* = "Cluster cannot proceed to reconciliation due to an error while interacting with plugins"
  PhasesImageCatalogError* = "Cluster has incomplete or invalid image catalog"
  PhasesUnrecoverable* = "Cluster is unrecoverable and needs manual intervention"
  PhasesWaitingForInstances* = "Waiting for the instances to become active"
  PhasesOnlineUpgrading* = "Online upgrade in progress"
  PhasesApplyingConfiguration* = "Applying configuration"
  PhasesReplicaClusterPromotion* = "Promoting to primary cluster"
  PhasesCannotCreateClusterObjects* = "Unable to create required cluster objects"
  PhasesDefinitionInvalid* = "Invalid cluster definition"

proc isHealthyPhase*(phase: string): bool =
  phase == PhasesHealthy

proc classifyLifecycle*(cluster: ClusterObservation): ClusterLifecycle =
  ## Derives the cluster lifecycle from the observed evidence.
  ##
  ## Conservative rules:
  ##  * hibernation is checked first, it overrides the reported phase;
  ##  * unknown or unrecognised phases never yield a healthy lifecycle;
  ##  * conflicting role evidence and ownership conflicts yield clUnknown.
  let phaseText = if cluster.phase.isKnown: cluster.phase.value else: ""
  var evidence: LifecycleEvidence
  evidence.phaseText = phaseText
  evidence.phaseRecognized = phaseText.len > 0
  evidence.currentPrimary =
    if cluster.currentPrimary.isKnown: cluster.currentPrimary.value else: ""
  evidence.targetPrimary =
    if cluster.targetPrimary.isKnown: cluster.targetPrimary.value else: ""
  evidence.primaryEvidence = cluster.currentPrimary.state
  evidence.desiredInstances =
    if cluster.desiredInstances.isKnown: cluster.desiredInstances.value else: 0
  evidence.observedInstances = cluster.instances.len

  # Conflicting or unavailable primary identity.
  if cluster.currentPrimary.state == esConflicting:
    evidence.conflictingRoleEvidence = true
  if cluster.targetPrimary.state == esConflicting:
    evidence.conflictingRoleEvidence = true

  # Ownership conflicts between the Pod owner reference and the Cluster UID.
  for inst in cluster.instances:
    if inst.ownedByCluster.state == esConflicting:
      evidence.ownershipConflict = true
    if inst.ownedByCluster.state == esUnavailable or
       inst.ownedByCluster.state == esUnsupported:
      evidence.ownershipConflict = true

  # Role conflicts: an instance claiming to be primary while it is not the
  # recorded current primary is a contradiction.
  for inst in cluster.instances:
    let role = inst.instanceRoleLabel
    if role.state == esConflicting:
      evidence.conflictingRoleEvidence = true
    if role.isKnown and role.value == "primary" and
       evidence.currentPrimary.len > 0 and
       inst.identity.instanceName != evidence.currentPrimary:
      evidence.conflictingRoleEvidence = true

  # Bootstrap: CNPG 1.31+ uses init containers, earlier versions use Jobs.
  for inst in cluster.instances:
    if inst.bootstrapJobActive.isKnown and inst.bootstrapJobActive.value:
      evidence.bootstrapping = true
    for container in inst.initContainers:
      if container in ["bootstrap", "join", "initdb", "pg_basebackup",
                       "restore", "snapshot"]:
        evidence.bootstrapping = true

  # Divergence is reported by the operator from CNPG 1.31 onwards.
  if cluster.divergedInstances.len > 0:
    evidence.diverged = true

  # Readiness roll-up.
  var readyCount = 0
  var notReady = false
  var readinessUnknown = false
  for inst in cluster.instances:
    if inst.ready.isKnown:
      if inst.ready.value:
        inc readyCount
      else:
        notReady = true
    else:
      readinessUnknown = true
  evidence.allReady = cluster.instances.len > 0 and readyCount == cluster.instances.len
  evidence.anyNotReady = notReady or readinessUnknown

  # Desired vs observed topology.
  if evidence.desiredInstances > 0 and
     evidence.observedInstances != evidence.desiredInstances:
    evidence.scaling = true

  # A missing or unavailable primary identity is never a healthy reading.
  if cluster.currentPrimary.state != esObserved:
    evidence.missingPrimary = true
  elif evidence.currentPrimary.len == 0:
    evidence.missingPrimary = true

  # Two observations of the same instance name are an identity conflict.
  var seenNames = initTable[string, bool]()
  for inst in cluster.instances:
    let name = inst.identity.instanceName
    if name in seenNames:
      evidence.duplicateInstance = true
    else:
      seenNames[name] = true

  # Maintenance and hibernation annotations.
  if cluster.hibernated.isKnown and cluster.hibernated.value:
    evidence.hibernated = true
  if cluster.fencedInstances.len > 0:
    evidence.maintenance = true

  case phaseText
  of PhasesSwitchover:
    evidence.transitioning = true
  of PhasesFailover:
    evidence.transitioning = true
  of PhasesFirstPrimary, PhasesCreatingReplica, PhasesWaitingForInstances:
    evidence.bootstrapping = true
  of PhasesUpgrade, PhasesMajorUpgrade, PhasesOnlineUpgrading, PhasesUpgradeDelayed:
    evidence.updating = true
  of PhasesApplyingConfiguration:
    evidence.updating = true
  of PhasesInplacePrimaryRestart, PhasesInplaceDeletePrimaryRestart:
    evidence.updating = true
  of PhasesWaitingForUser:
    evidence.transitioning = true
  of PhasesReplicaClusterPromotion:
    evidence.transitioning = true
  of PhasesHealthy:
    discard
  else:
    # Unrecognised operator phase: the lifecycle stays unknown.
    evidence.phaseRecognized = false

  # Current primary and target primary differing is a transition.
  if evidence.currentPrimary.len > 0 and evidence.targetPrimary.len > 0 and
     evidence.currentPrimary != evidence.targetPrimary:
    evidence.transitioning = true

  result =
    if evidence.hibernated:
      clHibernated
    elif evidence.conflictingRoleEvidence or evidence.ownershipConflict:
      clUnknown
    elif evidence.missingPrimary or evidence.duplicateInstance:
      clUnknown
    elif not evidence.phaseRecognized:
      clUnknown
    elif evidence.transitioning:
      if phaseText == PhasesFailover: clFailover else: clSwitchover
    elif evidence.bootstrapping:
      clBootstrapping
    elif evidence.updating:
      clUpdating
    elif evidence.scaling:
      clScaling
    elif evidence.maintenance:
      clMaintenance
    elif phaseText == PhasesHealthy and not evidence.anyNotReady and
         not evidence.diverged:
      clHealthy
    elif phaseText == PhasesHealthy:
      clDegraded
    else:
      clUnknown

proc roleOf*(cluster: ClusterObservation, inst: InstanceObservation): InstanceRole =
  ## Derives the effective role of one instance.
  ##
  ## A designated (target) primary keeps its target-primary role even while a
  ## different instance is still the current primary.
  if cluster.isDiverged(inst.identity.instanceName):
    return irDiverged
  let currentPrimary =
    if cluster.currentPrimary.isKnown: cluster.currentPrimary.value else: ""
  let targetPrimary =
    if cluster.targetPrimary.isKnown: cluster.targetPrimary.value else: ""
  if targetPrimary.len > 0 and inst.identity.instanceName == targetPrimary:
    return irTargetPrimary
  if currentPrimary.len > 0 and inst.identity.instanceName == currentPrimary:
    return irPrimary
  if inst.instanceRoleLabel.isKnown:
    case inst.instanceRoleLabel.value
    of "primary": return irPrimary
    of "replica": return irReplica
    of "unhealthy": return irUnhealthy
    else: discard
  if inst.legacyRoleLabel.isKnown:
    case inst.legacyRoleLabel.value
    of "primary": return irPrimary
    of "replica": return irReplica
    of "unhealthy": return irUnhealthy
    else: discard
  irUnknown

proc `$`*(lifecycle: ClusterLifecycle): string =
  case lifecycle
  of clUnknown: "UNKNOWN"
  of clHealthy: "HEALTHY"
  of clDegraded: "DEGRADED"
  of clBootstrapping: "BOOTSTRAPPING"
  of clScaling: "SCALING"
  of clUpdating: "UPDATING"
  of clFailover: "FAILOVER"
  of clSwitchover: "SWITCHOVER"
  of clMaintenance: "MAINTENANCE"
  of clHibernated: "HIBERNATED"

proc `$`*(role: InstanceRole): string =
  case role
  of irUnknown: "UNKNOWN"
  of irPrimary: "PRIMARY"
  of irTargetPrimary: "TARGET_PRIMARY"
  of irReplica: "REPLICA"
  of irUnhealthy: "UNHEALTHY"
  of irDiverged: "DIVERGED"
