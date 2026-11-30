# The M1 PostgreSQL telemetry metrics contract

This document records the metrics that EAW consumes, and the support level
of every required observation. It is the authority for the M1 telemetry
work: no metric semantics are inferred from a metric NAME alone.

Every entry below was read from an IMMUTABLE upstream source. A mutable
branch is never a verification source, because its content can change
after the fact.

| Source | Reference |
| ------ | --------- |
| Default monitoring queries | `cloudnative-pg/cloudnative-pg` tag `v1.30.2`, `config/manager/default-monitoring.yaml` |
| Default monitoring documentation | `cloudnative-pg/cloudnative-pg` tag `v1.30.2`, `docs/src/monitoring.md` |

The compatibility matrix of the repository lives in
`docs/cnpg-compatibility.md`. The metric contract is bound to the operator
versions that the matrix qualifies.

## How the exporter names its metrics

A SQL query named `<query>` with a column `<column>` is exposed as
`cnpg_<query>_<column>`. The columns with `usage: "LABEL"` become the
labels of the metric; every other column becomes the value.

The operator ALSO exposes metrics that it computes itself, in Go, without
a SQL query. Those metrics carry the `cnpg_collector_` prefix and are
documented in the sample output of the monitoring documentation.

## The contract

`metric_type` is the Prometheus exposition type. `unit` is the unit of the
VALUE, not of the metric family.


### Instance

| Field | Value |
| ----- | ----- |
| `metric_name` | `cnpg_collector_up` |
| `metric_type` | gauge |
| `unit` | boolean |
| `labels` | `cluster` |
| `sql_expression` | operator computed, not a SQL query |
| `postgresql_version_requirement` | none |
| `cnpg_version_requirement` | 1.30.2 |
| `exporter_cache_behavior` | not cached |
| `null_semantics` | 1 means PostgreSQL answered; 0 means it did not |
| `source_commit` | `v1.30.2` |

| Field | Value |
| ----- | ----- |
| `metric_name` | `cnpg_collector_postgres_version` |
| `metric_type` | gauge |
| `unit` | version number |
| `labels` | `cluster`, `full` |
| `sql_expression` | operator computed, not a SQL query |
| `postgresql_version_requirement` | none |
| `cnpg_version_requirement` | 1.30.2 |
| `exporter_cache_behavior` | not cached |
| `null_semantics` | the `full` label carries `Major.Minor.Patch` |
| `source_commit` | `v1.30.2` |

| Field | Value |
| ----- | ----- |
| `metric_name` | `cnpg_collector_pg_replication_in_recovery` |
| `metric_type` | gauge |
| `unit` | boolean |
| `labels` | none |
| `sql_expression` | `pg_catalog.pg_is_in_recovery() AS in_recovery` |
| `postgresql_version_requirement` | none |
| `cnpg_version_requirement` | 1.30.2 |
| `exporter_cache_behavior` | cached for 30s by default |
| `null_semantics` | 1 in recovery, 0 writable primary |
| `source_commit` | `v1.30.2` |

| Field | Value |
| ----- | ----- |
| `metric_name` | `cnpg_collector_pg_replication_is_wal_receiver_up` |
| `metric_type` | gauge |
| `unit` | boolean |
| `labels` | none |
| `sql_expression` | `EXISTS (TABLE pg_catalog.pg_stat_wal_receiver) AS is_wal_receiver_up` |
| `postgresql_version_requirement` | none |
| `cnpg_version_requirement` | 1.30.2 |
| `exporter_cache_behavior` | cached for 30s by default |
| `null_semantics` | 1 when a WAL receiver row exists |
| `source_commit` | `v1.30.2` |


### Replication

| Field | Value |
| ----- | ----- |
| `metric_name` | `cnpg_collector_pg_stat_replication_replay_diff_bytes` |
| `metric_type` | gauge |
| `unit` | bytes |
| `labels` | `usename`, `application_name`, `client_addr`, `client_port` |
| `sql_expression` | `COALESCE(pg_catalog.pg_wal_lsn_diff(pg_catalog.pg_current_wal_lsn(), replay_lsn),0) AS replay_diff_bytes` |
| `postgresql_version_requirement` | none |
| `cnpg_version_requirement` | 1.30.2 |
| `exporter_cache_behavior` | cached for 30s by default |
| `null_semantics` | 0 when the replica has replayed everything |
| `source_commit` | `v1.30.2` |

| Field | Value |
| ----- | ----- |
| `metric_name` | `cnpg_collector_pg_stat_replication_flush_diff_bytes` |
| `metric_type` | gauge |
| `unit` | bytes |
| `labels` | `usename`, `application_name`, `client_addr`, `client_port` |
| `sql_expression` | `pg_catalog.pg_wal_lsn_diff(pg_catalog.pg_current_wal_lsn(), flush_lsn) AS flush_diff_bytes` |
| `postgresql_version_requirement` | none |
| `cnpg_version_requirement` | 1.30.2 |
| `exporter_cache_behavior` | cached for 30s by default |
| `null_semantics` | 0 when the replica flushed everything |
| `source_commit` | `v1.30.2` |

| Field | Value |
| ----- | ----- |
| `metric_name` | `cnpg_collector_pg_stat_replication_replay_lag_seconds` |
| `metric_type` | gauge |
| `unit` | seconds |
| `labels` | `usename`, `application_name`, `client_addr`, `client_port` |
| `sql_expression` | `COALESCE((EXTRACT(EPOCH FROM replay_lag)),0)::float AS replay_lag_seconds` |
| `postgresql_version_requirement` | none |
| `cnpg_version_requirement` | 1.30.2 |
| `exporter_cache_behavior` | cached for 30s by default |
| `null_semantics` | 0 when the replica reports no lag; the server computes the value |
| `source_commit` | `v1.30.2` |

### Slots

| Field | Value |
| ----- | ----- |
| `metric_name` | `cnpg_collector_pg_replication_slots_pg_wal_lsn_diff` |
| `metric_type` | gauge |
| `unit` | bytes |
| `labels` | `slot_name`, `slot_type`, `database` |
| `sql_expression` | `(CASE pg_catalog.pg_is_in_recovery() WHEN TRUE THEN pg_catalog.pg_wal_lsn_diff(pg_catalog.pg_last_wal_receive_lsn(), restart_lsn) ELSE pg_catalog.pg_wal_lsn_diff(pg_catalog.pg_current_wal_lsn(), restart_lsn) END) as pg_wal_lsn_diff` |
| `postgresql_version_requirement` | none |
| `cnpg_version_requirement` | 1.30.2 |
| `exporter_cache_behavior` | cached for 30s by default |
| `null_semantics` | the `active` column has `usage: "GAUGE"`, so it is a SEPARATE metric and not a label of the distance; the distance is 0 when the slot is at the current position |
| `source_commit` | `v1.30.2` |

The query selects `WHERE NOT temporary`, so a temporary slot is never
reported.

### Archiver

| Field | Value |
| ----- | ----- |
| `metric_name` | `cnpg_collector_pg_stat_archiver_archived_count` |
| `metric_type` | counter |
| `unit` | segments |
| `labels` | none |
| `sql_expression` | `archived_count FROM pg_catalog.pg_stat_archiver` |
| `postgresql_version_requirement` | none |
| `cnpg_version_requirement` | 1.30.2 |
| `exporter_cache_behavior` | cached for 30s by default |
| `null_semantics` | a counter, so a single sample never establishes progress on its own |
| `source_commit` | `v1.30.2` |

| Field | Value |
| ----- | ----- |
| `metric_name` | `cnpg_collector_pg_stat_archiver_failed_count` |
| `metric_type` | counter |
| `unit` | attempts |
| `labels` | none |
| `sql_expression` | `failed_count FROM pg_catalog.pg_stat_archiver` |
| `postgresql_version_requirement` | none |
| `cnpg_version_requirement` | 1.30.2 |
| `exporter_cache_behavior` | cached for 30s by default |
| `null_semantics` | a counter; an increment between two observations is the failure evidence |
| `source_commit` | `v1.30.2` |

| Field | Value |
| ----- | ----- |
| `metric_name` | `cnpg_collector_pg_stat_archiver_seconds_since_last_archival` |
| `metric_type` | gauge |
| `unit` | seconds |
| `labels` | none |
| `sql_expression` | `COALESCE(EXTRACT(EPOCH FROM (pg_catalog.now() OPERATOR(pg_catalog.-) last_archived_time)), -1) AS seconds_since_last_archival` |
| `postgresql_version_requirement` | none |
| `cnpg_version_requirement` | 1.30.2 |
| `exporter_cache_behavior` | cached for 30s by default |
| `null_semantics` | -1 when nothing was ever archived |
| `source_commit` | `v1.30.2` |

The `pg_stat_archiver` query carries a `predicate_query`: it is only
executed when the instance is NOT in recovery, or when `archive_mode` is
`always`. A replica therefore does not expose the archiver metrics at all,
which is a MISSING metric rather than a zero.

### WAL files and storage

| Field | Value |
| ----- | ----- |
| `metric_name` | `cnpg_collector_pg_wal` |
| `metric_type` | gauge |
| `unit` | bytes for `value="size"`, segments for `value="count"` |
| `labels` | `value` |
| `sql_expression` | operator computed, not a SQL query |
| `postgresql_version_requirement` | none |
| `cnpg_version_requirement` | 1.30.2 |
| `exporter_cache_behavior` | not cached |
| `null_semantics` | `value="size"` is `(wal_segment_size * count)`; `value="volume_size"` is the size of the volume |
| `source_commit` | `v1.30.2` |

| Field | Value |
| ----- | ----- |
| `metric_name` | `cnpg_collector_pg_wal_archive_status` |
| `metric_type` | gauge |
| `unit` | segments |
| `labels` | `value` |
| `sql_expression` | operator computed, not a SQL query |
| `postgresql_version_requirement` | none |
| `cnpg_version_requirement` | 1.30.2 |
| `exporter_cache_behavior` | not cached |
| `null_semantics` | `value="ready"` is the number of `.ready` files, `value="done"` the number of `.done` files |
| `source_commit` | `v1.30.2` |

### Recoverability and backup

| Field | Value |
| ----- | ----- |
| `metric_name` | `cnpg_collector_last_available_backup_timestamp` |
| `metric_type` | gauge |
| `unit` | unix seconds |
| `labels` | none |
| `sql_expression` | operator computed, not a SQL query |
| `postgresql_version_requirement` | none |
| `cnpg_version_requirement` | 1.30.2 |
| `exporter_cache_behavior` | not cached |
| `null_semantics` | DEPRECATED since 1.26; 0 until the first backup completed to the object store |
| `source_commit` | `v1.30.2` |

| Field | Value |
| ----- | ----- |
| `metric_name` | `cnpg_collector_first_recoverability_point` |
| `metric_type` | gauge |
| `unit` | unix seconds |
| `labels` | none |
| `sql_expression` | operator computed, not a SQL query |
| `postgresql_version_requirement` | none |
| `cnpg_version_requirement` | 1.30.2 |
| `exporter_cache_behavior` | not cached |
| `null_semantics` | DEPRECATED since 1.26; 0 until the first backup completed to the object store |
| `source_commit` | `v1.30.2` |

| Field | Value |
| ----- | ----- |
| `metric_name` | `cnpg_collector_last_failed_backup_timestamp` |
| `metric_type` | gauge |
| `unit` | unix seconds |
| `labels` | none |
| `sql_expression` | operator computed, not a SQL query |
| `postgresql_version_requirement` | none |
| `cnpg_version_requirement` | 1.30.2 |
| `exporter_cache_behavior` | not cached |

## The required observation inventory

| Category | Observation | Support level |
| -------- | ----------- | ------------- |
| Instance | PostgreSQL availability | `SUPPORTED_AND_OBSERVABLE` (`cnpg_collector_up`) |
| Instance | PostgreSQL version | `SUPPORTED_AND_OBSERVABLE` (`cnpg_collector_postgres_version`) |
| Instance | Recovery role | `SUPPORTED_AND_OBSERVABLE` (`cnpg_collector_pg_replication_in_recovery`) |
| Replication | Sender state | `SUPPORTED_AND_OBSERVABLE` (`cnpg_collector_pg_stat_replication_*`) |
| Replication | Receiver state | `SUPPORTED_AND_OBSERVABLE` (`cnpg_collector_pg_replication_is_wal_receiver_up`) |
| Replication | Replay lag | `SUPPORTED_AND_OBSERVABLE` (`..._replay_diff_bytes`, `..._replay_lag_seconds`) |
| Slots | Name, type, activity | `SUPPORTED_AND_OBSERVABLE` (`cnpg_collector_pg_replication_slots_*`) |
| Slots | Restart-LSN distance | `SUPPORTED_AND_OBSERVABLE`, approximate beyond 2^53 bytes |
| Archiver | Successful archives | `SUPPORTED_AND_OBSERVABLE` (`..._archived_count`) |
| Archiver | Failed archives | `SUPPORTED_AND_OBSERVABLE` (`..._failed_count`) |
| Archiver | Last success / failure | `SUPPORTED_AND_OBSERVABLE` (`..._seconds_since_last_archival`) |
| WAL files | Segment count | `SUPPORTED_AND_OBSERVABLE` (`cnpg_collector_pg_wal{value="count"}`) |
| WAL files | Segment size | `SUPPORTED_AND_OBSERVABLE` (`cnpg_collector_pg_wal{value="size"}`) |
| WAL files | Pending `.ready` files | `SUPPORTED_AND_OBSERVABLE` (`cnpg_collector_pg_wal_archive_status{value="ready"}`) |
| Storage | Actual WAL occupancy | `SUPPORTED_AND_OBSERVABLE` (`cnpg_collector_pg_wal{value="size"}`) |
| Storage | Available capacity | `SUPPORTED_AND_OBSERVABLE` (`cnpg_collector_pg_wal{value="volume_max"}`) |
| Recovery | Streaming versus archive-based recovery | `SUPPORTED_BUT_NOT_EXPOSED`: the exporter exposes the recovery ROLE, never the recovery MODE |
| Backup | Native recoverability | `SUPPORTED_AND_OBSERVABLE` (`cnpg_collector_first_recoverability_point`), deprecated |
| Backup | Plugin-based recoverability | `VERSION_DEPENDENT`: the plugin metrics are not part of the default monitoring set |

The recovery MODE observation is the one required observation that the
default exporter does not expose. EAW therefore reports it as
`SUPPORTED_BUT_NOT_EXPOSED` and never infers it from the presence of a
WAL receiver: a standby that is still restoring an archive also runs a WAL
receiver once it reaches the consistency point.

## The empirical corrections of the live reconnaissance

The live reconnaissance of the CNPG 1.28.1 environment established five
discrepancies between the offline fixtures and the DEPLOYED exporter. The
offline fixtures were derived from the operator documentation of a DIFFERENT
release, and the deployed exporter behaves differently.

The corrections below are the authority for the deployed environment. They
are qualified by the empirical fixtures under
`tests/fixtures/telemetry-cnpg128-*/`, which are RECONSTRUCTED from the
observed exposition and are labelled as such in their manifest.

| Observation | Deployed value | Required interpretation |
| ----------- | -------------- | ----------------------- |
| `cnpg_collector_pg_wal{value="volume_size"}` | `NaN` | the storage capacity is UNAVAILABLE |
| `cnpg_collector_pg_wal{value="volume_max"}` | `NaN` | the storage capacity is UNAVAILABLE |
| `cnpg_collector_pg_wal{value="slots_max"}` | `NaN` | the exporter derived slot bound is UNAVAILABLE |
| `cnpg_pg_replication_slots_pg_wal_lsn_diff` | `-160` | a SIGNED distance, not a positive retention |
| `cnpg_pg_settings_setting{name="max_slot_wal_keep_size"}` | `-1` | the configured slot retention is UNLIMITED |
| `cnpg_pg_replication_lag` | `0` with the receiver down | a reported gauge, NOT proof of freshness |

A `NaN` capacity is UNAVAILABLE and never an observed zero. The exporter
published the value because it could not DERIVE the capacity, and the
storage assessment therefore has no capacity to rely on.

A negative slot distance is a VALID observation. The upstream expression is
`pg_wal_lsn_diff(...)`, which is SIGNED, and a negative result means that
the slot is ahead of the reported LSN. EAW retains the SIGNED measurement
and derives the nonnegative retention estimate SEPARATELY. The signed
measurement never passes through the generic unsigned byte parser.

A `replication_lag` gauge of zero is a REPORTED GAUGE. It is not proof of
freshness, and it is never proof of freshness in the presence of a
downstream receiver: the receiver state is the authoritative evidence of
the connection.

`max_slot_wal_keep_size = -1` is a CONFIGURATION fact. It establishes that
the slots may retain WAL without an upper bound, and it establishes neither
a retention nor a storage pressure.

### The upstream authority of the metric identities

The identities above are not EAW's invention and not the invention of a
fixture. They are the identities that the operator itself publishes, and
they are derived from the upstream source of the pinned release
`v1.28.1` (operator commit `1ecc48340`).

The upstream exporter derives a user defined metric as
`cnpg_<query>_<column>`, and it publishes its own metrics with the
`cnpg_collector_` prefix. The published monitoring configuration of the
release defines:

| Upstream query | Published columns | Resulting metric identity |
| -------------- | ----------------- | ------------------------ |
| `pg_settings` | `name` (LABEL), `setting` (GAUGE) | `cnpg_pg_settings_setting{name="..."}` |
| `pg_replication` | `lag`, `in_recovery`, `is_wal_receiver_up`, `streaming_replicas` | `cnpg_pg_replication_lag` |
| `pg_replication_slots` | `slot_name`, `slot_type`, `database`, `active`, `pg_wal_lsn_diff` | `cnpg_pg_replication_slots_pg_wal_lsn_diff` |
| `pg_stat_replication` | `replay_lag_seconds`, `replay_diff_bytes`, `flush_diff_bytes` | `cnpg_pg_stat_replication_replay_lag_seconds` |

The `slots_max` bound is NOT a query derived metric. The upstream collector
computes it and publishes it through the `value` label of
`cnpg_collector_pg_wal`, as `value="slots_max"`. The collector publishes it
as a NON-FINITE value when the setting `max_slot_wal_keep_size` is `-1`,
and it expresses the bound in WAL SEGMENTS.

The `pg_replication_lag` gauge and the
`cnpg_pg_stat_replication_replay_lag_seconds` series are DIFFERENT
measurements. The first is the LOCAL lag of the instance; the second is the
per-connection lag that the primary publishes for each streaming standby.
EAW keeps them separate.

The physical slots of the operator carry an EMPTY `database` label, because
a physical replication slot is not associated with a particular database.

### The correction of the invented identities

An earlier revision of EAW published three metric identities that the
DEPLOYED exporter never produces:

| Invented identity | The published identity |
| ----------------- | ---------------------- |
| `cnpg_pg_settings_max_slot_wal_keep_size` | `cnpg_pg_settings_setting{name="max_slot_wal_keep_size"}` |
| `cnpg_pg_replication_slots_max_count` | `cnpg_collector_pg_wal{value="slots_max"}` |
| `cnpg_pg_stat_replication_replay_lag_seconds` as the LOCAL lag | `cnpg_pg_replication_lag` |

The fixtures were then rewritten to match the INVENTED names, so the
implementation and the fixtures agreed with each other and NOT with the
exporter. That is precisely the failure that an empirical regression
fixture must prevent. The empirical witnesses now pin the published
identities, and they FAIL when an invented identity returns.

## The correction of the reconnaissance interpretation

The reconnaissance report attributed the observed slot distance and the
observed retention to the PRIMARY. The exporter evidence came from the
STANDBY `inst-a-3`, and the slot `_cnpg_inst_a_2` is the SYNCHRONIZED
copy that the operator maintains on a standby for a potential future
promotion.

CloudNativePG distinguishes the PRIMARY HA slot, which retains the WAL that
a streaming standby requires, from the STANDBY HA slot, which maintains the
synchronized slot state. The operator synchronizes the standby copies from
the primary periodically.

The corrected disposition of the observed incident:

| Condition | Verdict |
| --------- | ------- |
| The primary cannot start because of low disk space | `CONFIRMED` |
| Substantial WAL is present on `inst-a-3` | `CONFIRMED` |
| A large standby local slot distance is present | `CONFIRMED` |
| The persistence of the local retention pressure | `SUPPORTED` |
| The staleness of the replica `inst-a-2` | `NOT_ESTABLISHED` |
| A large retention on the PRIMARY | `UNKNOWN` |
| The contemporary progress of the S3 archival | `UNKNOWN` |
| A historical archival failure caused the incident | `NOT_ESTABLISHED` |
| A safe automatic replica remediation candidate | `NONE` |

An inactive synchronized slot on a standby does NOT establish that the
replica that the slot names is stale: such a slot may normally have no local
WAL sender consuming it.

The historical `.done` files and the historical `ContinuousArchiving=True`
condition do NOT prove successful contemporary offloading by the unavailable
primary. In PostgreSQL, `archive_mode=on` does not enable the archiver
during standby recovery; the mode that archives received WAL while in
recovery is `always`.

The cluster is also deliberately protected against an automatic failover: the
operator stops a cluster whose storage is exhausted rather than initiating a
potentially destructive chain of failovers, so that an administrator can
recover through a volume expansion. The observed incident is therefore not
necessarily evidence of a malfunctioning operator.

## The capture count discrepancy

The exit report of the reconnaissance enumerates ten captures, and the
reconciliation document carries five timestamps. The two inventories do not
agree, and the original capture inventory is no longer available.

The discrepancy is therefore recorded as **UNRESOLVED**. The provenance of
the fixtures does NOT reconcile it: the fact that a fixture is a
reconstruction says nothing about how many captures were taken. What the
provenance establishes is only WHICH of the three fixture categories a
fixture belongs to.

The three categories are kept SEPARATE:

| Category | Manifest provenance | Permitted contents |
| -------- | ------------------- | ------------------ |
| A raw capture | `capture` | the actual exporter response, byte for byte |
| A faithful reconstruction | `reconstructed` | the OBSERVED values and label sets, with the omissions documented in the manifest |
| A synthetic scenario | `synthetic` | deliberately constructed measurements that exercise a specified behaviour |

The fixtures under `tests/fixtures/telemetry-cnpg128-*/` follow this
classification:

| Fixture | Provenance | Basis |
| ------- | ---------- | ----- |
| `telemetry-cnpg128-healthy` | `reconstructed` | the observed `NS-EVENTS/events` exposition |
| `telemetry-cnpg128-standby-slot-retention` | `reconstructed` | the observed `NS-CONFLUENCE/confluence` exposition |
| `telemetry-cnpg128-primary-unavailable` | `synthetic` | a constructed scenario that exercises an absent primary side |

A reconstruction preserves the OBSERVED measurements. It never invents a
measurement, and it never substitutes one for another: the WAL segment
count, the WAL byte count, the slot distance and the archiver counters of
the reconstruction are the ones that the reconnaissance recorded. Where the
reconstruction omits a series that the reconnaissance did not record, the
omission is documented in the manifest.

A synthetic scenario is NOT evidence of an incident. It exists to exercise
a specified behaviour of the implementation, and it is never cited as an
observation of a live environment.


The archive backend is determined from the OBSERVED CNPG Cluster
configuration, never from the metrics.

| Classification | Meaning |
| -------------- | ------- |
| `ARCHIVE_DISABLED` | no archive configuration |
| `NATIVE_BARMAN` | the in-core Barman Cloud backend |
| `BARMAN_CLOUD_PLUGIN` | the Barman Cloud CNPG-I plugin |
| `OTHER_PLUGIN` | another archive plugin |
| `CONFLICTING_CONFIGURATION` | more than one archive backend is configured |
| `UNKNOWN` | the configuration could not be read |

The native Barman Cloud backend and the plugin expose DIFFERENT backup
metrics, and neither of them establishes current WAL archival progress.
The native metrics above are the only archive-related metrics that the
default monitoring set exposes.

## The limits of a single observation

A single observation can establish that a replica is LAGGING. It
generally cannot establish that the replica is PERMANENTLY STALE, unable
to recover, or safe to destroy. The persistent temporal diagnosis belongs
to M2, which observes the same dimensions over time.

For the same reason, a single counter sample never establishes archive
health: `archived_count` and `failed_count` are counters, so only the
change between two observations carries information.

| `null_semantics` | DEPRECATED since 1.26 |
| `source_commit` | `v1.30.2` |

These three metrics are SEPARATE facts. A successful base backup does not
establish that WAL archiving succeeded, and the recoverability point does
not establish current archival progress. The upstream documentation states
this explicitly: the metrics "will remain zero until the first backup is
completed to the object store. This is separate from WAL archiving."


**Precision limitation.** `pg_wal_lsn_diff` returns `numeric` in
PostgreSQL, and the exporter converts it to a Prometheus float64 sample.
A float64 carries 53 bits of mantissa, so an exact 64-bit LSN difference
is NOT representable beyond 2^53 bytes (about 8 PiB). EAW therefore
treats the slot distance as an APPROXIMATE byte quantity and never
fabricates an exact 64-bit LSN from it.
