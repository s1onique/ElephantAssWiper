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

import std/[tables, strutils, options]

import ./metrics_parser
import ../domain/observation
import ../domain/telemetry

const
  MetricUp* = "cnpg_collector_up"
    ## The availability of the exporter.
  MetricPostgresVersion* = "cnpg_collector_postgres_version"
    ## The reported PostgreSQL version.
  MetricInRecovery* = "cnpg_collector_pg_replication_in_recovery"
    ## The recovery role of the instance.
  MetricWalReceiverUp* = "cnpg_collector_pg_replication_is_wal_receiver_up"
    ## The state of the WAL receiver.
  MetricSlotDistance* = "cnpg_collector_pg_replication_slots_pg_wal_lsn_diff"
    ## The retention distance of a replication slot.
  MetricSlotActive* = "cnpg_collector_pg_replication_slots_active"
    ## The activity flag of a replication slot.
  MetricReplayDiffBytes* = "cnpg_collector_pg_stat_replication_replay_diff_bytes"
    ## The WAL bytes that a replica has not replayed.
  MetricFlushDiffBytes* = "cnpg_collector_pg_stat_replication_flush_diff_bytes"
    ## The WAL bytes that a replica has not flushed.
  MetricReplayLagSeconds* = "cnpg_collector_pg_stat_replication_replay_lag_seconds"
    ## The replay lag of a replica, in seconds.
  MetricArchivedCount* = "cnpg_collector_pg_stat_archiver_archived_count"
    ## The number of successfully archived WAL segments.
  MetricFailedCount* = "cnpg_collector_pg_stat_archiver_failed_count"
    ## The number of failed archival attempts.
  MetricSecondsSinceArchive* = "cnpg_collector_pg_stat_archiver_seconds_since_last_archival"
    ## The time since the last successful archival.
  MetricWal* = "cnpg_collector_pg_wal"
    ## The WAL volume statistics, by the ``value`` label.
  MetricWalArchiveStatus* = "cnpg_collector_pg_wal_archive_status"
    ## The archive status counts, by the ``value`` label.
  MetricFirstRecoverability* = "cnpg_collector_first_recoverability_point"
    ## The earliest point to which the cluster can be recovered.
  MetricLastAvailableBackup* = "cnpg_collector_last_available_backup_timestamp"
    ## The time of the last available base backup.

proc sampleValue(samples: seq[MetricSample]; name: string;
                 required: seq[string]): Option[MetricSample] =
  ## Finds one series by its exact metric identity and label set.
  ##
  ## The series must carry EVERY required label. A series that carries
  ## additional labels is accepted, because the exporter adds labels of
  ## its own. A series that lacks a required label is NOT the series that
  ## was asked for (W3).
  for sample in samples:
    if sample.name != name:
      continue
    var matches = true
    for label in required:
      if label notin sample.labels:
        matches = false
        break
    if matches:
      return some(sample)
  none(MetricSample)

proc sampleForSlot(samples: seq[MetricSample]; name: string;
                   slotName: string): Option[MetricSample] =
  ## Finds the series of one named slot.
  ##
  ## The slot name is the identity of the series. A slot is never matched
  ## by its metric name alone: two slots of the same exporter are two
  ## different series (W3).
  for sample in samples:
    if sample.name != name:
      continue
    if "slot_name" notin sample.labels:
      continue
    if sample.labels["slot_name"] != slotName:
      continue
    return some(sample)
  none(MetricSample)

proc sampleValueByLabel(samples: seq[MetricSample]; name: string;
                        key: string; value: string): Option[MetricSample] =
  ## Finds one series by its exact metric identity and one label value.
  for sample in samples:
    if sample.name != name:
      continue
    if key notin sample.labels:
      continue
    if sample.labels[key] != value:
      continue
    return some(sample)
  none(MetricSample)

proc finiteValue(sample: Option[MetricSample]): (bool, float64) =
  ## The finite value of a sample, if it has one.
  ##
  ## A non-finite or invalid sample has NO authoritative numeric value
  ## (W3).
  if sample.isNone:
    return (false, 0.0)
  let found = sample.get()
  if found.kind != mvFinite:
    return (false, 0.0)
  (true, found.value)

proc bytesFrom(sample: Option[MetricSample]; provenance: TelemetryProvenance;
               missingDetail: string): ObservedBytes =
  ## Converts one sample into a byte quantity.
  ##
  ## A negative value is not a byte count, and it is INVALID rather than
  ## clamped: a clamped value would be a different fact (W4).
  if sample.isNone:
    return missingBytes(missingDetail, provenance)
  let found = sample.get()
  if found.kind == mvNonFinite:
    return invalidBytes("the metric value is not a finite number", provenance)
  if found.kind == mvInvalid:
    return invalidBytes("the metric value is not a number", provenance)
  if found.value < 0:
    return invalidBytes("the metric value is negative", provenance)
  knownBytes(uint64(found.value), provenance)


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
                      source: string): InstanceTelemetry =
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

  # The availability.
  let up = sampleValue(samples, MetricUp, @[])
  if up.isNone:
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
  if inRecovery.isNone:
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
  let walSize = sampleValueByLabel(samples, MetricWal, "value", "size")
  inst.walOccupancy = bytesFrom(walSize, provenance,
    "the exporter did not report the WAL occupancy")
  let walVolume = sampleValueByLabel(samples, MetricWal, "value", "volume_max")
  inst.walCapacity = bytesFrom(walVolume, provenance,
    "the exporter did not report the WAL capacity")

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
    slot.retentionDistance = bytesFrom(distance, provenance,
      "the slot retention distance was not reported")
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
    inst.slots.add(slot)

  inst
