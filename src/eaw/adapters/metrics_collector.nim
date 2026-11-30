## The collection of the PostgreSQL telemetry for Elephant Ass Wiper.
##
## This module maps a PARSED exposition onto the typed domain telemetry. It
## is the ONE implementation of that mapping: the offline fixture path and
## the HTTP path both call it, so both feed the identical assessment logic
## (W2, M119).
##
## The mapping is EXACT. A metric is matched by its exact metric identity
## and by the required label set. Two series that share a metric name but
## carry different label sets are never combined (W3).
##
## The metric identities themselves live in the contract module, so that
## the contract can be reviewed, and qualified, on its own (M1-F01).

import std/[tables, strutils, options]

import ./metrics_parser
import ./metrics_contract
import ./metrics_slots
import ../domain/observation
import ../domain/telemetry
import ../domain/slot_retention

proc senderFor*(samples: seq[MetricSample]; metric: string;
                applicationName: string): Option[MetricSample] =
  ## Finds the sender series that describes one named standby.
  ##
  ## The ``application_name`` label of a ``pg_stat_replication`` row names
  ## the STANDBY that the row describes. The sender dimensions therefore
  ## belong to that standby, and never to the primary that reported them
  ## (W4).
  for sample in samples:
    if sample.name != metric:
      continue
    if "application_name" notin sample.labels:
      continue
    if sample.labels["application_name"] != applicationName:
      continue
    return some(sample)
  none(MetricSample)

proc applySenderDimensions*(samples: seq[MetricSample]; standby: string;
                            inst: var InstanceTelemetry;
                            provenance: TelemetryProvenance): bool =
  ## Applies the sender dimensions to one standby.
  ##
  ## The result reports whether any sender dimension was found. A standby
  ## whose sender dimensions were not reported keeps its MISSING state: an
  ## absent sender series is not an observed zero (W3).
  var found = false
  let replayLag = senderFor(samples, MetricReplayLagSeconds, standby)
  if replayLag.isSome:
    let (ok, value) = finiteValue(replayLag)
    if ok:
      inst.replayLag = knownSeconds(value, provenance)
      found = true
    else:
      inst.replayLag = ObservedSeconds(state: esInvalid,
        detail: "the replay lag is not a finite number", provenance: provenance)
  let replayBytes = senderFor(samples, MetricReplayDiffBytes, standby)
  if replayBytes.isSome:
    let (ok, value) = finiteValue(replayBytes)
    if ok:
      if value < 0:
        inst.replayLagBytes = invalidBytes("the replay distance is negative",
          provenance)
      else:
        inst.replayLagBytes = knownBytes(uint64(value), provenance)
      found = true
    else:
      inst.replayLagBytes = invalidBytes(
        "the replay distance is not a finite number", provenance)
  let flushBytes = senderFor(samples, MetricFlushDiffBytes, standby)
  if flushBytes.isSome:
    let (ok, value) = finiteValue(flushBytes)
    if ok:
      if value < 0:
        inst.flushLagBytes = invalidBytes("the flush distance is negative",
          provenance)
      else:
        inst.flushLagBytes = knownBytes(uint64(value), provenance)
      found = true
    else:
      inst.flushLagBytes = invalidBytes(
        "the flush distance is not a finite number", provenance)
  found

proc collectInstance*(samples: seq[MetricSample]; instanceName: string;
                      podUid: string; clusterUid: string;
                      observedAt: string; collectionId: string;
                      source: string;
                      slotPrefix: string = ManagedSlotPrefix):
                      InstanceTelemetry =
  ## Maps one parsed exposition onto the typed telemetry of one instance.
  ##
  ## The provenance of every observation is the SAME: the instance that
  ## the exposition was collected from. An observation therefore always
  ## carries the identity that binds it to an instance (W4).
  ##
  ## The SENDER dimensions of ``pg_stat_replication`` are exposed by the
  ## PRIMARY only, and the ``application_name`` label of a row names the
  ## STANDBY that the row describes. EAW therefore attributes the sender
  ## dimensions to the named standby, never to the primary that reported
  ## them (W4).
  var provenance: TelemetryProvenance
  provenance.clusterUid = clusterUid
  provenance.podUid = podUid
  provenance.instanceName = instanceName
  provenance.source = source
  provenance.observedAt = observedAt
  provenance.collectionId = collectionId

  var inst: InstanceTelemetry
  inst.instanceName = instanceName
  inst.podUid = podUid
  inst.provenanceSource = source

  # The availability.
  let up = sampleValue(samples, MetricUp, @[])
  if conflictingSample(samples, MetricUp, @[]):
    # Two series disagree about the availability. The instance has NO
    # authoritative availability (M1-F09).
    inst.available = ObservedFlag(state: esConflicting,
      detail: "two series disagree about the exporter availability",
      provenance: provenance)
  elif up.isNone:
    inst.available = unavailableFlag(
      "the exporter did not report its availability", provenance)
  else:
    let found = up.get()
    if found.kind != mvFinite:
      inst.available = unavailableFlag(
        "the availability metric is not a finite number", provenance)
    else:
      inst.available = knownFlag(found.value != 0.0, provenance)

  # The version.
  let version = sampleValue(samples, MetricPostgresVersion, @[])
  if version.isNone:
    inst.postgresVersion = Observed(state: esMissing,
      detail: "the exporter did not report the PostgreSQL version")
  else:
    let found = version.get()
    let label = if "full" in found.labels: found.labels["full"] else: ""
    if label.len > 0:
      inst.postgresVersion = Observed(state: esObserved, value: label)
    else:
      inst.postgresVersion = Observed(state: esMissing,
        detail: "the version metric carries no version label")

  # The recovery role and the receiver state.
  let inRecovery = sampleValue(samples, MetricInRecovery, @[])
  if conflictingSample(samples, MetricInRecovery, @[]):
    # A conflicting recovery role is not authoritative: the instance
    # cannot be described as a primary or as a standby (M1-F09).
    inst.inRecovery = ObservedFlag(state: esConflicting,
      detail: "two series disagree about the recovery role",
      provenance: provenance)
  elif inRecovery.isNone:
    inst.inRecovery = unavailableFlag(
      "the exporter did not report the recovery role", provenance)
  else:
    let found = inRecovery.get()
    if found.kind != mvFinite:
      inst.inRecovery = unavailableFlag(
        "the recovery role metric is not a finite number", provenance)
    else:
      inst.inRecovery = knownFlag(found.value != 0.0, provenance)

  let receiver = sampleValue(samples, MetricWalReceiverUp, @[])
  if receiver.isNone:
    inst.walReceiverUp = unavailableFlag(
      "the exporter did not report the WAL receiver state", provenance)
  else:
    let found = receiver.get()
    if found.kind != mvFinite:
      inst.walReceiverUp = unavailableFlag(
        "the WAL receiver metric is not a finite number", provenance)
    else:
      inst.walReceiverUp = knownFlag(found.value != 0.0, provenance)

  # The LOCAL replication lag of the instance. The upstream ``pg_replication``
  # query publishes it as ``cnpg_pg_replication_lag``. It is an INDEPENDENT
  # observation from the per-connection sender dimensions, and the
  # predecessor had no representation of it at all, so the observed gauge
  # was silently absent from the assessment (W1).
  let localLag = sampleValue(samples, MetricLocalReplicationLag, @[])
  if localLag.isNone:
    inst.localReplicationLag = missingSeconds(
      "the exporter did not report the local replication lag", provenance)
  else:
    let (ok, value) = finiteValue(localLag)
    if ok and value >= 0:
      inst.localReplicationLag = knownSeconds(value, provenance)
    elif ok:
      inst.localReplicationLag = ObservedSeconds(state: esInvalid,
        detail: "the local replication lag is negative", provenance: provenance)
    else:
      inst.localReplicationLag = ObservedSeconds(state: esInvalid,
        detail: "the local replication lag is not a finite number",
        provenance: provenance)

  # The replication dimensions of the instance itself.
  inst.replayLag = ObservedSeconds(state: esMissing,
    detail: "the exporter did not report a replay lag")
  inst.flushLag = ObservedSeconds(state: esMissing,
    detail: "the exporter did not report a flush lag")
  inst.receiveLag = ObservedSeconds(state: esMissing,
    detail: "the exporter did not report a receive lag")
  inst.replayLagBytes = missingBytes(
    "the exporter did not report a replay distance", provenance)
  inst.flushLagBytes = missingBytes(
    "the exporter did not report a flush distance", provenance)

  # The WAL volume statistics.
  #
  # The dimensions are kept SEPARATE, because the upstream exporter
  # publishes them in DIFFERENT units (M1-F02):
  #
  #   size        the total size of the WAL segments, in BYTES
  #   count       the number of WAL segments
  #   volume_size the capacity of the WAL volume, in BYTES
  #   volume_max  the capacity of the WAL volume, in WAL SEGMENTS
  #
  # The upstream exporter derives ``volume_max`` from ``volume_size`` by
  # DIVIDING by the WAL segment size, so a byte quantity read from
  # ``volume_max`` yields an impossible ratio.
  let walSize = sampleValueByLabel(samples, MetricWal, "value", "size")
  if conflictingLabelValue(samples, MetricWal, "value", "size"):
    # Two readings of the same WAL dimension disagree. The dimension has
    # no authoritative value (M1-F09).
    inst.walStorage.segmentBytesTotal = ObservedBytes(state: esConflicting,
      detail: "two series disagree about the WAL size", provenance: provenance)
  else:
    inst.walStorage.segmentBytesTotal = bytesFrom(walSize, provenance,
      "the exporter did not report the WAL occupancy")
  let walCount = sampleValueByLabel(samples, MetricWal, "value", "count")
  if conflictingLabelValue(samples, MetricWal, "value", "count"):
    inst.walStorage.segmentCount = ObservedCount(state: esConflicting,
      detail: "two series disagree about the WAL segment count",
      provenance: provenance)
  else:
    inst.walStorage.segmentCount = countFrom(walCount, provenance,
      "the exporter did not report the WAL segment count")
  let walVolumeBytes = sampleValueByLabel(samples, MetricWal, "value",
    "volume_size")
  if conflictingLabelValue(samples, MetricWal, "value", "volume_size"):
    inst.walStorage.volumeCapacityBytes = ObservedBytes(state: esConflicting,
      detail: "two series disagree about the WAL volume capacity",
      provenance: provenance)
  else:
    inst.walStorage.volumeCapacityBytes = capacityBytes(walVolumeBytes,
      provenance, "the exporter did not report the WAL volume capacity")
  let walVolumeSegments = sampleValueByLabel(samples, MetricWal, "value",
    "volume_max")
  if conflictingLabelValue(samples, MetricWal, "value", "volume_max"):
    inst.walStorage.volumeSegmentCapacity = ObservedCount(state: esConflicting,
      detail: "two series disagree about the WAL volume capacity in segments",
      provenance: provenance)
  else:
    inst.walStorage.volumeSegmentCapacity = countFrom(walVolumeSegments,
      provenance,
      "the exporter did not report the WAL volume capacity in segments")
  # The size of ONE WAL segment is DERIVED from the two published
  # quantities: the total size of the segments divided by their count. It
  # is derived only when both operands were observed, and it is never
  # assumed (M1-F02).
  inst.walStorage.segmentBytes = deriveSegmentBytes(inst.walStorage, provenance)
  # The WAL share of the volume capacity. The ratio exists only when both
  # operands were observed and share the unit BYTES (M1-F02).
  inst.walStorage.share = deriveWalShare(inst.walStorage, provenance)
  # The filesystem utilisation is a DIFFERENT fact. The exporter does not
  # publish it, so it stays unavailable: the WAL share must never be
  # reported as a disk utilisation (M1-F02).
  inst.walStorage.filesystemUtilisation = unavailableFraction(
    "the exporter does not publish the filesystem utilisation", provenance)

  # The archive status.
  let ready = sampleValueByLabel(samples, MetricWalArchiveStatus, "value",
    "ready")
  if ready.isNone:
    inst.pendingArchiveCount = missingCount(
      "the exporter did not report the archive backlog", provenance)
  else:
    let (ok, value) = finiteValue(ready)
    if ok:
      inst.pendingArchiveCount = knownCount(int64(value), provenance)
    else:
      inst.pendingArchiveCount = ObservedCount(state: esInvalid,
        detail: "the archive backlog is not a finite number",
        provenance: provenance)

  let archived = sampleValue(samples, MetricArchivedCount, @[])
  if archived.isNone:
    inst.archivedCount = missingCount(
      "the exporter did not report the archive counter", provenance)
  else:
    let (ok, value) = finiteValue(archived)
    if ok:
      inst.archivedCount = knownCount(int64(value), provenance)
    else:
      inst.archivedCount = ObservedCount(state: esInvalid,
        detail: "the archive counter is not a finite number",
        provenance: provenance)

  let failed = sampleValue(samples, MetricFailedCount, @[])
  if failed.isNone:
    inst.failedArchiveCount = missingCount(
      "the exporter did not report the archive failure counter", provenance)
  else:
    let (ok, value) = finiteValue(failed)
    if ok:
      inst.failedArchiveCount = knownCount(int64(value), provenance)
    else:
      inst.failedArchiveCount = ObservedCount(state: esInvalid,
        detail: "the archive failure counter is not a finite number",
        provenance: provenance)

  let sinceArchive = sampleValue(samples, MetricSecondsSinceArchive, @[])
  if sinceArchive.isNone:
    inst.secondsSinceLastArchive = missingSeconds(
      "the exporter did not report the time since the last archival",
      provenance)
  else:
    let (ok, value) = finiteValue(sinceArchive)
    if ok and value >= 0:
      inst.secondsSinceLastArchive = knownSeconds(value, provenance)
    elif ok:
      inst.secondsSinceLastArchive = ObservedSeconds(state: esInvalid,
        detail: "the time since the last archival is negative",
        provenance: provenance)
    else:
      inst.secondsSinceLastArchive = ObservedSeconds(state: esInvalid,
        detail: "the time since the last archival is not a finite number",
        provenance: provenance)

  # The time since the last FAILED archival. It is the CURRENT evidence of
  # an archival failure, as opposed to the historical failure counter
  # (M1-F08).
  let sinceArchiveFailure = sampleValue(samples, MetricSecondsSinceArchiveFailure,
    @[])
  if sinceArchiveFailure.isNone:
    inst.secondsSinceLastArchiveFailure = missingSeconds(
      "the exporter did not report the time since the last failed archival",
      provenance)
  else:
    let (ok, value) = finiteValue(sinceArchiveFailure)
    if ok and value >= 0:
      inst.secondsSinceLastArchiveFailure = knownSeconds(value, provenance)
    elif ok:
      inst.secondsSinceLastArchiveFailure = ObservedSeconds(state: esInvalid,
        detail: "the time since the last failed archival is negative",
        provenance: provenance)
    else:
      inst.secondsSinceLastArchiveFailure = ObservedSeconds(state: esInvalid,
        detail: "the time since the last failed archival is not a finite number",
        provenance: provenance)

  # The recoverability.
  let recoverability = sampleValue(samples, MetricFirstRecoverability, @[])
  if recoverability.isNone:
    inst.firstRecoverabilityPoint = missingSeconds(
      "the exporter did not report the recoverability point", provenance)
  else:
    let (ok, value) = finiteValue(recoverability)
    if ok:
      inst.firstRecoverabilityPoint = knownSeconds(value, provenance)
    else:
      inst.firstRecoverabilityPoint = ObservedSeconds(state: esInvalid,
        detail: "the recoverability point is not a finite number",
        provenance: provenance)

  let lastBackup = sampleValue(samples, MetricLastAvailableBackup, @[])
  if lastBackup.isNone:
    inst.lastAvailableBackup = missingSeconds(
      "the exporter did not report the last available backup", provenance)
  else:
    let (ok, value) = finiteValue(lastBackup)
    if ok:
      inst.lastAvailableBackup = knownSeconds(value, provenance)
    else:
      inst.lastAvailableBackup = ObservedSeconds(state: esInvalid,
        detail: "the last available backup is not a finite number",
        provenance: provenance)

  # The recovery MODE is not exposed by the default exporter (W1).
  inst.recoveryMode = Observed(state: esUnsupported,
    detail: "the default exporter does not expose the recovery mode")

  # The replication slots. The slot name is the identity of the series.
  var slotNames: seq[string] = @[]
  for sample in samples:
    if sample.name != MetricSlotDistance:
      continue
    if "slot_name" notin sample.labels:
      continue
    let slotName = sample.labels["slot_name"]
    if slotName notin slotNames:
      slotNames.add slotName
  for slotName in slotNames:
    var slot: SlotTelemetry
    slot.name = slotName
    let distance = sampleForSlot(samples, MetricSlotDistance, slotName)
    # The SIGNED distance. The exporter publishes the result of
    # ``pg_wal_lsn_diff``, and it is SIGNED: a negative distance is a valid
    # observation that means the slot is ahead of the reported LSN. The
    # predecessor sent it through the GENERIC UNSIGNED BYTE PARSER, so the
    # original measurement was lost (W1).
    if distance.isNone:
      slot.retentionSigned = missingSignedBytes(
        "the slot retention distance was not reported")
    else:
      slot.retentionSigned = signedDistance(distance)
    # The nonnegative retention ESTIMATE is derived SEPARATELY from the
    # signed measurement (W1).
    slot.retentionDistance = retentionEstimate(slot.retentionSigned, provenance)
    if distance.isSome:
      let found = distance.get()
      slot.slotType = if "slot_type" in found.labels:
        found.labels["slot_type"] else: ""
      slot.database = if "database" in found.labels:
        found.labels["database"] else: ""
    let active = sampleForSlot(samples, MetricSlotActive, slotName)
    if active.isNone:
      slot.active = missingFlag(
        "the slot activity was not reported", provenance)
    else:
      let (ok, value) = finiteValue(active)
      if ok:
        slot.active = knownFlag(value != 0.0, provenance)
      else:
        slot.active = ObservedFlag(state: esInvalid,
          detail: "the slot activity is not a finite number",
          provenance: provenance)
    # The MANAGED status of the slot. The operator manages its HA slots
    # under a configurable prefix, ``_cnpg_`` by default. A physical slot
    # outside the OBSERVED prefix is NOT a managed HA slot, and the
    # management status is therefore a separate fact from the slot type
    # (M1-F06, B-R14).
    slot.managed = managedSlotFlag(slotName, slotPrefix, provenance)
    # The RELATIONSHIP of the slot with the instance that exposes it. The
    # role of the exposing instance is taken from the OBSERVED recovery
    # state: an instance that reports ``in_recovery=0`` is the primary,
    # and an instance whose recovery state was not established leaves the
    # relationship UNKNOWN (W2).
    #
    # The relationship is what makes the PRIMARY slot and the SYNCHRONIZED
    # STANDBY slot distinguishable. The predecessor reported both as an
    # inactive slot, and the assessment therefore could not tell a
    # potential consumer problem from a local retention condition.
    if inst.inRecovery.state != esObserved:
      slot.relationship = srUnknown
    else:
      slot.relationship = slotRelationship(slot.slotType,
        slot.managed.state == esObserved and slot.managed.value,
        not inst.inRecovery.value)
    # The CONSUMER of the slot. The consumer is NOT the instance that
    # exposes the slot: a slot that lives on a standby is not thereby
    # consumed by it. The consumer is established by the operator
    # convention, and it is left UNKNOWN when it cannot be established
    # (M1-F06, W3).
    slot.consumerPodUid = ObservedIdentity(state: esUnknown,
      detail: "the consumer of the slot was not established")
    inst.slots.add(slot)

  # The CONFIGURED retention limit and the EXPORTER DERIVED bound of the
  # slots. Both are collected by the shared slot module, so that the
  # offline fixture path and the operational HTTP path agree (W1).
  inst.slotRetentionLimit = retentionLimit(samples)
  inst.slotCapacityBytes = slotCapacity(samples, provenance)

  inst
