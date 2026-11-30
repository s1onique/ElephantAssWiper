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

import std/options

import ./observation
import ./archive_backend
import ./acquisition_identity
import ./endpoint_authority
import ./slot_retention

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

  ObservedFraction* = object
    ## A ratio with its evidence state.
    ##
    ## A ratio is a DERIVED quantity: it exists only when BOTH of its
    ## operands were observed. A ratio without a complete operand set has
    ## no value, and a ratio whose operands do not share a unit has no
    ## MEANING (M1-F02).
    state*: EvidenceState
    value*: float64
      ## The observed ratio, between zero and one.
    provenance*: TelemetryProvenance
    detail*: string
      ## A short, sanitized explanation of a non-observed quantity.

  ObservedIdentity* = object
    ## An identity with its evidence state.
    ##
    ## An identity is either ESTABLISHED or it is not. An identity that
    ## could not be established carries NO name and NO UID: a name that
    ## was guessed is not an identity (M1-F05, M1-F06, W3).
    state*: EvidenceState
    podUid*: string
      ## The Pod UID of the identified instance.
    instanceName*: string
      ## The CNPG instance name of the identified instance.
    detail*: string
      ## A short, sanitized explanation of a non-established identity.


  SlotObservation* = object
    ## The observation of ONE replication slot.
    ##
    ## The slot OWNER and the slot CONSUMER are SEPARATE facts. The owner is
    ## the instance that exposes the slot; the consumer is the standby that
    ## uses it. A slot that lives on a standby is not thereby consumed by
    ## that standby, and an arbitrary physical slot name does not establish
    ## which standby consumes it (M1-F06, W3).
    ownerPodUid*: string
      ## The Pod UID of the instance that exposes the slot.
    slotName*: string
      ## The name of the slot.
    slotType*: string
      ## The type of the slot: ``physical`` or ``logical``.
    consumerPodUid*: ObservedIdentity
      ## The identity of the consumer of the slot, when it could be
      ## established. An unattributed slot carries NO consumer.
    retentionDistance*: ObservedBytes
      ## The WAL bytes retained by the slot position.
    active*: ObservedFlag
      ## Whether the slot is active.
    managed*: ObservedFlag
      ## Whether the slot is a MANAGED slot of the operator.
      ##
      ## A physical slot is not necessarily a CNPG managed HA slot: the
      ## managed slots carry the configurable ``_cnpg_`` prefix (M1-F06).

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
      ## The nonnegative retention ESTIMATE of the slot.
      ##
      ## The estimate is DERIVED from the SIGNED distance that the
      ## exporter published. The signed measurement itself is carried by
      ## ``retentionSigned``, and it is never replaced by the estimate
      ## (W1).
    retentionSigned*: ObservedSignedBytes
      ## The SIGNED slot distance that the exporter published.
      ##
      ## The distance is the result of ``pg_wal_lsn_diff`` and it is
      ## SIGNED. A negative distance is a valid observation: it means that
      ## the slot is ahead of the reported LSN (W1).
    consumerPodUid*: ObservedIdentity
      ## The identity of the consumer of the slot, when it could be
      ## established (M1-F06).
    managed*: ObservedFlag
      ## Whether the slot is a MANAGED slot of the operator (M1-F06).
    relationship*: SlotRelationship
      ## The RELATIONSHIP that the slot has with the instance that
      ## exposes it (W2).
      ##
      ## The relationship distinguishes the PRIMARY high availability slot
      ## from the SYNCHRONIZED standby copy. An inactive standby copy does
      ## NOT imply that the designated consumer is disconnected, and the
      ## relationship is what makes that distinction observable.
      ##
      ## The relationship is STRUCTURED evidence, and it is kept INDEPENDENT
      ## of the retention reporting: the local retention condition is
      ## reported on its own terms.

  WalStorage* = object
    ## The WAL storage facts of ONE observed instance.
    ##
    ## The dimensions are kept SEPARATE, because they are DIFFERENT facts
    ## with DIFFERENT units (M1-F02):
    ##
    ##  * ``walSegmentBytes`` is the size of ONE WAL segment, in bytes;
    ##  * ``walSegmentCount`` is the number of WAL segments on the volume;
    ##  * ``walSegmentBytesTotal`` is the total size of those segments;
    ##  * ``walVolumeCapacityBytes`` is the capacity of the volume that
    ##    holds the WAL, in bytes;
    ##  * ``walVolumeSegmentCapacity`` is that capacity expressed in WAL
    ##    SEGMENTS, which is what the upstream exporter publishes as
    ##    ``volume_max``;
    ##  * ``walVolumeShare`` is the WAL share of the volume capacity.
    ##
    ## The upstream exporter publishes ``volume_max`` as a SEGMENT COUNT and
    ## ``volume_size`` as a BYTE capacity. Reading ``volume_max`` as a byte
    ## quantity produces an impossible ratio (M1-F02).
    segmentBytes*: ObservedBytes
      ## The size of one WAL segment.
    segmentCount*: ObservedCount
      ## The number of WAL segments on the volume.
    segmentBytesTotal*: ObservedBytes
      ## The total size of the WAL segments on the volume.
    volumeCapacityBytes*: ObservedBytes
      ## The capacity of the volume that holds the WAL, in bytes.
    volumeSegmentCapacity*: ObservedCount
      ## The capacity of that volume, expressed in WAL segments.
    share*: ObservedFraction
      ## The WAL share of the volume capacity.
    filesystemUtilisation*: ObservedFraction
      ## The actual filesystem utilisation, when it is independently
      ## observable. A filesystem utilisation is NOT the WAL share: other
      ## PostgreSQL files consume the same volume (M1-F02).

  InstanceTelemetry* = object
    ## The telemetry of ONE observed CNPG instance.
    instanceName*: string
    podUid*: string
      ## The Pod UID at the time of the collection.
    provenanceSource*: string
      ## The sanitized description of the acquisition path that produced
      ## this instance, e.g. ``"fixture"`` or ``"http"``.
      ##
      ## The provenance of an observation names the instance that REPORTED
      ## it. The source is therefore preserved when the sender dimensions
      ## of a primary are attached to a standby (W4, B-R08).
    available*: ObservedFlag
      ## Whether the exporter answered.
    endpointAuthority*: EndpointAuthority
      ## The AUTHORITY of the endpoint that produced this exposition.
      ##
      ## The authority is PROVISIONAL unless the HTTP peer was established
      ## to be the observed Pod. A provisional exposition never establishes
      ## an authoritative instance identity (B-R04).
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
    localReplicationLag*: ObservedSeconds
      ## The LOCAL replication lag of the instance, in seconds.
      ##
      ## The local lag is published by the upstream ``pg_replication``
      ## query as ``cnpg_pg_replication_lag``. It is an INDEPENDENT
      ## observation from the per-connection sender dimensions of the
      ## primary, and it is never derived from them (W1).
      ##
      ## A local lag of zero is a REPORTED GAUGE. It is not proof of
      ## freshness, and in the presence of a receiver that is down it
      ## establishes nothing at all.
    replayLagBytes*: ObservedBytes
      ## The WAL bytes that the instance has not yet replayed.
    flushLagBytes*: ObservedBytes
      ## The WAL bytes that the instance has not yet flushed.
    writeLagBytes*: ObservedBytes
      ## The WAL bytes that the instance has not yet written.
    sentLagBytes*: ObservedBytes
      ## The WAL bytes that the primary has not yet sent.
    slots*: seq[SlotTelemetry]
      ## The replication slots observed on the instance.
    slotRetentionLimit*: SlotRetentionLimit
      ## The CONFIGURED retention limit of the replication slots.
      ##
      ## The limit is a CONFIGURATION fact. An unlimited limit establishes
      ## no retention and no pressure, and it is never reported as one
      ## (W1).
    slotCapacityBytes*: ObservedBytes
      ## The EXPORTER DERIVED bound of the number of slots.
      ##
      ## The bound is unavailable when the exporter publishes it as a
      ## non-finite value. An unavailable bound is not a bound of zero
      ## (W1).
    walStorage*: WalStorage
      ## The WAL storage facts of the instance.
    pendingArchiveCount*: ObservedCount
      ## The number of ``.ready`` files awaiting archival.
    archivedCount*: ObservedCount
      ## The number of successfully archived WAL segments.
    failedArchiveCount*: ObservedCount
      ## The number of failed archival attempts.
    secondsSinceLastArchive*: ObservedSeconds
      ## The time since the last successful archival.
    secondsSinceLastArchiveFailure*: ObservedSeconds
      ## The time since the last FAILED archival.
    lastAvailableBackup*: ObservedSeconds
      ## The time of the last available base backup.
    firstRecoverabilityPoint*: ObservedSeconds
      ## The earliest point to which the cluster can be recovered.
    recoveryMode*: Observed
      ## The recovery MODE: streaming or archive-based. The default
      ## exporter does not expose it, so it stays unsupported (W1).
    exporterCacheAge*: ObservedSeconds
      ## The age of the cached exposition that produced these observations.
      ## The exporter caches its output, so an exposition can be OLDER than
      ## the scrape that retrieved it (M1-F07).
    collectionError*: ObservedFlag
      ## Whether the last collection of the exporter ended with an error.

  TelemetryCollection* = object
    ## The telemetry of ONE collection round.
    clusterUid*: string
    collectionId*: string
    observedAt*: string
    acquisitionIdentity*: AcquisitionIdentity
      ## The identity of the acquisition round.
      ##
      ## The identity bounds the acquisition with a BEFORE and an AFTER
      ## observation of the topology. A collection without it carries no
      ## evidence about the topology that held WHILE the exposition was
      ## collected, and a Pod that was replaced during the acquisition is
      ## therefore undetectable (B-R06, W2).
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

proc knownFraction*(value: float64; provenance: TelemetryProvenance): ObservedFraction =
  ## An observed ratio.
  ObservedFraction(state: esObserved, value: value, provenance: provenance)

proc missingFraction*(detail: string; provenance: TelemetryProvenance): ObservedFraction =
  ## An authoritatively absent ratio.
  ObservedFraction(state: esMissing, detail: detail, provenance: provenance)

proc unavailableFraction*(detail: string; provenance: TelemetryProvenance): ObservedFraction =
  ## A ratio that could not be collected.
  ObservedFraction(state: esUnavailable, detail: detail, provenance: provenance)

proc invalidFraction*(detail: string; provenance: TelemetryProvenance): ObservedFraction =
  ## A ratio whose operands do not share a unit.
  ObservedFraction(state: esInvalid, detail: detail, provenance: provenance)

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

proc parseArchiveBackendName*(name: string): (ArchiveBackend, string) =
  ## Maps the name of an archive backend onto the typed backend.
  ##
  ## The mapping is EXPLICIT: an unrecognised name is UNKNOWN, never a
  ## default, because an unknown backend carries no authority (M1-F08).
  ##
  ## The function lives in the DOMAIN, so that the fixture path and the
  ## operational path derive the backend from the OBSERVED configuration
  ## through ONE rule, and never through two divergent implementations
  ## (B-R11).
  case name
  of "ARCHIVE_DISABLED":
    (abDisabled, "the cluster configures no archive backend")
  of "NATIVE_BARMAN":
    (abNativeBarman, "the in-core Barman Cloud backend is configured")
  of "BARMAN_CLOUD_PLUGIN":
    (abBarmanCloudPlugin, "the Barman Cloud CNPG-I plugin is configured")
  of "OTHER_PLUGIN":
    (abOtherPlugin, "another archive plugin is configured")
  of "CONFLICTING_CONFIGURATION":
    (abConflicting, "more than one archive backend is configured")
  of "":
    (abUnknown, "the cluster configuration does not declare an archive backend")
  else:
    (abUnknown, "the archive backend '" & name & "' is not recognised")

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
