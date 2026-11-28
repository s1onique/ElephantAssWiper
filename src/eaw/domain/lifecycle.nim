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
    primaryUnassociated*: bool
      ## The claimed current primary does not correspond to an observed,
      ## owned instance (F04, C09).
    duplicateInstance*: bool
    bootstrapping*: bool
    bootstrapUnknown*: bool
      ## The bootstrap state could not be determined (F05).
    updating*: bool
    scaling*: bool
    topologyMismatch*: bool
      ## The observed instance count differs from the desired count. This is
      ## a fact, not an operation (R08).
    transitioning*: bool
    maintenance*: bool
    hibernated*: bool
    diverged*: bool
    terminating*: bool
      ## At least one instance is being deleted (F07, C18).
    fencingUnknown*: bool
      ## The fencing evidence could not be determined (F07, C16).
    leaseConflict*: bool
      ## The primary Lease evidence contradicts itself or the observed
      ## primary (R09).
    leaseHolderMismatch*: bool
      ## The Lease holder is not the observed primary (R09).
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

  # Bootstrap authority (F05). A traditional bootstrap Job is only active
  # while it is actually executing. A completed init container is never
  # evidence of an active bootstrap.
  for inst in cluster.instances:
    if inst.bootstrapJobActive.isKnown and inst.bootstrapJobActive.value:
      evidence.bootstrapping = true
    # CNPG 1.31+: the documented bootstrap init container.
    if inst.bootstrapContainerState.isKnown:
      let containerState = inst.bootstrapContainerState.value
      if containerState == "running" or containerState == "waiting":
        evidence.bootstrapping = true
      elif containerState == "terminated":
        # A completed init container stays in the Pod specification for the
        # whole lifetime of the Pod. It is not an active bootstrap (C14).
        discard
    elif inst.bootstrapEvidence.state == esUnknown or
         inst.bootstrapEvidence.state == esConflicting:
      evidence.bootstrapUnknown = true
    if inst.bootstrapPending.isKnown and inst.bootstrapPending.value:
      evidence.bootstrapping = true

  # Administrative fencing authority (F07). A malformed fencing annotation
  # is conflicting evidence, never an authoritative "unfenced" reading.
  if cluster.fencingEvidence.state == esConflicting or
     cluster.fencingEvidence.state == esUnavailable or
     cluster.fencingEvidence.state == esUnknown:
    evidence.fencingUnknown = true

  # Primary Lease authority (R09). The Lease is reconciled with the
  # observed primary. A conflicting holder, a duplicate candidate or a
  # holder that names another instance is contradictory evidence: it never
  # yields a healthy topology.
  if cluster.leaseEvidence.state == esConflicting:
    evidence.leaseConflict = true
  if cluster.lease.holderConflicts:
    evidence.leaseConflict = true
  if cluster.lease.duplicateCandidates > 1:
    evidence.leaseConflict = true
  if cluster.lease.holder.isKnown and evidence.currentPrimary.len > 0 and
     cluster.lease.holder.value != evidence.currentPrimary:
    evidence.leaseHolderMismatch = true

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
  #
  # A cardinality mismatch is a FACT, not an operation. The operator may be
  # scaling, or the topology may be degraded, or a foreign Pod may have
  # been removed. Only the operator's own phase establishes an active
  # scale operation (R08).
  if evidence.desiredInstances > 0 and
     evidence.observedInstances != evidence.desiredInstances:
    evidence.topologyMismatch = true
    # An active scale operation is only claimed when the operator itself
    # reports the creating-replica phase. A mismatch alone is never a
    # scale operation (R08).
    if phaseText == PhasesCreatingReplica:
      evidence.scaling = true

  # A missing or unavailable primary identity is never a healthy reading.
  if cluster.currentPrimary.state != esObserved:
    evidence.missingPrimary = true
  elif evidence.currentPrimary.len == 0:
    evidence.missingPrimary = true
  else:
    # Primary authority (F04). A claimed current primary must be reconciled
    # with an actual, owned, non-terminating instance before a stable healthy
    # lifecycle can be asserted. A nonempty string is not evidence.
    var associated = false
    for inst in cluster.instances:
      if inst.identity.instanceName != evidence.currentPrimary:
        continue
      if inst.ownedByCluster.state != esObserved:
        associated = false
        break
      associated = true
    if not associated:
      evidence.primaryUnassociated = true

  # A terminating instance is never a stable, healthy instance (C18).
  for inst in cluster.instances:
    if inst.deleting.isKnown and inst.deleting.value:
      evidence.terminating = true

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
  of PhasesFirstPrimary, PhasesWaitingForInstances:
    evidence.bootstrapping = true
  of PhasesCreatingReplica:
    # The operator is creating a replica. That is a scale operation when
    # the topology is short of the desired count, and a bootstrap when the
    # instance is being joined (R08).
    if evidence.bootstrapping:
      # An explicit bootstrap signal (an active init container, a pending
      # annotation) is stronger evidence than the phase alone.
      discard
    elif evidence.topologyMismatch:
      evidence.scaling = true
    else:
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
    elif evidence.primaryUnassociated:
      # The claimed current primary cannot be associated with an observed
      # instance (F04, C09).
      clUnknown
    elif evidence.missingPrimary or evidence.duplicateInstance:
      clUnknown
    elif evidence.fencingUnknown:
      # The fencing state could not be determined (F07, C16).
      clUnknown
    elif evidence.leaseConflict:
      # The primary Lease evidence contradicts itself (R09).
      clUnknown
    elif evidence.leaseHolderMismatch:
      # The Lease holder is not the observed primary (R09).
      clUnknown
    elif evidence.bootstrapUnknown:
      # The bootstrap state could not be determined (F05, R09).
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
    elif evidence.topologyMismatch:
      # The observed topology does not match the desired topology and the
      # operator reports no active operation. That is an incomplete
      # observation, never a healthy topology (R08).
      clUnknown
    elif evidence.maintenance:
      clMaintenance
    elif phaseText == PhasesHealthy and not evidence.anyNotReady and
         not evidence.diverged and not evidence.terminating:
      clHealthy
    elif phaseText == PhasesHealthy:
      clDegraded
    else:
      clUnknown

proc roleOf*(cluster: ClusterObservation, inst: InstanceObservation): InstanceRole =
  ## Derives the effective role of one instance.
  ##
  ## Current-primary and target-primary membership are independent facts
  ## (F04, C11). They are not competing classifications: an instance that is
  ## both the current and the target primary is the primary, and an instance
  ## that is only the target primary keeps the target-primary role while the
  ## primary membership of another instance is unaffected.
  if cluster.isDiverged(inst.identity.instanceName):
    return irDiverged
  let currentPrimary =
    if cluster.currentPrimary.isKnown: cluster.currentPrimary.value else: ""
  let targetPrimary =
    if cluster.targetPrimary.isKnown: cluster.targetPrimary.value else: ""
  let isCurrent = currentPrimary.len > 0 and
    inst.identity.instanceName == currentPrimary
  let isTarget = targetPrimary.len > 0 and
    inst.identity.instanceName == targetPrimary
  if isCurrent:
    return irPrimary
  if isTarget:
    return irTargetPrimary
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

proc isCurrentPrimary*(cluster: ClusterObservation,
                      inst: InstanceObservation): bool =
  ## True when the Cluster names this instance as the current primary.
  if not cluster.currentPrimary.isKnown:
    return false
  if cluster.currentPrimary.value.len == 0:
    return false
  cluster.currentPrimary.value == inst.identity.instanceName

proc isTargetPrimary*(cluster: ClusterObservation,
                     inst: InstanceObservation): bool =
  ## True when the Cluster names this instance as the target primary.
  if not cluster.targetPrimary.isKnown:
    return false
  if cluster.targetPrimary.value.len == 0:
    return false
  cluster.targetPrimary.value == inst.identity.instanceName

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
