# 02 — The upstream metric contract

## The authority

The contract is derived from the upstream project itself, at the pinned
release.

| Item | Value |
| ---- | ----- |
| Project | `cloudnative-pg/cloudnative-pg` |
| Release | `v1.30.2` |
| Commit | `30cca36d32328a78dc96c51db966ce629d5b72db` |
| Tag object type | `commit` |

| Source file | SHA-256 |
| ----------- | ------- |
| `config/manager/default-monitoring.yaml` | `3beb84f14cf22f2091b8c16216244b6d65072f9d27acba524773e97d4288bd28` |
| `docs/src/monitoring.md` | `25f194233f2e6ef590302fd4dac233cce229d445cb5e3e63bb83f93e69e29287` |
| `pkg/management/postgres/webserver/metricserver/wal.go` | `06f3c60ec40ea520cf2fede488196f9feaa0640437285da6adc202c8d966c787` |

## The naming rule

The upstream project publishes TWO kinds of metric, and the distinction
is a FACT about the exporter:

* The metrics that the exporter computes itself carry the
  `cnpg_collector_` prefix.
* The metrics that a monitoring query produces carry the
  `cnpg_<query>_<column>` form, because a user defined metric is
  published under the name of its query and its column.

The upstream documentation states the rule for the user defined metric:

> Output of a user defined metric
> `cnpg_<MetricName>_<ColumnName>{<LabelColumnName>=<LabelColumnValue> ... }`

## The contract, as applied

| Concept | Upstream metric | Kind |
| ------- | --------------- | ---- |
| Availability | `cnpg_collector_up` | collector |
| PostgreSQL version | `cnpg_collector_postgres_version` | collector |
| Recovery role | `cnpg_pg_replication_in_recovery` | SQL (`pg_replication`) |
| WAL receiver | `cnpg_pg_replication_is_wal_receiver_up` | SQL (`pg_replication`) |
| Slot activity | `cnpg_pg_replication_slots_active` | SQL (`pg_replication_slots`) |
| Slot distance | `cnpg_pg_replication_slots_pg_wal_lsn_diff` | SQL (`pg_replication_slots`) |
| Replay distance | `cnpg_pg_stat_replication_replay_diff_bytes` | SQL (`pg_stat_replication`) |
| Flush distance | `cnpg_pg_stat_replication_flush_diff_bytes` | SQL (`pg_stat_replication`) |
| Write distance | `cnpg_pg_stat_replication_write_diff_bytes` | SQL (`pg_stat_replication`) |
| Sent distance | `cnpg_pg_stat_replication_sent_diff_bytes` | SQL (`pg_stat_replication`) |
| Replay lag | `cnpg_pg_stat_replication_replay_lag_seconds` | SQL (`pg_stat_replication`) |
| Write lag | `cnpg_pg_stat_replication_write_lag_seconds` | SQL (`pg_stat_replication`) |
| Flush lag | `cnpg_pg_stat_replication_flush_lag_seconds` | SQL (`pg_stat_replication`) |
| Archived count | `cnpg_pg_stat_archiver_archived_count` | SQL (`pg_stat_archiver`) |
| Failed count | `cnpg_pg_stat_archiver_failed_count` | SQL (`pg_stat_archiver`) |
| Seconds since archive | `cnpg_pg_stat_archiver_seconds_since_last_archival` | SQL (`pg_stat_archiver`) |
| Seconds since failure | `cnpg_pg_stat_archiver_seconds_since_last_failure` | SQL (`pg_stat_archiver`) |
| WAL statistics | `cnpg_collector_pg_wal` | collector |
| Archive status | `cnpg_collector_pg_wal_archive_status` | collector |
| First recoverability point | `cnpg_collector_first_recoverability_point` | collector, deprecated 1.26 |
| Last available backup | `cnpg_collector_last_available_backup_timestamp` | collector, deprecated 1.26 |
| Last failed backup | `cnpg_collector_last_failed_backup_timestamp` | collector, deprecated 1.26 |

The contract lives in `src/eaw/adapters/metrics_contract.nim`, so that it
can be reviewed and qualified on its own.

## The WAL dimensions

The upstream exporter publishes the WAL statistics in FOUR dimensions
with DIFFERENT units. The upstream source is the authority:

```go
exporter.Metrics.PgWALDirectory.WithLabelValues("count").Set(float64(count))
exporter.Metrics.PgWALDirectory.WithLabelValues("size").
  Set(float64(count) * cachedWalPgSettings.walSegmentSize)
...
exporter.Metrics.PgWALDirectory.WithLabelValues("volume_size").Set(walVolumeSize)
exporter.Metrics.PgWALDirectory.WithLabelValues("volume_max").
  Set(walVolumeSize / cachedWalPgSettings.walSegmentSize)
```

| Label | Unit | Meaning |
| ----- | ---- | ------- |
| `count` | segments | the number of WAL segments on the volume |
| `size` | BYTES | the total size of those segments |
| `volume_size` | BYTES | the capacity of the WAL volume |
| `volume_max` | SEGMENTS | that capacity, expressed in WAL segments |

The upstream example:

```
cnpg_collector_pg_wal{value="count"} 9
cnpg_collector_pg_wal{value="size"} 1.50994944e+08
cnpg_collector_pg_wal{value="volume_max"} 128
cnpg_collector_pg_wal{value="volume_size"} 2.147483648e+09
```

**The ratio is therefore:**

```
WAL segment bytes / WAL volume capacity bytes
  = 150994944 / 2147483648
  = 7.03125 %
```

The WAL share is NOT the filesystem utilisation. The exporter publishes no
free space evidence, so the filesystem utilisation is a separate, unknown
fact. EAW reports it as `esUnavailable` and never as the WAL share.

## The immutable upstream fixture

`tests/fixtures/telemetry-upstream-wal-example/elephant-1.prom` is a
transcription of the upstream example. It is NOT derived from the EAW
implementation, and it is the permanent regression fixture for the
documented WAL example.

The upstream SQL derived replication metrics were transcribed from
`config/manager/default-monitoring.yaml`, because the upstream
documentation example does not carry them.

## The other upstream facts the contract records

| Fact | Consequence for EAW |
| ---- | ------------------- |
| The exporter caches its output for thirty seconds | An exposition can be OLDER than the scrape that retrieved it |
| `cnpg_collector_last_collection_error` | The exporter reports its own collection failures |
| The backup metrics are deprecated since 1.26 | They remain zero until the first backup completed |
| The backup metrics do not apply to a plugin architecture | A plugin backend has NO recoverability authority from them |
| The operator manages its HA slots under `_cnpg_` by default | A physical slot outside that prefix is not a managed slot |
| `pg_stat_replication` runs on the primary only | The sender dimensions describe the STANDBY |
| The lag columns can be NULL on an idle system | An absent lag is not an observed zero |
