## The typed telemetry evidence for Elephant Ass Wiper.
##
## Pure domain module: no adapter, no file, no clock and no network. Every
## timestamp and every observation is an INPUT.
##
## The telemetry model keeps the required dimensions SEPARATE. A receive
## lag, a flush lag, a replay lag, a slot retention distance, a WAL
## occupancy, an archive backlog, an archive progress and a recoverability
## reading are eight independent facts. They are never collapsed into one
## generic ``lag`` field (W4).
##
## Byte quantities are carried in a 64-bit unsigned integer. A byte count
## never fits into a 32-bit integer, and a truncated byte count is a
## different fact (W4).

import std/[tables, options]

import ./observation

type
  TelemetryProvenance* = object
    ## The identity of the source of one telemetry observation.
    clusterUid*: string
      ## The UID of the observed CNPG Cluster.
    podUid*: string
      ## The UID of the observed Pod. An observation without a Pod UID
      ## cannot be bound to an instance (W4).
    instanceName*: string
      ## The CNPG instance name of the observed Pod.
    source*: string
      ## A sanitized description of the acquisition path, e.g.
      ## ``"fixture"`` or ``"http"``.
    observedAt*: string
      ## The acquisition time of the observation, as recorded by the
      ## collector. The domain never reads a clock.
    collectionId*: string
      ## The identity of the collection round.

  ObservedBytes* = object
    ## A byte quantity with its evidence state.
    state*: EvidenceState
    value*: uint64
      ## The observed quantity. Meaningful only when the state is
      ## ``esObserved``.
    provenance*: TelemetryProvenance
    detail*: string
      ## A short, sanitized explanation of a non-observed quantity.

  ObservedSeconds* = object
    ## A duration with its evidence state.
    state*: EvidenceState
    value*: float64
      ## The observed duration in seconds.
    provenance*: TelemetryProvenance
    detail*: string

  ObservedCount* = object
    ## A count with its evidence state.
    state*: EvidenceState
    value*: int64
      ## The observed count.
    provenance*: TelemetryProvenance
    detail*: string

  ObservedFlag* = object
    ## A boolean observation with its evidence state.
    state*: EvidenceState
    value*: bool
      ## The observed value.
    provenance*: TelemetryProvenance
    detail*: string


  SlotTelemetry* = object
    ## The telemetry of ONE replication slot.
    name*: string
      ## The slot name.
    slotType*: string
      ## The slot type: ``physical`` or ``logical``.
    database*: string
      ## The database the slot belongs to.
    active*: ObservedFlag
      ## Whether the slot is active.
    retentionDistance*: ObservedBytes
      ## The logical WAL bytes retained by the slot position.
      ##
      ## This is a DISTINCT fact from the physical WAL occupancy of the
      ## volume. A slot can retain WAL that the volume does not hold, and
      ## the volume can hold WAL that no slot retains (W4, M117).

  InstanceTelemetry* = object
    ## The telemetry of ONE observed CNPG instance.
    instanceName*: string
    podUid*: string
      ## The Pod UID at the time of the collection.
    available*: ObservedFlag
      ## Whether the exporter answered.
    inRecovery*: ObservedFlag
      ## Whether the instance is in recovery.
    walReceiverUp*: ObservedFlag
      ## Whether the WAL receiver is up.
    postgresVersion*: Observed
      ## The reported PostgreSQL version.
    receiveLag*: ObservedSeconds
      ## The WAL reception progress of the instance.
    flushLag*: ObservedSeconds
      ## The WAL durability progress of the instance.
    replayLag*: ObservedSeconds
      ## The WAL application progress of the instance.
    replayLagBytes*: ObservedBytes
      ## The WAL bytes that the instance has not yet replayed.
    flushLagBytes*: ObservedBytes
      ## The WAL bytes that the instance has not yet flushed.
    slots*: seq[SlotTelemetry]
      ## The replication slots observed on the instance.
    walOccupancy*: ObservedBytes
      ## The observed physical WAL occupancy of the volume.
    walCapacity*: ObservedBytes
      ## The observed capacity of the volume that holds the WAL.
    pendingArchiveCount*: ObservedCount
      ## The number of ``.ready`` files awaiting archival.
    archivedCount*: ObservedCount
      ## The number of successfully archived WAL segments.
    failedArchiveCount*: ObservedCount
      ## The number of failed archival attempts.
    secondsSinceLastArchive*: ObservedSeconds
      ## The time since the last successful archival.
    lastAvailableBackup*: ObservedSeconds
      ## The time of the last available base backup.
    firstRecoverabilityPoint*: ObservedSeconds
      ## The earliest point to which the cluster can be recovered.
    recoveryMode*: Observed
      ## The recovery MODE: streaming or archive-based. The default
      ## exporter does not expose it, so it stays unsupported (W1).

  ArchiveBackend* = enum
    ## The archive backend of a Cluster, as observed in its configuration.
    abDisabled
      ## No archive configuration at all.
    abNativeBarman
      ## The in-core Barman Cloud backend.
    abBarmanCloudPlugin
      ## The Barman Cloud CNPG-I plugin.
    abOtherPlugin
      ## Another archive plugin.
    abConflicting
      ## More than one archive backend is configured.
    abUnknown
      ## The configuration could not be read.

  TelemetryCollection* = object
    ## The telemetry of ONE collection round.
    clusterUid*: string
    collectionId*: string
    observedAt*: string
    instances*: seq[InstanceTelemetry]
    archiveBackend*: ArchiveBackend
    archiveBackendDetail*: string
      ## A short, sanitized explanation of the archive backend.
    collectionErrors*: seq[string]
      ## The collections that could not be performed.


proc isKnown*(value: ObservedFlag): bool =
  ## True only when the flag was actually observed.
  value.state == esObserved

proc isKnown*(value: ObservedBytes): bool =
  ## True only when the quantity was actually observed.
  value.state == esObserved

proc isKnown*(value: ObservedSeconds): bool =
  ## True only when the duration was actually observed.
  value.state == esObserved

proc isKnown*(value: ObservedCount): bool =
  ## True only when the count was actually observed.
  value.state == esObserved

proc knownBytes*(value: uint64; provenance: TelemetryProvenance): ObservedBytes =
  ## An observed byte quantity.
  ObservedBytes(state: esObserved, value: value, provenance: provenance)

proc knownSeconds*(value: float64; provenance: TelemetryProvenance): ObservedSeconds =
  ## An observed duration.
  ObservedSeconds(state: esObserved, value: value, provenance: provenance)

proc knownCount*(value: int64; provenance: TelemetryProvenance): ObservedCount =
  ## An observed count.
  ObservedCount(state: esObserved, value: value, provenance: provenance)

proc knownFlag*(value: bool; provenance: TelemetryProvenance): ObservedFlag =
  ## An observed boolean.
  ObservedFlag(state: esObserved, value: value, provenance: provenance)

proc missingBytes*(detail: string; provenance: TelemetryProvenance): ObservedBytes =
  ## An authoritatively absent byte quantity.
  ObservedBytes(state: esMissing, detail: detail, provenance: provenance)

proc unavailableBytes*(detail: string; provenance: TelemetryProvenance): ObservedBytes =
  ## A byte quantity that could not be collected.
  ObservedBytes(state: esUnavailable, detail: detail, provenance: provenance)

proc invalidBytes*(detail: string; provenance: TelemetryProvenance): ObservedBytes =
  ## A byte quantity whose payload was not a number.
  ObservedBytes(state: esInvalid, detail: detail, provenance: provenance)

proc missingSeconds*(detail: string; provenance: TelemetryProvenance): ObservedSeconds =
  ## An authoritatively absent duration.
  ObservedSeconds(state: esMissing, detail: detail, provenance: provenance)

proc unavailableSeconds*(detail: string; provenance: TelemetryProvenance): ObservedSeconds =
  ## A duration that could not be collected.
  ObservedSeconds(state: esUnavailable, detail: detail, provenance: provenance)

proc missingCount*(detail: string; provenance: TelemetryProvenance): ObservedCount =
  ## An authoritatively absent count.
  ObservedCount(state: esMissing, detail: detail, provenance: provenance)

proc missingFlag*(detail: string; provenance: TelemetryProvenance): ObservedFlag =
  ## An authoritatively absent boolean.
  ObservedFlag(state: esMissing, detail: detail, provenance: provenance)

proc unavailableFlag*(detail: string; provenance: TelemetryProvenance): ObservedFlag =
  ## A boolean that could not be collected.
  ObservedFlag(state: esUnavailable, detail: detail, provenance: provenance)

proc findInstanceTelemetry*(collection: TelemetryCollection;
                            name: string): Option[InstanceTelemetry] =
  ## Locates the telemetry of one instance by its CNPG instance name.
  for inst in collection.instances:
    if inst.instanceName == name:
      return some(inst)
  none(InstanceTelemetry)

proc physicalSlots*(collection: TelemetryCollection): seq[SlotTelemetry] =
  ## The physical slots of a collection.
  ##
  ## A LOGICAL slot is not attributed to a CNPG replica: a logical slot
  ## belongs to a subscriber, not to a standby. EAW therefore never claims
  ## that a logical slot retains WAL on behalf of a replica (M104).
  for inst in collection.instances:
    for slot in inst.slots:
      if slot.slotType == "physical":
        result.add slot
