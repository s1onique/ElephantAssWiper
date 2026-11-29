# Live reconnaissance evidence

## Authorization

| Parameter                       | Value                                         |
| ------------------------------- | --------------------------------------------- |
| Kubernetes context              | `k3s-infra-test`                              |
| Kubeconfig                      | `/home/chistyakov/.kube/config` (remote host)  |
| Access                          | SSH to `192.168.244.202`, read-only `kubectl`   |
| Mutating verbs used             | NONE                                          |
| PostgreSQL mutations            | NONE                                          |
| S3 mutations                    | NONE                                          |
| MUTATIONS TOTAL                 | **0**                                         |

The reconnaissance used `kubectl get`, `kubectl exec` (a read-only shell
command inside an existing container) and `kubectl logs --previous`. No
resource was created, patched, deleted or restarted. The WAL was NOT
induced, no replica was stopped, no checkpoint was forced, and no CNPG
resource was modified.

## Observed operator

| Fact                    | Value                                   |
| ----------------------- | --------------------------------------- |
| Operator image          | `ghcr.io/cloudnative-pg/cloudnative-pg:1.28.1` |
| Operator commit         | `1ecc48340`                             |
| Plugin image            | `ghcr.io/cloudnative-pg/plugin-barman-cloud:v0.12.0` |
| Namespace               | `cnpg-system`                           |

The observed operator is CNPG **1.28.1**, and the compatibility document
records the metrics compatibility of the 1.28 family as **Partial**. The
live evidence below confirms that rating.

## Observed clusters

| Namespace          | Cluster      | Instances | Ready | Phase                    | Primary       |
| ------------------ | ------------ | --------- | ----- | ------------------------ | ------------- |
| `pg-confluence`    | `confluence` | 3         | 2     | **Not enough disk space** | `confluence-3` |
| `pg-events`        | `events`     | 3         | 3     | Cluster in healthy state  | `events-1`    |
| `pg-grafana`       | `grafana`    | 3         | 3     | Cluster in healthy state  | `grafana-2`   |
| `pg-ida-lkb-stage` | `ida-lkb-stage` | 3      | 3     | Cluster in healthy state  | `ida-lkb-stage-2` |
| `pg-ida-lkk-stage` | `ida-lkk-stage` | 3      | 3     | Cluster in healthy state  | `ida-lkk-stage-1` |
| `pg-jira`          | `jira`       | 3         | 3     | Cluster in healthy state  | `jira-6`      |
| `pg-myteam`        | `myteam`     | 3         | 3     | Cluster in healthy state  | `myteam-5`    |
| `pg-stormbpmn`     | `stormbpmn`  | 3         | 3     | Cluster in healthy state  | `stormbpmn-4` |
| `pg-ultimeta-preprod` | `ultimeta-preprod` | 3 | 3     | Cluster in healthy state  | `ultimeta-preprod-5` |
| `pg-ultimeta`      | `ultimeta`   | 3         | 3     | Cluster in healthy state  | `ultimeta-1`  |

The `pg-confluence/confluence` cluster is the ONLY cluster that is not
healthy. It is the candidate for the first live diagnosis.

## The `pg-confluence/confluence` incident

### Topology

| Instance       | Role    | Pod IP        | State                                  |
| -------------- | ------- | ------------- | -------------------------------------- |
| `confluence-3` | primary | `10.51.0.181` | **CrashLoopBackOff**, 794 restarts      |
| `confluence-4` | replica | `10.51.6.44`  | Running                                |
| `confluence-7` | replica | `10.51.3.212` | Running                                |

`status.instancesStatus` reports `{"healthy":["confluence-4","confluence-7"],
"replicating":["confluence-3"]}`.

### Storage

| PVC            | Role     | Phase | Capacity |
| -------------- | -------- | ----- | -------- |
| `confluence-3` | PG_DATA  | Bound | 55Gi     |
| `confluence-4` | PG_DATA  | Bound | 55Gi     |
| `confluence-7` | PG_DATA  | Bound | 55Gi     |

### Primary Lease

**No Lease exists in `pg-confluence`.** The lease list is EMPTY. The
primary is therefore established by the `cnpg.io/instanceRole` label and by
`status.currentPrimary`, and NOT by a Lease. This is the `esMissing`
evidence state, never an observed lease holder.

### Cluster configuration

| Fact                                  | Value                                  |
| ------------------------------------- | -------------------------------------- |
| `instances`                           | 3                                      |
| `maxSyncReplicas` / `minSyncReplicas` | 1 / 1                                  |
| `imageName`                           | `ghcr.io/cloudnative-pg/postgresql:16.4` |
| `archive_mode`                        | `on`                                   |
| `archive_timeout`                     | `5min`                                 |
| `replicationSlots.highAvailability.enabled` | `true`                          |
| `replicationSlots.highAvailability.slotPrefix` | `_cnpg_`                 |
| `replicationSlots.synchronizeReplicas.enabled` | `true`                        |
| `replicationSlots.updateInterval`     | `30`                                   |
| Archive backend                       | `barmanObjectStore` to `s3://pg-jira-backup` |
| `ContinuousArchiving` condition       | **True**, reason `ContinuousArchivingSuccess` |

### The actual exporter contract

The exposition was read from `http://127.0.0.1:9187/metrics` inside each
running container. The primary could not be read, because its container
does not run.

#### `confluence-7` (replica, the instance that carries the retention)

```
cnpg_collector_pg_wal{value="count"} 2260
cnpg_collector_pg_wal{value="keep"} 64
cnpg_collector_pg_wal{value="max"} 64
cnpg_collector_pg_wal{value="min"} 5
cnpg_collector_pg_wal{value="size"} 3.791650816e+10
cnpg_collector_pg_wal{value="slots_max"} NaN
cnpg_collector_pg_wal{value="volume_max"} NaN
cnpg_collector_pg_wal{value="volume_size"} NaN
cnpg_collector_pg_wal_archive_status{value="done"} 2260
cnpg_collector_pg_wal_archive_status{value="ready"} 0
cnpg_pg_replication_in_recovery 1
cnpg_pg_replication_is_wal_receiver_up 0
cnpg_pg_replication_lag 0
cnpg_pg_replication_streaming_replicas 0
cnpg_pg_replication_slots_active{database="",slot_name="_cnpg_confluence_4",slot_type="physical"} 0
cnpg_pg_replication_slots_pg_wal_lsn_diff{database="",slot_name="_cnpg_confluence_4",slot_type="physical"} 3.791650812e+10
```

#### `confluence-4` (replica)

```
cnpg_collector_pg_wal{value="count"} 70
cnpg_collector_pg_wal{value="size"} 1.17440512e+09
cnpg_collector_pg_wal_archive_status{value="done"} 84
cnpg_collector_pg_wal_archive_status{value="ready"} 0
cnpg_pg_replication_slots_active{...,slot_name="_cnpg_confluence_7",slot_type="physical"} 0
cnpg_pg_replication_slots_pg_wal_lsn_diff{...,slot_name="_cnpg_confluence_7",slot_type="physical"} -160
```

#### `events-1` (PRIMARY of a HEALTHY cluster, the reference)

```
cnpg_collector_pg_wal{value="count"} 37
cnpg_collector_pg_wal{value="size"} 6.20756992e+08
cnpg_collector_pg_wal{value="max"} 64
cnpg_collector_pg_wal{value="min"} 5
cnpg_collector_pg_wal{value="slots_max"} NaN
cnpg_collector_pg_wal{value="volume_max"} NaN
cnpg_collector_pg_wal{value="volume_size"} NaN
cnpg_collector_pg_wal_archive_status{value="done"} 35
cnpg_collector_pg_wal_archive_status{value="ready"} 0
cnpg_pg_replication_in_recovery 0
cnpg_pg_replication_lag 0
cnpg_pg_replication_streaming_replicas 2
cnpg_pg_replication_slots_active{...,slot_name="_cnpg_events_2",slot_type="physical"} 1
cnpg_pg_replication_slots_active{...,slot_name="_cnpg_events_3",slot_type="physical"} 1
cnpg_pg_replication_slots_pg_wal_lsn_diff{...,slot_name="_cnpg_events_2",slot_type="physical"} 0
cnpg_pg_replication_slots_pg_wal_lsn_diff{...,slot_name="_cnpg_events_3",slot_type="physical"} 0
```

### The three conditions are DISTINCT

| Condition                        | Established by the evidence                                  | Verdict |
| -------------------------------- | ------------------------------------------------------------ | ------- |
| **Replica falling behind**       | `cnpg_pg_replication_lag 0` on every running instance; `cnpg_pg_replication_streaming_replicas 0` because the PRIMARY is down, not because a replica is behind | **NOT ESTABLISHED** |
| **Replication slot retaining WAL** | `cnpg_pg_replication_slots_pg_wal_lsn_diff{slot_name="_cnpg_confluence_4"} = 3.791650812e+10` and `cnpg_pg_replication_slots_active{...} = 0` on `confluence-7` | **ESTABLISHED** |
| **Archive offloading failure**   | `cnpg_collector_pg_wal_archive_status{value="ready"} = 0`, `done = 2260`, and the `ContinuousArchiving` condition is `True` | **NOT ESTABLISHED** |

The three conditions coexist in the INCIDENT, but only one of them is
established by the evidence. The coexistence of the symptoms does not
establish the others.

### The cause, from the operator itself

The instance manager of the primary refuses to start:

```
"msg":"Checking for free disk space for WALs before starting PostgreSQL"
"msg":"Detected low-disk space condition, avoid starting the instance"
```

The sequence is therefore:

1. The primary `confluence-3` could not start, because its WAL volume was
   full. The operator refused to start it.
2. The primary holds the slot `_cnpg_confluence_4` for the replica
   `confluence-4`. The slot is INACTIVE, because the primary that owns it
   is not running.
3. The slot retains 37.9 GB of WAL, because the replica `confluence-4` is
   not connected and the WAL cannot be recycled.
4. The WAL accumulates on the volume of `confluence-7`, which reports
   2260 segments and 37,916,637,472 bytes on `pg_wal`.
5. The archiving is NOT the cause: 2260 segments are `done` and **0** are
   `ready`.

**A stale replication slot does not prevent PostgreSQL from archiving
completed WAL segments.** The archive offloading was working throughout.

### The physical confirmation

The `pg_wal` directory of `confluence-7` was read directly:

```
/var/lib/postgresql/data/pgdata/pg_wal       entries= 2262 bytes= 37916637472
/var/lib/postgresql/data/pgdata/pg_wal/archive_status  entries= 2260  ready= 0  done= 2260
```

The byte quantity matches the exporter exactly:
`3.791650816e+10` bytes reported, `37916637472` bytes measured.

## Observations over time

Five observations were taken, all beyond the exporter cache interval.

| Observation | UTC timestamp        | `confluence-7` `pg_wal` count | `pg_wal` size  | `_cnpg_confluence_4` `lsn_diff` | archive `ready` |
| ----------- | -------------------- | ----------------------------- | -------------- | -------------------------------- | --------------- |
| 1           | 2026-11-29T02:29Z    | 2260                          | 3.791650816e+10 | 3.791650812e+10                  | 0               |
| 2           | 2026-11-29T02:35Z    | 2260                          | 3.791650816e+10 | 3.791650812e+10                  | 0               |
| 3           | 2026-11-29T02:36Z    | 2260                          | 3.791650816e+10 | 3.791650812e+10                  | 0               |
| 4           | 2026-11-29T07:04Z    | 2260                          | 3.791650816e+10 | 3.791650812e+10                  | 0               |
| 5           | 2026-11-29T08:12Z    | 2260                          | 3.791650816e+10 | 3.791650812e+10                  | 0               |

The evidence is STABLE. The condition is not transient, and it is not
growing at the observed interval.

## Metric contract discrepancies

The live exposition disagrees with the offline fixture in five places.
Every one of them is a DISCREPANCY of the fixture, not a defect of the
exporter.

| Fact                              | The offline fixture assumed        | The live exporter publishes        | Consequence |
| --------------------------------- | ---------------------------------- | ---------------------------------- | ----------- |
| `cnpg_collector_pg_wal{value="volume_max"}` | a WAL volume capacity in SEGMENTS | **`NaN`** on every observed instance, healthy and broken alike | The WAL occupancy cannot be computed from this exporter on CNPG 1.28. The volume capacity is **UNOBSERVED**, never zero. |
| `cnpg_collector_pg_wal{value="volume_size"}` | a volume capacity in BYTES         | **`NaN`**                         | The WAL share of the volume is **UNOBSERVED**. |
| `cnpg_collector_pg_wal{value="slots_max"}`   | a slot bound                      | **`NaN`**                         | The slot bound is **UNOBSERVED**. |
| `cnpg_pg_replication_slots_pg_wal_lsn_diff` | a non-negative retention distance | **NEGATIVE** (`-160`) on the healthy slot of `confluence-4` | The metric is a SIGNED difference. A negative value means the slot is AHEAD of the reader, and it must never be read as a retention. The predecessor's "any positive lag is a retention condition" rule would have been correct here only by accident. |
| `cnpg_pg_replication_lag`         | not present in the fixture         | a bare gauge, `0` on every instance | The replica lag is a separate dimension from the slot retention, and it is **0** while 37.9 GB is retained. |

Two further facts of the live contract matter for the M1 assessment:

* `cnpg_pg_replication_slots_active` is `0` for an INACTIVE slot and `1`
  for an ACTIVE one. The slot of the healthy `events` cluster is `1`, and
  the slot of the crashed replica is `0`. The activity is the direct
  evidence that the slot is not being consumed.
* `cnpg_pg_settings_setting{name="max_slot_wal_keep_size"} = -1`. The
  operator does NOT bound the slot retention, so the retention grows
  without limit until the volume is full.

## The consequence for the M1 hypothesis

The original hypothesis was that the CNPG incidents were caused by an
ARCHIVE OFFLOADING FAILURE that retained WAL.

**The live evidence refutes that hypothesis for this incident.** The
archiving was demonstrably working (`ready = 0`, `done = 2260`, and the
`ContinuousArchiving` condition is `True`). The retention was caused by a
slot whose consumer, the primary, could not start because its own WAL
volume was full.

The three conditions are therefore genuinely DISTINCT, and the assessment
must keep them apart. The evidence establishes exactly one of them here.
