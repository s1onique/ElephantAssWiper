## Observation types for Elephant Ass Wiper.
##
## Pure domain module: no imports from adapters, no side effects.
##
## Every observable fact carries an explicit evidence state so that
## "missing", "unsupported", "unavailable" and "conflicting" can never be
## silently collapsed into a healthy reading.

import std/tables, std/options

import ./identity

type
  EvidenceState* = enum
    ## The state of a single piece of evidence.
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
    ownedByCluster*: Evidence
      ## Whether the Pod's owner reference matches the observed Cluster UID.
    fenced*: ObservedBool
    initContainers*: seq[string]
      ## Names of init containers, used for bootstrap detection on CNPG 1.31+.
    bootstrapJobActive*: ObservedBool
    restartCount*: int
    deletionTimestampPresent*: bool

  ClusterObservation* = object
    ## Everything observed about a single CNPG Cluster.
    identity*: ClusterIdentity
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
    divergedInstances*: seq[string]
    reconciledGeneration*: int64
    leasePresent*: ObservedBool
    leaseHolder*: Observed
    instanceStatus*: Table[string, string]
    collectionErrors*: seq[string]

  ClusterCollection* = object
    ## A set of clusters observed in a single collection round.
    clusters*: seq[ClusterObservation]
    source*: SourceKind
    contextName*: string
    observedAt*: string
    warnings*: seq[string]

proc observed*(value: string): Observed =
  Observed(state: esObserved, value: value)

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
  of esObserved: "observed"
  of esMissing: "missing"
  of esUnsupported: "unsupported"
  of esUnavailable: "unavailable"
  of esConflicting: "conflicting"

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
  for fenced in cluster.fencedInstances:
    if fenced == name:
      return true
  false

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
