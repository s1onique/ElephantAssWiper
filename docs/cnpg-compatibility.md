# CloudNativePG Compatibility

This document records the CNPG semantics EAW relies on, the version at which
each behaviour was verified, and the upstream sources the verification was
made against.

**Rule:** EAW never assumes a CNPG internal that has not been verified
against the deployed operator version. The classification in
`src/eaw/domain/lifecycle.nim` is version aware.

**Immutability rule:** every upstream source is named by an immutable release
tag or by an exact commit. A mutable branch such as ``main`` is never a
verification source, because the content it yields can change after the
verification. A release candidate is a specific, immutable tag, but a
*final* release tag is preferred whenever one exists: a release candidate
may be superseded before it ships.

## Live verification of the 1.28 family

The first live reconnaissance against a CNPG **1.28.1** deployment
(`ghcr.io/cloudnative-pg/cloudnative-pg:1.28.1`, commit `1ecc48340`)
established the following facts about the metrics exporter of that
family. They are OBSERVED, not inferred.

| Fact                                              | Observed value                                                                 | Consequence for EAW |
| ------------------------------------------------- | ------------------------------------------------------------------------------- | ------------------- |
| `cnpg_collector_pg_wal{value="volume_max"}`      | `NaN` on every observed instance, healthy and broken alike                        | The WAL volume capacity in SEGMENTS is **UNOBSERVED**. EAW must never report it as zero, and the WAL occupancy is **UNKNOWN** on this family. |
| `cnpg_collector_pg_wal{value="volume_size"}`      | `NaN`                                                                          | The WAL volume capacity in BYTES is **UNOBSERVED**. |
| `cnpg_collector_pg_wal{value="slots_max"}`        | `NaN`                                                                          | The slot bound is **UNOBSERVED**. |
| `cnpg_collector_pg_wal{value="max"}`              | `64` on every observed instance                                                 | The value is the WAL SEGMENT count limit, and NOT a byte quantity. Reading it as a byte quantity produces an impossible ratio (M1-F02). |
| `cnpg_pg_replication_slots_pg_wal_lsn_diff`       | **negative** (`-160`) on a healthy slot, positive (`3.79e+10`) on a retained one | The metric is a SIGNED difference. A negative value means the slot is AHEAD of the reader, and it is **NOT** a retention. |
| `cnpg_pg_replication_slots_active`                | `1` for an active slot, `0` for an inactive one                                  | The activity is the DIRECT evidence that a slot is not being consumed. |
| `cnpg_pg_replication_streaming_replicas`          | `2` on a healthy primary, `0` when the primary is down                            | The counter reports the streaming replicas of the reporter, and NOT the health of the reporter. |
| `cnpg_pg_replication_lag`                         | a bare gauge, `0` on every observed instance                                     | The replica lag is a dimension that is SEPARATE from the slot retention, and it can be `0` while tens of gigabytes are retained. |
| `cnpg_pg_settings_setting{name="max_slot_wal_keep_size"}` | `-1`                                                                    | The operator does NOT bound the slot retention. The retention grows until the volume is full. |
| `spec.replicationSlots.highAvailability.enabled`  | `true`                                                                          | The managed slot prefix is only meaningful when the high availability slots are ENABLED. A disabled high availability manages NO slot, and the prefix names a relationship that does not exist (B-R15). |
| `spec.replicationSlots.highAvailability.slotPrefix` | `_cnpg_`                                                                     | The managed slot prefix is the OBSERVED prefix, and it is authoritative for the managed slot relationship (B-R14). |
| The primary Lease                                 | **absent** in the observed namespace                                             | The primary is established by the instance role label and by `status.currentPrimary`, and NOT by a Lease. An absent Lease is `esMissing`, never an observed lease holder. |

The three WAL conditions are therefore DISTINCT on this family, and the
live evidence of the first reconnaissance established exactly ONE of
them: the replication slot retained 37.9 GB for a replica whose primary
could not start, while the archiving had completed 2260 segments with
**zero** awaiting archival. The archive offloading was NOT failing.

## Sources of verification

| Source                                                     | What it established                                     |
| ---------------------------------------------------------- | ------------------------------------------------------- |
| CNPG 1.27 release notes                                    | Quorum failover, primary isolation, `PhaseFailurePlugin` |
| CNPG 1.28 release notes                                    | `alpha.cnpg.io/unrecoverable`, fencing fixes            |
| CNPG 1.29 release notes                                    | Metrics exporter role, `unrecoverable` refinements       |
| CNPG 1.30 release notes                                    | The primary Lease, `DatabaseRole`, lease-based failover |
| CNPG 1.31.0-rc1 release notes                              | Native divergence detection, init-container bootstrap   |
| CNPG 1.29 labels and annotations                           | The exact label and annotation keys                     |
| CNPG 1.29 monitoring                                        | The metric names, labels, endpoint and permissions      |
| CNPG 1.30 replication                                       | The replication slot model                              |
| CNPG 1.31 fencing                                           | The fencing semantics                                   |
| `api/v1/cluster_types.go` at the release tags              | The exact `status.phase` strings                        |
| PostgreSQL 18 `pg_replication_slots`                       | The slot states and the WAL retention semantics         |
| PostgreSQL 18 monitoring statistics                        | The archiver and replication statistics                 |

## Compatibility matrix

| Capability                         | 1.27   | 1.28   | 1.29   | 1.30   | 1.31 RC |
| ---------------------------------- | ------ | ------ | ------ | ------ | ------- |
| CNPG Cluster status interpretation | Verify | Verify | Verify | Verify | Verify  |
| Instance ownership                 | Verify | Verify | Verify | Verify | Verify  |
| Bootstrap lifecycle                | Verify | Verify | Verify | Verify | **Differs** |
| Primary identification             | Verify | Verify | Verify | Verify | Verify  |
| Primary Lease                      | Absent | Absent | Absent | Verify | Verify  |
| Replica rebuild annotation         | Absent | Verify | Verify | Verify | Verify  |
| Divergence reporting               | Absent | Absent | Absent | Absent | Verify  |
| Metrics compatibility              | Partial| Partial| Verify | Verify | Verify  |

"Verify" means the behaviour was confirmed against the upstream source for
that release family and is implemented in EAW. "Differs" means the behaviour
changed and EAW handles both variants. "Partial" means the capability exists
but not in the form EAW relies on.

### Documented, observed and qualified versions

Three different notions of version must not be confused:

| Notion              | Meaning                                                  |
| ------------------- | -------------------------------------------------------- |
| **Documented**      | The version family EAW has read in the upstream sources. |
| **Observed**        | The version the operator reports through the `cnpg.io/operatorVersion` annotation. |
| **Qualified**       | The version against which the offline fixtures were verified. |

The compatibility model in `src/eaw/domain/compatibility.nim` is
**version aware**: it selects a runtime contract from the observed operator
version. An unknown or unparsable operator version yields `csUnknown` for
every capability. EAW may then still observe conservatively, but it never
claims that a capability is present, and it never claims compatibility.

### Patch-level notes

* 1.28.2 changed the `unrecoverable` annotation so that it is honoured on
  **pending and terminating** instances, not only on Running ones. EAW must
  not treat a pending instance as automatically safe to rebuild.
* 1.28.3 refined the annotation so that it also works on Pods that have not
  reached the Ready state.
* 1.30.0 introduced the primary Lease. 1.30.1 gated PostgreSQL startup on
  actually holding the Lease.
* 1.31.0-rc1 changed the bootstrap lifecycle and the divergence handling.

## R1 — Replica recreation

The operator's supported mechanism is the annotation:

```yaml
metadata:
  annotations:
    alpha.cnpg.io/unrecoverable: "true"
```

Applied to an **instance Pod**, it instructs the operator to delete the Pod
and all its associated PVCs. The instance is then recreated according to the
configured join strategy.

### Behaviour confirmed from the upstream sources

* The annotation is honoured **regardless of the instance state**: a Pending
  Pod, a Running but not Ready Pod and a Terminating Pod are all affected.
* When a Terminating Pod has passed its deletion deadline, the operator
  force removes it so that its PVCs can be deleted and the instance
  recreated.
* The annotation **can only be used on instances that are neither the current
  primary nor the designated target primary**. Those stay excluded even
  when marked unrecoverable.
* Force removing a Pod on an **unreachable node** does not stop any process
  that might still be running there, and whether the underlying volumes are
  detached depends on the storage driver. This is acceptable for the
  annotation, whose contract already forfeits the instance's data.

### Consequences for EAW

* Availability of the annotation is **not** the same as production
  qualification. The destructive semantics require the full safety contract
  in `docs/safety-contract.md` to be satisfied first.
* The primary and target-primary exclusions are a **floor**, not a
  substitute for EAW's own role determination. EAW must not attempt to
  identify the primary by asking the operator to reject the action.
* Deletion ordering, reconciliation-disabled states (`cnpg.io/reconciliationLoop: disabled`),
  unreachable nodes, pending instances and concurrent failovers are all
  scenarios in which the annotation's effect differs from its intent.

### Version availability

The annotation was introduced in **1.28.0**. It does not exist in 1.27.

## R2 — Native divergence detection

CNPG **1.31.0-rc1** introduces native detection and fencing of diverged
replicas.

### What the operator does

* A diverged replica is detected when it replayed WAL past the point where
  the current primary's timeline forked away from its own.
* It is reported in the new `status.divergedInstances` field, in the
  `ReplicasHealthy` condition, in a `ReplicaDiverged` event and in the
  `cnpg_collector_replicas_diverged` metric.
* The operator then **fences** the instance and **drops its replication
  slot** on the primary.
* The instance stays fenced until its PVC is replaced.
* A diverged instance is excluded from the read services, the election and
  the failover quorum.
* Replica clusters do not report or fence diverged instances.

### The `divergedInstances` structure

```json
"divergedInstances": {
  "elephant-2": {
    "timeLineID": 2,
    "primaryTimeLineID": 3,
    "forkLSN": "0/3000000",
    "replayLSN": "0/4000000",
    "detectedAt": "2026-11-28T09:00:00Z",
    "parked": false,
    "pvcUID": "..."
  }
}
```

The details are those of the **first report** and are not updated
afterwards. The entry is removed when the instance stops reporting a
divergence or, once parked, when its PGDATA PVC is replaced or removed.

### Consequences for EAW

* EAW must **not** duplicate the detection. The operator already detects
  divergence, fences the instance and drops the slot.
* The operator's divergence containment is **not** the same thing as
  administrative fencing. Containment is the operator's own response to a
  detected divergence; administrative fencing is the `cnpg.io/fencedInstances`
  annotation that a human sets. EAW reports both, and it never interprets
  the operator's containment as a permanent prohibition on a rebuild.
* EAW's job is to **observe and report** the divergence, and to notice that
  the instance is fenced and excluded from the quorum.
* A future EAW remediation must not attempt to rebuild a diverged instance
  while the operator's own fencing is still in place. The operator's
  documented path is `kubectl cnpg destroy CLUSTER INSTANCE`, which replaces
  the PVC and releases the fence.
* `ReplicasHealthy=False` with the reason `ReplicasDiverged` is a reliable
  signal that the operator has already classified the instance.

## R3 — Bootstrap lifecycle

CNPG **1.31.0-rc1** replaces the traditional instance bootstrap Jobs with
**init containers**.

* New primary and replica instances (`initdb`, `recovery`, `pg_basebackup`,
  `join` and snapshot restore) are bootstrapped by an init container of the
  instance Pod.
* The operator no longer creates a separate Job, with its own Pod, for every
  new instance, and no longer waits for it to complete.
* A stuck bootstrap is reported in the Cluster status with the phase
  `Cluster is unrecoverable and needs manual intervention`.
* A replica that resumes a stalled bootstrap reports the phase
  `Creating a new replica`, with an event.
* Tooling that watches the bootstrap Jobs must be updated.

### The concrete 1.31 representation

The CNPG 1.31 bootstrap is represented by two independent facts:

| Fact                        | Kind      | Meaning                                   |
| --------------------------- | --------- | ----------------------------------------- |
| `cnpg.io/bootstrapPending`  | annotation | `"true"` while the bootstrap has not completed |
| `bootstrap-instance`        | init container | The container that performs the bootstrap |

The annotation is **removed** once the bootstrap succeeds. The init container
**remains in the Pod specification for the whole lifetime of the Pod**, so its
mere presence is never evidence of an active bootstrap. Only its execution
state is.

### Consequences for EAW

**The absence of a bootstrap Job is not evidence that no bootstrap is
occurring.** EAW detects a bootstrap from either of two independent
signals:

1. an **active** bootstrap Job with a `cnpg.io/jobRole` of `initdb`, `join`,
   `pg_basebackup` or `recovery` (CNPG up to 1.30); or
2. the documented `bootstrap-instance` init container of the instance Pod,
   while it is actually running or waiting, or while the
   `cnpg.io/bootstrapPending` annotation is `"true"` (CNPG 1.31+).

The classification is deliberately conservative:

| Observed evidence                             | Classification    |
| --------------------------------------------- | ----------------- |
| Active bootstrap Job                          | Bootstrapping     |
| Successfully completed Job                    | Not bootstrapping |
| Failed Job                                    | Bootstrap failure |
| Pending `bootstrap-instance`                  | Bootstrapping     |
| Running `bootstrap-instance`                  | Bootstrapping     |
| Successfully completed `bootstrap-instance`   | Not bootstrapping |
| Conflicting bootstrap evidence                | Unknown           |
| Bootstrap status unavailable                  | Unknown           |

A bootstrap Job stays a Job in the domain model. It is never fabricated into
an instance Pod, because that would give the Job an ambiguous identity.

The fixture `tests/fixtures/bootstrapping-job` and
`tests/fixtures/bootstrapping-init` exercise the two paths separately.

## R4 — WAL causality

The following distinctions are the foundation of the future WAL telemetry
model. They are recorded here because they constrain the design of M1.

| Observation                         | Possible interpretation                    |
| ----------------------------------- | ------------------------------------------ |
| Increasing archived WAL             | Archiving operational                      |
| Increasing archive `.ready` backlog | Potential archival bottleneck              |
| Increasing retained slot WAL        | Replication retention pressure             |
| Inactive physical slot              | Disconnected or archive-recovering replica |
| Invalidated physical slot           | Streaming recovery impaired                |
| Stalled replay LSN                  | Possible replica failure                   |
| Advancing replay LSN                | Replica making progress                    |

### Why an inactive slot does not prove a rebuild

PostgreSQL supports standby recovery using archived WAL. A standby that is
recovering from the archive has no WAL receiver, and its replication slot
stays inactive. That is a healthy state, not a fault.

CloudNativePG makes this explicit. After a standby has been restoring WAL
files from the archive for 30 seconds, the instance manager makes
`restore_command` fail on purpose, so that PostgreSQL tries streaming
replication. The failures are expected and appear in the logs. This applies
to the designated primary of a replica cluster as well.

The observation interval doubles up to five minutes, and the behaviour never
happens outside standby mode or while a promotion is pending.

**Therefore:** an inactive physical slot is not, on its own, a
rebuild authorization. The WAL causality model must distinguish a replica
that is archive-recovering from one that is disconnected and stalled.

### The disk exhaustion risk

PostgreSQL explicitly warns that replication slots can exhaust the disk
allocated to WAL. When slots are enabled, `max_slot_wal_keep_size` defaults
to `-1`, meaning that a slot may retain an **unlimited** amount of WAL.
CloudNativePG recommends setting it explicitly.

The `pg_replication_slots` view provides the fields EAW will need:

| Column            | Use                                                |
| ----------------- | -------------------------------------------------- |
| `active`          | Whether the slot is currently being streamed        |
| `active_pid`      | The streaming session                               |
| `restart_lsn`     | The oldest WAL the slot still requires              |
| `wal_status`      | `reserved`, `extended`, `unreserved` or `lost`      |
| `safe_wal_size`   | How much WAL may be written before the slot is lost |
| `inactive_since`  | When the slot became inactive                       |
| `invalidation_reason` | Why the slot was invalidated                     |

`wal_status = lost` means the slot is no longer usable. `safe_wal_size` is
`NULL` for a lost slot and for `max_slot_wal_keep_size = -1`.

### The quantities EAW must not conflate

`safe_wal_size` is **not** the retained WAL size and it is **not** the number
of bytes that occupy the disk. It is the remaining WAL safety budget: the
amount of additional WAL that may be generated before the slot risks being
lost. The relevant LSN distances are:

```
slot retention distance = LSN_current - LSN_restart
replica replay lag      = LSN_current - LSN_replay
```

**These distances ARE byte counts.** PostgreSQL defines `pg_wal_lsn_diff` as
the number of bytes between two WAL locations. The distinction EAW must
make is therefore NOT "LSN versus bytes"; it is **logical WAL byte distance**
versus **physical disk occupancy**:

| Quantity                | Unit  | Meaning                                                     |
| ----------------------- | ----- | ----------------------------------------------------------- |
| Slot retention distance | Bytes | Logical distance from the restart LSN to the current WAL position |
| Replay lag              | Bytes | Logical distance from the replay LSN to the reference WAL position |
| `safe_wal_size`         | Bytes | Remaining WAL generation budget before a potential slot loss |
| Physical WAL occupancy  | Bytes | The actual or measured filesystem consumption                |

The first three are computed from LSN arithmetic and are byte counts by
definition. The fourth is a *measurement* of the filesystem: it is not
derivable from an LSN distance, because the WAL directory also holds
segments that no slot requires, and because segment recycling makes the
disk footprint lag behind the logical distance.

EAW reports the logical distances as bytes, and it reports the physical
occupancy only when it has actually measured it. It never presents an LSN
distance as a disk measurement (R13).


CNPG already documents default replication-slot metrics that carry the lag
from the primary. The exact SQL expressions behind those metrics must be
inspected at the relevant release tags before EAW concludes that a custom
metric is necessary. M1 does not collect PostgreSQL telemetry, so no metric
is scraped yet.

### Plugin-based backup systems

CNPG documents that some native backup status fields and metrics stop being
updated once a cluster migrates to a plugin-based backup system such as
Barman Cloud. EAW must not interpret such a stale value as current
recoverability evidence. The authoritative backup and archival observations
are the plugin's own, and EAW must report them as unavailable until M1
collects them explicitly.

## The CNPG labels and annotations EAW relies on

### Labels

| Key                        | Meaning                                             |
| -------------------------- | --------------------------------------------------- |
| `cnpg.io/cluster`          | The owning Cluster name                             |
| `cnpg.io/instanceName`     | The PostgreSQL instance name                        |
| `cnpg.io/instanceRole`     | `primary`, `replica` or `unhealthy`                 |
| `cnpg.io/podRole`          | `instance` or `pooler`                              |
| `cnpg.io/pvcRole`          | `PG_DATA` or `PG_WAL`                               |
| `cnpg.io/jobRole`          | `initdb`, `join`, `import`, ...                     |
| `role`                     | Deprecated, superseded by `cnpg.io/instanceRole`     |

### Annotations

| Key                              | Meaning                                          |
| -------------------------------- | ------------------------------------------------ |
| `cnpg.io/operatorVersion`        | The operator version that manages the cluster    |
| `cnpg.io/hibernation`            | `on` or `off`; the declarative hibernation switch |
| `cnpg.io/fencedInstances`         | A JSON list of instance names, or `["*"]`        |
| `alpha.cnpg.io/unrecoverable`     | `"true"`; requests the destructive replacement    |

The `cnpg.io/instanceRole` value `unhealthy` is transient: the operator sets
it on the old primary during a failover or a switchover and clears it
automatically once the transition completes.

## The operator status phases EAW recognises

From `api/v1/cluster_types.go` on the release branches:

| Constant                  | Exact string                                                                 |
| ------------------------- | --------------------------------------------------------------------------- |
| `PhaseHealthy`            | `Cluster in healthy state`                                                    |
| `PhaseSwitchover`         | `Switchover in progress`                                                      |
| `PhaseFailOver`           | `Failing over`                                                                |
| `PhaseFirstPrimary`       | `Setting up primary`                                                          |
| `PhaseCreatingReplica`    | `Creating a new replica`                                                      |
| `PhaseUpgrade`            | `Upgrading cluster`                                                           |
| `PhaseMajorUpgrade`       | `Upgrading Postgres major version`                                            |
| `PhaseUpgradeDelayed`     | `Cluster upgrade delayed`                                                     |
| `PhaseWaitingForUser`     | `Waiting for user action`                                                     |
| `PhaseInplacePrimaryRestart` | `Primary instance is being restarted in-place`                             |
| `PhaseInplaceDeletePrimaryRestart` | `Primary instance is being restarted without a switchover`        |
| `PhaseUnknownPlugin`      | `Cluster cannot proceed to reconciliation due to an unknown plugin being required` |
| `PhaseFailurePlugin`      | `Cluster cannot proceed to reconciliation due to an error while interacting with plugins` |
| `PhaseImageCatalogError`  | `Cluster has incomplete or invalid image catalog`                             |
| `PhaseUnrecoverable`      | `Cluster is unrecoverable and needs manual intervention`                      |
| `PhaseWaitingForInstancesToBeActive` | `Waiting for the instances to become active`                          |
| `PhaseOnlineUpgrading`    | `Online upgrade in progress`                                                  |
| `PhaseApplyingConfiguration` | `Applying configuration`                                                   |
| `PhaseReplicaClusterPromotion` | `Promoting to primary cluster`                                           |
| `PhaseCannotCreateClusterObjects` | `Unable to create required cluster objects`                            |
| `PhaseDefinitionInvalid`  | `Invalid cluster definition`                                                  |

An unrecognised phase is never treated as healthy. EAW yields `UNKNOWN`.

## The instance status roll-up

`status.instancesStatus` maps an instance status onto the list of instance
names. The status values are `healthy`, `replicating` and `failed`.

## The primary Lease

CNPG 1.30.0 introduced a Kubernetes Lease named after the cluster that acts
as a **promotion mutex**. The instance manager must hold the lease before
acting as the primary, and releases it on a clean shutdown so that a
replica can promote without waiting for the full TTL. The timings are
configured through `.spec.primaryLease`.

The Lease is a promotion gate, **not** a fence. Primary isolation remains
responsible for fencing.

The Lease also carries the `cnpg.io/position` annotation, which holds the
LSN, the timeline, the instance state and the Pod. A switchover waits until
the new primary has all the data the previous primary published there.

EAW observes the Lease as a supporting authority signal. It does not treat
the Lease holder as the primary on its own: the operator's own
`status.currentPrimary` is the authoritative source for the role.

## The fencing semantics

The `cnpg.io/fencedInstances` annotation holds a JSON list of instance names.
A list containing the single element `*` fences the whole cluster. An empty
list is treated as if the annotation were absent.

When an instance is fenced:

* the postmaster is guaranteed to be shut down while the Pod keeps running;
* the Pod is not marked as Ready;
* the configuration files and certificates are still reconciled;
* metrics are not collected, except `cnpg_collector_fencing_on`, which is
  set to 1.

Fencing a primary shuts its postmaster down but performs **no** failover.
Lifting the fence restarts it without a failover. The documentation advises
fencing a primary only if strictly required.

If the operator fenced a replica because it diverged, it fences it again
after the fence is lifted. The replica only returns by being rebuilt.

## The metrics EAW will use in M1

The instance manager exposes a Prometheus endpoint on port **9187**, named
`metrics`. The operator exposes its own metrics on port 8080.

The predefined instance metrics that matter for the WAL causality model:

| Metric                                | Purpose                                    |
| ------------------------------------- | ------------------------------------------ |
| `cnpg_collector_pg_wal{value="count"}` | The number of WAL segments in `pg_wal`    |
| `cnpg_collector_pg_wal{value="size"}`  | The total size of the WAL segments       |
| `cnpg_collector_pg_wal{value="volume_size"}` | The size of the WAL volume            |
| `cnpg_collector_pg_wal{value="volume_max"}` | The maximum size of the WAL volume   |
| `cnpg_collector_pg_wal{value="keep"}`   | The `wal_keep_size` configuration       |
| `cnpg_collector_pg_wal{value="min"}`    | The `min_wal_size` configuration        |
| `cnpg_collector_pg_wal{value="max"}`    | The `max_wal_size` configuration        |
| `cnpg_collector_pg_wal_archive_status{value="ready"}` | The `.ready` backlog              |
| `cnpg_collector_pg_wal_archive_status{value="done"}`  | The `.done` count                 |
| `cnpg_collector_sync_replicas{value="expected"}` | The requested synchronous replicas |
| `cnpg_collector_sync_replicas{value="observed"}` | The observed synchronous replicas |
| `cnpg_collector_fencing_on`            | 1 when the instance is fenced              |
| `cnpg_collector_manual_switchover_required` | 1 when a manual switchover is required |
| `cnpg_collector_last_failed_backup_timestamp` | The last failed backup            |
| `cnpg_collector_last_available_backup_timestamp` | The last available backup       |
| `cnpg_collector_first_recoverability_point` | The first point of recoverability       |
| `cnpg_collector_nodes_used`            | The number of distinct nodes                |
| `cnpg_collector_up`                    | 1 when PostgreSQL is up                    |

From 1.31.0-rc1:

| Metric                                  | Purpose                                    |
| --------------------------------------- | ------------------------------------------ |
| `cnpg_collector_replicas_diverged`      | The number of diverged instances            |

The `pg_replication_slots` metric is provided by the default monitoring
configuration with the slot name, the type, whether the slot is active and
the lag from the primary.

### The security model

The exporter runs as the `cnpg_metrics_exporter` role, a member of
`pg_monitor` only. It connects over the pod-local Unix socket with peer
authentication, and `session_user` is never a superuser, so the monitoring
session cannot escalate via `RESET ROLE` or `RESET SESSION AUTHORIZATION`.

The exporter role is created on the primary and propagates to the standbys
through streaming replication.

The metrics outputs are **cached for thirty seconds** by default, so a
scrape is not a fresh reading. The cache is itself observable through the
`cache_hits`, `cache_misses` and `last_update_timestamp` metrics.

TLS on the metrics port is opt-in through `.spec.monitoring.tls.enabled`.
When it is enabled, the `serverName` must match the certificate, which for
the default certificate is `<cluster-name>-rw`.

### Custom queries

A custom query is a user-defined metric. It runs in a transaction whose
`search_path` is pinned to `pg_catalog, public, pg_temp`, and the role may
only read what `pg_monitor` exposes unless additional grants are given.

The documented `pg_replication` example query is the natural starting point
for the M1 telemetry:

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

## The telemetry acquisition decision

Three acquisition mechanisms were evaluated.

| Approach                    | Advantages                                   | Disadvantages                           |
| --------------------------- | -------------------------------------------- | --------------------------------------- |
| Direct CNPG exporter scrape | Minimal additional infrastructure            | Pod reachability and endpoint security  |
| Prometheus-compatible API   | Historical observations, existing monitoring | Dependency on monitoring infrastructure |
| Direct PostgreSQL SQL       | Precise and extensible telemetry             | Credentials, privileges and connections |

**Decision: support the direct CNPG metrics scrape first, for standalone
operation. A Prometheus-compatible API is the optional second step, for
historical evidence.**

The reasons:

* The direct scrape needs no additional infrastructure, so EAW can be
  qualified in a lab with nothing but a CNPG installation. The exporter
  already runs on every instance Pod.
* The exporter needs no database credentials. The `cnpg_metrics_exporter`
  role is a `pg_monitor` member, so EAW never holds a superuser password.
* A Prometheus-compatible API is valuable precisely because it carries the
  **history** that EAW needs for a staleness judgement, but it makes EAW
  depend on a monitoring stack being present.
* Direct SQL is the most precise, but it requires credentials, privileges
  and a connection path, and a credential in a diagnostic tool is a
  liability.

**Three competing production telemetry adapters will not be built.** M1
implements the direct CNPG scrape. The Prometheus-compatible API is a
separate, later decision.

## What M0 does not yet observe

M0 observes the Kubernetes topology only. The replication and archive
health are reported as `unknown`, and the overall verdict for a healthy
topology is `investigation_required` rather than `healthy`. This is
deliberate: EAW does not report a healthy PostgreSQL cluster on the strength
of Ready Pods alone.

## Open questions for the next ACT

* The exact operator version deployed in the target infrastructure is still
  unverified. The matrix above must be confirmed against the deployed
  version before any mutation is qualified.
* The reachability of the metrics endpoint from the EAW process is
  unverified. A pod-local scrape usually requires a port forward or an
  in-cluster deployment, which affects the deployment design of M1.
* The `pg_replication_slots` metric is provided by the **default monitoring
  configuration**. A cluster that disables the default queries would not
  expose it, and the fallback would be a custom query.
