## Observation types for Elephant Ass Wiper.
##
## Pure domain module: no imports from adapters, no side effects.
##
## Every observable fact carries an explicit evidence state so that
## "missing", "unsupported", "unavailable" and "conflicting" can never be
## silently collapsed into a healthy reading.

import std/tables, std/options

import ./identity
import ./cluster_configuration

type
  EvidenceState* = enum
    ## The state of a single piece of evidence.
    ##
    ## ``esUnobserved`` is the first member on purpose: Nim zero-initialises
    ## object fields, so a value that was never constructed must never be
    ## mistaken for an observed reading (F01). Unknown is not healthy.
    esUnobserved
      ## The evidence was never collected. This is the safe default.
    esObserved
      ## The evidence was collected and understood.
    esMissing
      ## The evidence was authoritatively absent (e.g. no such resource).
    esUnsupported
      ## The evidence is not available in the deployed API/version contract.
    esUnavailable
      ## The evidence could not be collected (transport, permissions, timeout).
    esConflicting
      ## Two sources disagree about the same fact.
    esUnknown
      ## The evidence could not be determined. The capability or contract
      ## that would explain it is not known. This is distinct from
      ## ``esUnobserved``: the evidence was sought but not determinable.
    esInvalid
      ## The collected payload did not have the expected structure. A wrong
      ## type is never an observed zero, an empty string or false (C05).

  Evidence* = object
    ## A single observation together with the state of that observation.
    state*: EvidenceState
    detail*: string
      ## Short, sanitized explanation. Never contains credentials.

  Observed* = object
    ## Convenience wrapper: a value that may or may not have been observed.
    state*: EvidenceState
    value*: string
    detail*: string

  ObservedInt* = object
    state*: EvidenceState
    value*: int
    detail*: string

  ObservedBool* = object
    state*: EvidenceState
    value*: bool
    detail*: string

  PodCondition* = object
    conditionType*: string
    status*: string
      ## "True", "False" or "Unknown".

  PodPhase* = enum
    ppUnknown
    ppPending
    ppRunning
    ppSucceeded
    ppFailed

  InstanceObservation* = object
    ## Everything observed about a single CNPG instance.
    identity*: PodIdentity
    phase*: PodPhase
    ready*: ObservedBool
    conditions*: seq[PodCondition]
    instanceRoleLabel*: Observed
      ## ``cnpg.io/instanceRole`` label: primary / replica / unhealthy.
    legacyRoleLabel*: Observed
      ## Deprecated ``role`` label.
    nodeName*: Observed
    storage*: seq[StorageIdentity]
    ownedByCluster*: ObservedBool
      ## Whether the Pod's owner reference matches the observed Cluster UID.
      ##
      ## The ownership is a BOOLEAN observation, and the boolean VALUE
      ## carries the authority: an observed ownership of FALSE is an
      ## observed result, and it never establishes the ownership of the
      ## Pod (B-R07).
    fenced*: ObservedBool
    initContainers*: seq[string]
      ## Names of init containers, used for bootstrap detection on CNPG 1.31+.
    bootstrapJobActive*: ObservedBool
    isCurrentPrimary*: ObservedBool
      ## Whether the Cluster names this instance as the current primary.
      ## This is an independent fact, not a classification (F04).
    isTargetPrimary*: ObservedBool
      ## Whether the Cluster names this instance as the target primary.
      ## This is an independent fact, not a classification (F04).
    bootstrapPending*: ObservedBool
      ## The ``cnpg.io/bootstrapPending`` annotation (CNPG 1.31+).
    bootstrapContainerState*: Observed
      ## The execution state of the ``bootstrap-instance`` init container.
    bootstrapEvidence*: Evidence
      ## The overall bootstrap determination for this instance.
    deleting*: ObservedBool
      ## Whether the Pod carries a deletion timestamp.
    restartCount*: int
    deletionTimestampPresent*: bool

  ClusterObservation* = object
    ## Everything observed about a single CNPG Cluster.
    identity*: ClusterIdentity
    configuration*: ObservedClusterConfiguration
      ## The OBSERVED configuration of the Cluster.
      ##
      ## The archive backend and the managed slot prefix are CONFIGURATION,
      ## and they are derived from the observed specification. The
      ## predecessor read them from a synthetic fixture manifest, so the
      ## operational path never established the archive backend at all
      ## (B-R11, B-R14).
    desiredInstances*: ObservedInt
    statusInstances*: ObservedInt
    readyInstances*: ObservedInt
    phase*: Observed
      ## Raw CNPG ``status.phase`` string.
    phaseReason*: Observed
    currentPrimary*: Observed
    targetPrimary*: Observed
    instances*: seq[InstanceObservation]
    hibernated*: ObservedBool
    fencedInstances*: seq[string]
    foreignPods*: seq[string]
      ## The names of the Pods in the namespace that the Cluster does not
      ## own. They are contradictory candidates, not discarded resources
      ## (R08).
    foreignPodOwners*: seq[string]
      ## The owner UIDs of the foreign Pods.
    divergedInstances*: seq[string]
    reconciledGeneration*: int64
    leasePresent*: ObservedBool
    leaseHolder*: Observed
    lease*: LeaseObservation
      ## The reconciled primary Lease evidence (R09).
    instanceStatus*: Table[string, string]
    collectionErrors*: seq[string]
    collections*: seq[ResourceCollection]
      ## The typed outcome of every supporting collection performed for this
      ## cluster. A failed collection is never an empty collection (F02).
    fencingEvidence*: Evidence
      ## The authority of the administrative fencing information (F07).
    fencingWildcard*: ObservedBool
      ## Whether administrative fencing applies to every instance.
    divergenceEvidence*: Evidence
      ## The authority of the native divergence detection. The absence of
      ## diverged instances is not the absence of the capability (F07).
    leaseEvidence*: Evidence
      ## The authority of the primary Lease observation.
    reconciledGenerationEvidence*: Evidence
      ## The authority of the reconciliation generation observation.
    capabilities*: seq[CapabilitySupport]
      ## The support level of every optional CNPG capability (F07).

  LeaseObservation* = object
    ## Everything observed about the primary Lease of a Cluster.
    present*: ObservedBool
      ## Whether a Lease was observed at all.
    name*: string
      ## The observed Lease name.
    holder*: Observed
      ## The observed ``spec.holderIdentity``.
    holderConflicts*: bool
      ## Two candidate Leases disagree about the holder (R09).
    duplicateCandidates*: int
      ## The number of candidate Leases that were observed (R09).
    renewTime*: Observed
      ## The observed ``spec.renewTime``.
    leaseDurationSeconds*: ObservedInt
      ## The observed ``spec.leaseDurationSeconds``.
    expiresAt*: Observed
      ## The computed expiry, derived from the renew time and the duration.
    expired*: ObservedBool
      ## Whether the Lease was EXPIRED at the observation time (B05).
      ##
      ## The freshness is EVALUATED, not merely recorded. A Lease whose
      ## renew time plus its duration lies before the observation time had
      ## already expired, and an expired Lease does not establish a primary
      ## identity.
    nameMatchesCluster*: ObservedBool
      ## Whether the Lease carries the name of the Cluster (B05).
      ##
      ## Since CNPG 1.30 the primary election uses a Lease named after the
      ## Cluster. A Lease with another name is not the primary Lease of this
      ## Cluster, even when it is the only candidate.

  ClusterCollection* = object
    ## A set of clusters observed in a single collection round.
    clusters*: seq[ClusterObservation]
    source*: SourceKind
    contextName*: string
    observedAt*: string
    warnings*: seq[string]
    collections*: seq[ResourceCollection]
      ## The typed outcome of every resource collection performed.
      ## A collection that could not be performed is never an empty
      ## collection; the authority of the evidence is preserved here (F02).

  ResourceCollection* = object
    ## The typed outcome of a single resource collection.
    resource*: string
      ## The Kubernetes resource that was collected, e.g. ``pods``.
    state*: EvidenceState
      ## ``esObserved`` for a successful collection, including an empty one.
      ## Anything else means the evidence is not authoritative.
    items*: int
      ## The number of items returned by a successful collection.
    detail*: string
      ## A short, sanitized explanation of a non-observed outcome.

  CapabilityLevel* = enum
    ## The support level of an optional CNPG capability (F07).
    csSupported
      ## The capability is present in the deployed operator contract.
    csUnsupported
      ## The capability is documented as absent from the deployed contract.
    csUnknown
      ## The capability could not be determined. It is never reported as
      ## supported or unsupported.

  CapabilitySupport* = object
    ## The support level of one named capability.
    capability*: string
    support*: CapabilityLevel
    detail*: string
      ## A short, sanitized explanation.

proc collectionState*(collections: seq[ResourceCollection],
                      resource: string): EvidenceState =
  ## Returns the state of one named collection.
  ##
  ## An unknown collection is reported as ``esUnobserved``: the absence of a
  ## record is not evidence of an empty collection.
  for entry in collections:
    if entry.resource == resource:
      return entry.state
  esUnobserved

proc collectionComplete*(collections: seq[ResourceCollection]): bool =
  ## True only when every recorded collection succeeded.
  for entry in collections:
    if entry.state != esObserved:
      return false
  true

proc observed*(value: string): Observed =
  Observed(state: esObserved, value: value)

proc unobserved*(detail = "the evidence was never collected"): Observed =
  Observed(state: esUnobserved, detail: detail)

proc missing*(detail = "not reported"): Observed =
  Observed(state: esMissing, detail: detail)

proc unsupported*(detail = "not supported by the deployed contract"): Observed =
  Observed(state: esUnsupported, detail: detail)

proc unavailable*(detail = "evidence could not be collected"): Observed =
  Observed(state: esUnavailable, detail: detail)

proc conflicting*(detail = "conflicting evidence"): Observed =
  Observed(state: esConflicting, detail: detail)

proc observed*(value: bool): ObservedBool =
  ObservedBool(state: esObserved, value: value)

proc observed*(value: int): ObservedInt =
  ObservedInt(state: esObserved, value: value)

proc observed*(value: string, detail: string): Observed =
  Observed(state: esObserved, value: value, detail: detail)

proc `$`*(state: EvidenceState): string =
  case state
  of esUnobserved: "unobserved"
  of esObserved: "observed"
  of esMissing: "missing"
  of esUnsupported: "unsupported"
  of esUnavailable: "unavailable"
  of esConflicting: "conflicting"
  of esUnknown: "unknown"
  of esInvalid: "invalid"

proc `$`*(phase: PodPhase): string =
  case phase
  of ppUnknown: "Unknown"
  of ppPending: "Pending"
  of ppRunning: "Running"
  of ppSucceeded: "Succeeded"
  of ppFailed: "Failed"

proc isKnown*(state: EvidenceState): bool =
  ## True only when the evidence was actually observed.
  state == esObserved

proc isKnown*(value: Observed): bool =
  ## True only when the observation was actually collected.
  value.state == esObserved

proc isKnown*(value: ObservedInt): bool =
  ## True only when the observation was actually collected.
  value.state == esObserved

proc isKnown*(value: ObservedBool): bool =
  ## True only when the observation was actually collected.
  value.state == esObserved

proc findInstance*(cluster: ClusterObservation,
                   name: InstanceName): Option[InstanceObservation] =
  ## Locates an instance observation by CNPG instance name.
  for inst in cluster.instances:
    if inst.identity.instanceName == name:
      return some(inst)
  none(InstanceObservation)

proc instanceNames*(cluster: ClusterObservation): seq[InstanceName] =
  for inst in cluster.instances:
    result.add(inst.identity.instanceName)

proc hasFenced*(cluster: ClusterObservation, name: InstanceName): bool =
  ## True when the instance is covered by administrative fencing.
  ##
  ## A wildcard fencing annotation applies to every instance (C17).
  if cluster.fencingWildcard.isKnown and cluster.fencingWildcard.value:
    return true
  for fenced in cluster.fencedInstances:
    if fenced == name:
      return true
  false

proc capabilityLevel*(cluster: ClusterObservation,
                      capability: string): CapabilityLevel =
  ## Returns the support level of one capability.
  ##
  ## An unknown capability is ``csUnknown``: the absence of an entry is not
  ## evidence of an unsupported capability (F07, C20).
  for entry in cluster.capabilities:
    if entry.capability == capability:
      return entry.support
  csUnknown

proc isDiverged*(cluster: ClusterObservation, name: InstanceName): bool =
  for diverged in cluster.divergedInstances:
    if diverged == name:
      return true
  false

proc readyInstanceCount*(cluster: ClusterObservation): int =
  for inst in cluster.instances:
    if inst.ready.isKnown and inst.ready.value:
      inc result

proc podCondition*(inst: InstanceObservation, condType: string): Option[PodCondition] =
  for cond in inst.conditions:
    if cond.conditionType == condType:
      return some(cond)
  none(PodCondition)
