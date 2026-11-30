## The upstream metric contract of Elephant Ass Wiper.
##
## The module holds the EXACT metric identities of the CloudNativePG
## instance manager, together with the lookups that resolve a series.
##
## The names are the upstream ones, at the pinned release v1.30.2 (commit
## 30cca36d32328a78dc96c51db966ce629d5b72db). The upstream project
## publishes a user defined metric as ``cnpg_<query>_<column>``, and it
## publishes its OWN metrics with the ``cnpg_collector_`` prefix. The
## distinction is a FACT about the exporter, and a fixture that qualifies
## an external protocol must be derived from that protocol (M1-F01, W1).
##
## The lookups never resolve a conflict. Two series that share a metric
## identity and a label set but disagree are a CONFLICT, and the caller
## must report the conflict instead of taking the first match (M1-F09).

import std/[tables, options, math]

import ./metrics_parser
import ../domain/observation
import ../domain/telemetry

const
  ManagedSlotPrefix* = "_cnpg_"
    ## The prefix of the operator MANAGED replication slots.
    ##
    ## The operator manages its HA replication slots under a configurable
    ## prefix, ``_cnpg_`` by default. A physical slot outside that prefix
    ## belongs to another mechanism (M1-F06).

  MetricUp* = "cnpg_collector_up"
    ## The availability of the exporter.
    ##
    ## COLLECTOR derived. The exporter computes it, so it carries the
    ## ``cnpg_collector_`` prefix (M1-F01).
  MetricPostgresVersion* = "cnpg_collector_postgres_version"
    ## The reported PostgreSQL version.
    ##
    ## COLLECTOR derived.
  MetricInRecovery* = "cnpg_pg_replication_in_recovery"
    ## The recovery role of the instance.
    ##
    ## SQL derived. The upstream ``pg_replication`` query exposes the
    ## ``in_recovery`` column, and a user defined metric is published as
    ## ``cnpg_<query>_<column>``. The collector prefix would be WRONG
    ## (M1-F01).
  MetricWalReceiverUp* = "cnpg_pg_replication_is_wal_receiver_up"
    ## The state of the WAL receiver.
    ##
    ## SQL derived, from the ``is_wal_receiver_up`` column of the upstream
    ## ``pg_replication`` query (M1-F01).
  MetricSlotDistance* = "cnpg_pg_replication_slots_pg_wal_lsn_diff"
    ## The retention distance of a replication slot.
    ##
    ## SQL derived, from the ``pg_wal_lsn_diff`` column of the upstream
    ## ``pg_replication_slots`` query (M1-F01).
  MetricSlotActive* = "cnpg_pg_replication_slots_active"
    ## The activity flag of a replication slot.
    ##
    ## SQL derived, from the ``active`` column of the upstream
    ## ``pg_replication_slots`` query (M1-F01).
  MetricSlotMaxWalKeepSize* = "cnpg_pg_settings_setting"
    ## The CONFIGURED retention limit of the replication slots.
    ##
    ## SQL derived, from the upstream ``pg_settings`` query. The query
    ## publishes the setting NAME as a LABEL and the setting VALUE as the
    ## measurement, so the metric is ``cnpg_pg_settings_setting`` and the
    ## series carries the label ``name="max_slot_wal_keep_size"`` (W1).
    ##
    ## The predecessor published ``cnpg_pg_settings_max_slot_wal_keep_size``,
    ## a name that the DEPLOYED exporter never publishes. The upstream
    ## exposition of CNPG 1.28.1 derives the metric name from the QUERY and
    ## the COLUMN, and the column of the setting value is ``setting``.
    ##
    ## The setting is expressed in MEGABYTES, and the value ``-1`` means
    ## that the retention is UNLIMITED.
  MetricSlotCountMax* = "cnpg_collector_pg_wal"
    ## The EXPORTER DERIVED bound of the retention of the replication slots.
    ##
    ## COLLECTOR derived. The exporter computes it, so the metric carries
    ## the ``cnpg_collector_`` prefix, and the bound is published through
    ## the ``value`` label as ``value="slots_max"`` (W1).
    ##
    ## The predecessor published ``cnpg_pg_replication_slots_max_count``, a
    ## name that the DEPLOYED exporter never publishes.
    ##
    ## The bound is expressed in WAL SEGMENTS, not in bytes, and the
    ## exporter publishes it as a NON-FINITE value when the setting
    ## ``max_slot_wal_keep_size`` is ``-1``. An unavailable bound is never
    ## a bound of zero (W1).
  MetricReplayDiffBytes* = "cnpg_pg_stat_replication_replay_diff_bytes"
    ## The WAL bytes that a replica has not replayed.
    ##
    ## SQL derived, from the ``replay_diff_bytes`` column of the upstream
    ## ``pg_stat_replication`` query (M1-F01).
  MetricFlushDiffBytes* = "cnpg_pg_stat_replication_flush_diff_bytes"
    ## The WAL bytes that a replica has not flushed.
    ##
    ## SQL derived, from the ``flush_diff_bytes`` column of the upstream
    ## ``pg_stat_replication`` query (M1-F01).
  MetricReplayLagSeconds* = "cnpg_pg_stat_replication_replay_lag_seconds"
    ## The replay lag of a replica, in seconds.
    ##
    ## SQL derived, from the ``replay_lag_seconds`` column of the upstream
    ## ``pg_stat_replication`` query (M1-F01).
    ##
    ## This is the PER-CONNECTION dimension of the primary, and it is NOT
    ## the LOCAL lag of the instance. The upstream ``pg_replication`` query
    ## publishes the LOCAL lag separately, as ``cnpg_pg_replication_lag``
    ## (W1).
  MetricLocalReplicationLag* = "cnpg_pg_replication_lag"
    ## The LOCAL replication lag of the instance, in seconds.
    ##
    ## SQL derived, from the ``lag`` column of the upstream
    ## ``pg_replication`` query (W1).
    ##
    ## The predecessor had no representation of the local lag at all, so
    ## the observed gauge was silently absent from the assessment. The
    ## local lag is an INDEPENDENT observation from the per-connection
    ## sender dimensions, and it is not derived from them.
  MetricArchivedCount* = "cnpg_pg_stat_archiver_archived_count"
    ## The number of successfully archived WAL segments.
    ##
    ## SQL derived, from the ``archived_count`` column of the upstream
    ## ``pg_stat_archiver`` query (M1-F01).
  MetricFailedCount* = "cnpg_pg_stat_archiver_failed_count"
    ## The number of failed archival attempts.
    ##
    ## SQL derived, from the ``failed_count`` column of the upstream
    ## ``pg_stat_archiver`` query (M1-F01).
  MetricSecondsSinceArchive* = "cnpg_pg_stat_archiver_seconds_since_last_archival"
    ## The time since the last successful archival.
    ##
    ## SQL derived, from the ``seconds_since_last_archival`` column of the
    ## upstream ``pg_stat_archiver`` query (M1-F01).
  MetricSecondsSinceArchiveFailure* = "cnpg_pg_stat_archiver_seconds_since_last_failure"
    ## The time since the last FAILED archival.
    ##
    ## SQL derived, from the ``seconds_since_last_failure`` column of the
    ## upstream ``pg_stat_archiver`` query.
  MetricWal* = "cnpg_collector_pg_wal"
    ## The WAL volume statistics, by the ``value`` label.
    ##
    ## COLLECTOR derived. The exporter computes the WAL statistics itself,
    ## so the metric carries the ``cnpg_collector_`` prefix (M1-F01).
  MetricWalArchiveStatus* = "cnpg_collector_pg_wal_archive_status"
    ## The archive status counts, by the ``value`` label.
    ##
    ## COLLECTOR derived.
  MetricFirstRecoverability* = "cnpg_collector_first_recoverability_point"
    ## The earliest point to which the cluster can be recovered.
    ##
    ## COLLECTOR derived, and DEPRECATED since the operator release 1.26:
    ## the metric remains zero until the first backup completed, and it does
    ## not apply to a plugin based backup architecture (M1-F08).
  MetricLastAvailableBackup* = "cnpg_collector_last_available_backup_timestamp"
    ## The time of the last available base backup.
    ##
    ## COLLECTOR derived, and DEPRECATED since the operator release 1.26
    ## (M1-F08).
  MetricLastFailedBackup* = "cnpg_collector_last_failed_backup_timestamp"
    ## The time of the last FAILED base backup.
    ##
    ## COLLECTOR derived, and DEPRECATED since the operator release 1.26
    ## (M1-F08).
  MetricCollectionsTotal* = "cnpg_collector_collections_total"
    ## The number of times PostgreSQL was accessed for metrics.
    ##
    ## COLLECTOR derived. The counter is part of the statistics epoch of
    ## the exporter, so it establishes the EPOCH and not a rate.
  MetricLastCollectionError* = "cnpg_collector_last_collection_error"
    ## Whether the last collection of the exporter ended with an error.
    ##
    ## COLLECTOR derived.
  MetricCacheHits* = "cnpg_collector_cache_hits"
    ## The number of times the exporter answered from its cache.
    ##
    ## COLLECTOR derived. The exporter caches its output for thirty seconds
    ## by default, so an exposition can be OLDER than the scrape.
  MetricCacheMisses* = "cnpg_collector_cache_misses"
    ## The number of times the exporter had to run its queries.
    ##
    ## COLLECTOR derived.
  MetricLastUpdateTimestamp* = "cnpg_collector_last_update_timestamp"
    ## The moment of the last update of the cached exposition.
    ##
    ## COLLECTOR derived. The timestamp bounds the AGE of every observation
    ## in the exposition (M1-F07).

proc sampleValue*(samples: seq[MetricSample]; name: string;
                 required: seq[string]): Option[MetricSample] =
  ## Finds one series by its exact metric identity and label set.
  ##
  ## The series must carry EVERY required label. A series that carries
  ## additional labels is accepted, because the exporter adds labels of
  ## its own. A series that lacks a required label is NOT the series that
  ## was asked for (W3).
  ##
  ## The lookup does NOT resolve a conflict. A conflict is reported by
  ## ``conflictingSample``, and the caller must treat the quantity as
  ## CONFLICTING rather than as the first match (M1-F09).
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

proc conflictingSample*(samples: seq[MetricSample]; name: string;
                        required: seq[string]): bool =
  ## True when two series share a metric identity and a label set but
  ## DISAGREE on their value.
  ##
  ## The predecessor lookup returned the FIRST match, so a conflicting
  ## duplicate was silently discarded and the instance was described by
  ## whichever series happened to come first. A conflict is not
  ## authoritative evidence (M1-F09).
  var seen: Table[string, string] = initTable[string, string]()
  for sample in samples:
    if sample.name != name:
      continue
    var matches = true
    for label in required:
      if label notin sample.labels:
        matches = false
        break
    if not matches:
      continue
    let key = labelKey(sample.labels)
    if key in seen:
      if seen[key] != $sample.value:
        return true
    else:
      seen[key] = $sample.value
  false

proc sampleForSlot*(samples: seq[MetricSample]; name: string;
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

proc sampleValueByLabel*(samples: seq[MetricSample]; name: string;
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

proc conflictingLabelValue*(samples: seq[MetricSample]; name: string;
                           key: string; value: string): bool =
  ## True when two series carry the same metric name and the same label
  ## VALUE but disagree on their value.
  ##
  ## The ``cnpg_collector_pg_wal`` metric publishes several dimensions
  ## through the ``value`` label. Two series that share the metric name
  ## and the label value are two readings of the SAME dimension, and they
  ## must agree (M1-F09).
  var seen: Table[string, string] = initTable[string, string]()
  for sample in samples:
    if sample.name != name:
      continue
    if key notin sample.labels:
      continue
    if sample.labels[key] != value:
      continue
    let identity = labelKey(sample.labels)
    if identity in seen:
      if seen[identity] != $sample.value:
        return true
    else:
      seen[identity] = $sample.value
  false

proc finiteValue*(sample: Option[MetricSample]): (bool, float64) =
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

proc bytesFrom*(sample: Option[MetricSample]; provenance: TelemetryProvenance;
               missingDetail: string): ObservedBytes =
  ## Converts one sample into a byte quantity.
  ##
  ## A negative value is not a byte count, and it is INVALID rather than
  ## clamped: a clamped value would be a different fact (W4).
  ##
  ## A FRACTIONAL value is not a byte count either. Prometheus carries
  ## every sample as a floating point number, so a truncated conversion
  ## would silently invent a byte count that the exporter never reported
  ## (B-R15).
  ##
  ## A value that does not fit into an unsigned 64-bit integer is
  ## OUT OF RANGE. It is rejected before the conversion, never truncated
  ## (B-R15).
  if sample.isNone:
    return missingBytes(missingDetail, provenance)
  let found = sample.get()
  if found.kind == mvNonFinite:
    return invalidBytes("the metric value is not a finite number", provenance)
  if found.kind == mvInvalid:
    return invalidBytes("the metric value is not a number", provenance)
  if found.value < 0:
    return invalidBytes("the metric value is negative", provenance)
  if found.value != floor(found.value):
    return invalidBytes("the byte count is not a whole number", provenance)
  # The largest byte count that fits into an unsigned 64-bit integer.
  # The bound is checked BEFORE the conversion, so a value that is out of
  # range is never truncated into a plausible byte count (B-R15).
  if found.value > 1.8446744073709552e19:
    return invalidBytes("the byte count does not fit into an unsigned 64-bit " &
      "integer", provenance)
  knownBytes(uint64(found.value), provenance)

proc countFrom*(sample: Option[MetricSample]; provenance: TelemetryProvenance;
               missingDetail: string): ObservedCount =
  ## Converts one sample into a count.
  ##
  ## A count is never negative, and a fractional count is not a count. A
  ## value that does not fit into a signed 64-bit integer is rejected
  ## before the conversion, never truncated (M1-F09).
  if sample.isNone:
    return missingCount(missingDetail, provenance)
  let found = sample.get()
  if found.kind != mvFinite:
    return ObservedCount(state: esInvalid,
      detail: "the count is not a finite number", provenance: provenance)
  if found.value < 0:
    return ObservedCount(state: esInvalid,
      detail: "the count is negative", provenance: provenance)
  if found.value != floor(found.value):
    return ObservedCount(state: esInvalid,
      detail: "the count is not a whole number", provenance: provenance)
  if found.value > 9.223372036854775e18:
    return ObservedCount(state: esInvalid,
      detail: "the count does not fit into a signed 64-bit integer",
      provenance: provenance)
  knownCount(int64(found.value), provenance)

proc deriveSegmentBytes*(storage: WalStorage;
                        provenance: TelemetryProvenance): ObservedBytes =
  ## The size of ONE WAL segment, derived from the published quantities.
  ##
  ## The upstream exporter publishes the total size of the WAL segments and
  ## their count. The size of one segment is their quotient. The quotient
  ## exists only when BOTH operands were observed (M1-F02).
  if storage.segmentBytesTotal.state != esObserved or
     storage.segmentCount.state != esObserved:
    return missingBytes(
      "the WAL segment size needs the observed size and the observed count",
      provenance)
  let count = storage.segmentCount.value
  if count <= 0:
    return invalidBytes("the WAL segment count is not positive", provenance)
  let total = storage.segmentBytesTotal.value
  let segments = uint64(count)
  if total mod segments != 0u64:
    # The total size is not a whole number of segments, so the quotient
    # would be an approximation rather than a fact.
    return invalidBytes(
      "the WAL size is not a whole multiple of the segment count", provenance)
  knownBytes(total div segments, provenance)

proc deriveWalShare*(storage: WalStorage;
                    provenance: TelemetryProvenance): ObservedFraction =
  ## The WAL share of the volume capacity.
  ##
  ## The share is the ratio of the WAL bytes to the volume capacity. Both
  ## operands are byte quantities, so the ratio is dimensionally sound.
  ##
  ## This is NOT the filesystem utilisation: the volume also holds the
  ## other PostgreSQL files, and the exporter publishes no free space
  ## evidence (M1-F02).
  if storage.segmentBytesTotal.state != esObserved or
     storage.volumeCapacityBytes.state != esObserved:
    return missingFraction(
      "the WAL share needs the observed WAL size and the observed capacity",
      provenance)
  let capacity = storage.volumeCapacityBytes.value
  if capacity == 0:
    return invalidFraction("the WAL volume capacity is zero", provenance)
  knownFraction(float64(storage.segmentBytesTotal.value) / float64(capacity),
    provenance)
