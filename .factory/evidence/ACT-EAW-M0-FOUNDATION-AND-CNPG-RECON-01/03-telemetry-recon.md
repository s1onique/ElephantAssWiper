# 03 — Telemetry Reconnaissance

Status: **COMPLETE as a design decision. No production telemetry adapter
was built, by design.**

## The question

CNPG already exposes replication-slot information, WAL archive status and
WAL receiver health. Before designing a direct PostgreSQL connection
adapter, the existing telemetry must be understood.

## What CNPG already exposes

The instance manager exposes a Prometheus endpoint on port **9187**, named
`metrics`. The operator exposes its own metrics on port 8080.

### The predefined instance metrics

| Metric                                                  | Purpose                                     |
| ------------------------------------------------------- | ------------------------------------------- |
| `cnpg_collector_pg_wal{value="count"}`                   | The number of WAL segments in `pg_wal`       |
| `cnpg_collector_pg_wal{value="size"}`                    | The total size of those segments             |
| `cnpg_collector_pg_wal{value="volume_size"}`             | The size of the WAL volume                   |
| `cnpg_collector_pg_wal{value="volume_max"}`              | The maximum size of the WAL volume           |
| `cnpg_collector_pg_wal{value="keep"}`                    | The `wal_keep_size` configuration            |
| `cnpg_collector_pg_wal{value="min"}`                     | The `min_wal_size` configuration             |
| `cnpg_collector_pg_wal{value="max"}`                     | The `max_wal_size` configuration             |
| `cnpg_collector_pg_wal{value="slots_max"}`               | The `max_slot_wal_keep_size` configuration    |
| `cnpg_collector_pg_wal_archive_status{value="ready"}`    | The pending archival backlog                 |
| `cnpg_collector_pg_wal_archive_status{value="done"}`     | The completed archival count                 |
| `cnpg_collector_sync_replicas{value="expected"}`         | The requested synchronous replicas           |
| `cnpg_collector_sync_replicas{value="observed"}`         | The observed synchronous replicas            |
| `cnpg_collector_sync_replicas{value="min"}`              | The minimum synchronous replicas             |
| `cnpg_collector_sync_replicas{value="max"}`              | The maximum synchronous replicas             |
| `cnpg_collector_nodes_used`                              | The number of distinct nodes                 |
| `cnpg_collector_fencing_on`                              | 1 when the instance is fenced                |
| `cnpg_collector_manual_switchover_required`              | 1 when a manual switchover is required       |
| `cnpg_collector_replica_mode`                            | 1 in replica-cluster mode                    |
| `cnpg_collector_last_failed_backup_timestamp`            | The last failed backup                       |
| `cnpg_collector_last_available_backup_timestamp`         | The last available backup                    |
| `cnpg_collector_first_recoverability_point`              | The first point of recoverability            |
| `cnpg_collector_up`                                      | 1 when PostgreSQL is up                      |
| `cnpg_collector_postgres_version{full="18.6"}`           | The PostgreSQL version                       |
| `cnpg_collector_replicas_diverged`                       | The number of diverged instances (1.31+)     |
| `cnpg_collector_collection_duration_seconds`             | The collection duration                      |
| `cnpg_collector_collections_total`                       | The number of collections                    |
| `cnpg_collector_cache_hits` / `cache_misses`             | The output cache counters                    |
| `cnpg_collector_last_update_timestamp`                   | The last cache refresh                       |

### The replication slot metric

The default monitoring configuration provides `pg_replication_slots` with
the slot name, the type, whether the slot is active, and the lag from the
primary.

### The custom query surface

A custom metric is a user-defined SQL query. The documented `pg_replication`
example provides exactly the signals the M1 telemetry model needs:

```sql
SELECT CASE WHEN NOT pg_catalog.pg_is_in_recovery() THEN 0
            ELSE GREATEST (0, EXTRACT(EPOCH FROM
                 (pg_catalog.now() OPERATOR(pg_catalog.-)
                  pg_catalog.pg_last_xact_replay_timestamp()))) END AS lag,
       pg_catalog.pg_is_in_recovery() AS in_recovery,
       EXISTS (TABLE pg_catalog.pg_stat_wal_receiver) AS is_wal_receiver_up,
       (SELECT pg_catalog.count(*) FROM pg_catalog.pg_stat_replication)
           AS streaming_replicas
```

## The security model

* The exporter runs as **`cnpg_metrics_exporter`**, a role with
  `pg_monitor` privileges only. It is **not** the `postgres` superuser.
  This was a deliberate upstream hardening in 1.28.3 (CVE-2026-44477).
* The connection uses **peer authentication** over the pod-local Unix
  socket. `session_user` is never a superuser, so the monitoring session
  cannot escalate via `RESET ROLE` or `RESET SESSION AUTHORIZATION`.
* The role is created on the primary and propagates to the standbys and
  the replica clusters through streaming replication. A replica cluster
  upgraded before its source primary will fail to scrape until the source
  primary is upgraded.
* Custom queries run in a transaction whose `search_path` is pinned to
  `pg_catalog, public, pg_temp`, so a user-owned object cannot shadow a
  catalog object.
* A custom query that reads a user-owned table needs an explicit `GRANT`,
  and the schema must be qualified.
* TLS on the metrics port is opt-in through `.spec.monitoring.tls.enabled`.
  When enabled, the `serverName` must match the certificate, which for the
  default certificate is `<cluster-name>-rw`.

## Freshness, resets and counters

* The monitoring outputs are **cached for thirty seconds** by default, so a
  scrape is **not** a fresh reading. The cache is observable through
  `cache_hits`, `cache_misses` and `last_update_timestamp`.
  `.spec.monitoring.metricsQueriesTTL` set to zero disables the cache.
* The `cnpg_collector_pg_wal` gauges are absolute values, not counters, so
  a counter reset is not a concern for them.
* `cnpg_collector_collections_total` is a counter. A scrape that observes a
  decrease indicates a restarted instance manager.
* The `stats_reset` label appears on the `pg_stat_*` derived metrics
  (for example `cnpg_collector_wal_bytes`). A change in `stats_reset`
  invalidates a rate derived from that metric.
* `cnpg_collector_last_failed_backup_timestamp` and
  `cnpg_collector_first_recoverability_point` were deprecated in 1.26 and
  remain functional.

## The three acquisition mechanisms

| Approach                    | Advantages                                   | Disadvantages                           |
| --------------------------- | -------------------------------------------- | --------------------------------------- |
| Direct CNPG exporter scrape | Minimal additional infrastructure            | Pod reachability and endpoint security  |
| Prometheus-compatible API   | Historical observations, existing monitoring | Dependency on monitoring infrastructure |
| Direct PostgreSQL SQL       | Precise and extensible telemetry             | Credentials, privileges and connections |

## The decision

**Support the direct CNPG metrics scrape first, for standalone operation.
A Prometheus-compatible API is the optional second step, for historical
evidence. Direct SQL is deferred.**

The reasoning:

1. The direct scrape needs **no additional infrastructure**, so EAW can be
   qualified in a lab with nothing but a CNPG installation. The exporter
   already runs on every instance Pod.
2. The exporter needs **no database credentials**. The
   `cnpg_metrics_exporter` role is a `pg_monitor` member, so EAW never
   holds a superuser password. A credential inside a diagnostic tool is a
   liability, and the ACT's non-negotiable rules forbid committing or
   handling secrets.
3. A Prometheus-compatible API is valuable precisely because it carries the
   **history** EAW needs for a staleness judgement. That is the M2 concern,
   and it justifies making it the second step rather than the first.
4. Direct SQL is the most precise, but it requires credentials, privileges
   and a connection path. It is deferred until the metrics-first route has
   been shown to be insufficient.

**Three competing production telemetry adapters will not be built.** M1
implements the direct CNPG scrape. The Prometheus-compatible API is a
separate, later decision, made on evidence rather than on speculation.

## What M0 did about this

M0 implements **none** of the three. It establishes the observation model,
separates the topology health from the replication and archive health, and
reports the replication and archive health as `unknown`.

The consequence is visible in the output. A cluster whose Pods are all Ready
is reported as:

```json
{
  "topology_status": "healthy",
  "replication_status": "unknown",
  "archive_status": "unknown",
  "verdict": "investigation_required"
}
```

That is the honest reading, and it is the reason the M0 verdict is
`investigation_required` rather than `healthy`.

## Sanitized fixtures captured

No live metrics were captured, because no authorized context was
designated. The repository therefore contains **no** production metrics
evidence at all.

The M0 fixtures are synthetic Kubernetes observations under
`tests/fixtures/`. They contain synthetic names, synthetic UIDs and
synthetic node names. They contain no production addresses, no hostnames,
no credentials and no incident data.

## Open questions carried to M1

* The reachability of the metrics endpoint from the EAW process is
  unverified. A pod-local scrape usually needs a port forward or an
  in-cluster deployment, which affects the deployment design.
* The `pg_replication_slots` metric comes from the **default** monitoring
  configuration. A cluster that disables the default queries would not
  expose it, and the fallback would be a custom query.
* The slot retention bytes are not directly exposed by a predefined metric;
  they would need either a custom query over `pg_replication_slots` or the
  `safe_wal_size` field. This must be resolved in M1.
* The 30 second cache means that a slot that just became inactive may still
  look active for up to half a minute. The staleness model must account
  for it.
