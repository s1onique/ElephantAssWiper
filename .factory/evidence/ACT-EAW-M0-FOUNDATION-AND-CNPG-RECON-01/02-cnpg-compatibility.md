# 02 — CNPG Compatibility Reconnaissance

Status: **COMPLETE for the release families 1.27 through 1.31.0-rc1.**
The deployed operator version in the target infrastructure remains
**unverified**; see "Residual uncertainty".

The full matrix and the detailed findings are in
`docs/cnpg-compatibility.md`. This record states what was investigated, from
which upstream sources, and what the outcome was.

## Sources actually read

| Source                                                    | Retrieved | Outcome |
| --------------------------------------------------------- | --------- | ------- |
| `https://cloudnative-pg.io/docs/1.27/release_notes/v1.27/` | yes | quorum failover, primary isolation, `PhaseFailurePlugin` |
| `https://cloudnative-pg.io/docs/1.28/release_notes/v1.28/` | yes | `alpha.cnpg.io/unrecoverable` (1.28.0), pending/terminating refinement (1.30.1), fencing fixes |
| `https://cloudnative-pg.io/docs/1.29/release_notes/v1.29/` | yes | metrics exporter role, `unrecoverable` on not-Ready Pods (1.28.2 / #9968) |
| `https://cloudnative-pg.io/docs/1.30/release_notes/v1.30/` | yes | the primary Lease (1.30.0), lease-gated startup (1.30.1) |
| `https://cloudnative-pg.io/docs/1.31/release_notes/v1.31/` | yes | divergence detection, init-container bootstrap (1.31.0-rc1) |
| `https://cloudnative-pg.io/docs/1.29/labels_annotations/`   | yes | the exact label and annotation keys |
| `https://cloudnative-pg.io/docs/1.29/monitoring/`            | yes | the metric names, labels, endpoint and permissions |
| `https://cloudnative-pg.io/docs/1.30/replication/`           | yes | the replication slot model, `max_slot_wal_keep_size` |
| `https://cloudnative-pg.io/docs/1.31/fencing/`               | yes | the fencing semantics and the `*` wildcard |
| `https://www.postgresql.org/docs/18/view-pg-replication-slots.html` | yes | the slot states and the WAL retention semantics |
| `raw.githubusercontent.com/.../release-1.30/api/v1/cluster_types.go` | yes | the exact `status.phase` strings |
| `raw.githubusercontent.com/.../main/api/v1/cluster_types.go` | yes | the `divergedInstances` structure and the conditions |
| `raw.githubusercontent.com/.../main/api/v1/base_types.go`    | yes | the `PodStatus` values |
| `raw.githubusercontent.com/.../main/pkg/utils/labels_annotations.go` | yes | the label and annotation constants |

Note: the `release-1.31` branch does not exist upstream; 1.31.0-rc1 is
published from `main`. The `main` branch was read for the 1.31 semantics.

## R1 — Replica recreation

**Confirmed.** `alpha.cnpg.io/unrecoverable: "true"` on an instance Pod
instructs the operator to delete the Pod and all its associated PVCs, and
then recreate the instance according to the configured join strategy.

* Introduced in **1.28.0**. It does not exist in 1.27.
* Honoured **regardless of the instance state**: Pending, Running but not
  Ready, and Terminating are all affected.
* A Terminating Pod past its deletion deadline is force removed so its PVCs
  can be deleted and the instance recreated.
* **The current primary and the designated target primary stay excluded**,
  even when the annotation is present.
* Force removing a Pod on an **unreachable node** does not stop any process
  that might still be running there; whether the volumes are detached
  depends on the storage driver.

**EAW conclusion.** Availability of the annotation is *not* production
qualification. Its destructive semantics require the safety contract to be
satisfied first, and the primary exclusions are a floor rather than a
substitute for EAW's own role determination.

## R2 — Native divergence detection

**Confirmed for 1.31.0-rc1.** The operator detects replicas that replayed
WAL past the point where the current primary's timeline forked away from
their own. Such an instance:

* is reported in `status.divergedInstances`;
* is reported by the `ReplicasHealthy` condition, with the reason
  `ReplicasDiverged`;
* raises a `ReplicaDiverged` event;
* is counted by `cnpg_collector_replicas_diverged`;
* is **excluded** from the read services, the election and the failover
  quorum;
* is **fenced** by the operator, and its replication slot is **dropped** on
  the primary;
* stays fenced until its PVC is replaced.

Replica clusters do not report or fence diverged instances.

**EAW conclusion.** EAW must **not** duplicate the detection. It observes
the divergence, reports it, and notes that the operator has already fenced
the instance and dropped its slot. A future remediation must not rebuild a
diverged instance while the operator's fencing is in place.

## R3 — Bootstrap lifecycle

**Confirmed for 1.31.0-rc1.** New primary and replica instances are
bootstrapped by an **init container** of the instance Pod. The operator no
longer creates a separate Job for every new instance.

A stuck bootstrap is reported with the phase `Cluster is unrecoverable and
needs manual intervention`. A replica that resumes a stalled bootstrap
reports the phase `Creating a new replica`.

**EAW conclusion.** The absence of a bootstrap Job is **not** evidence that
no bootstrap is occurring. EAW detects a bootstrap from either an active
bootstrap Job (up to 1.30) **or** a bootstrap init container (1.31+). Both
paths are exercised by separate fixtures.

## R4 — WAL causality

**Confirmed.** The distinctions in the ACT table are recorded in
`docs/cnpg-compatibility.md` together with the `pg_replication_slots`
columns that will carry them.

The critical finding: an **inactive physical slot does not prove that a
rebuild is required**. PostgreSQL supports standby recovery from the
archive, and CloudNativePG makes this explicit — after a standby has been
restoring from the archive for 30 seconds the instance manager makes
`restore_command` fail on purpose so that PostgreSQL tries streaming
replication. The failures are expected and appear in the logs.

The disk exhaustion risk is confirmed: PostgreSQL warns that replication
slots can exhaust the disk allocated to WAL, and with the default
`max_slot_wal_keep_size = -1` a slot may retain an unlimited amount of WAL.
CloudNativePG recommends setting it explicitly.

## Phase strings

The exact `status.phase` values were read from
`api/v1/cluster_types.go` on the release branches rather than inferred from
the documentation prose. The complete table is in
`docs/cnpg-compatibility.md`.

An unrecognised phase yields `UNKNOWN`. EAW never treats an unknown
operator phase as healthy.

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

## Residual uncertainty

* The **deployed** operator version in the target infrastructure is not
  known. The matrix describes the upstream release families, not the
  installation.
* The `release-1.31` branch does not exist upstream; the 1.31 semantics
  were read from `main`, which carries the 1.31.0-rc1 implementation.
* A few patch-level behaviours were noted from the release notes rather
  than from the source at each exact tag. They are recorded at patch
  granularity in `docs/cnpg-compatibility.md`.
* The behaviour of the `unrecoverable` annotation during a concurrent
  failover, with the reconciliation loop disabled, or on an unreachable
  node was documented by the operator but **not** reproduced in a lab. It
  must be qualified in the destructive lab epic before any use.
