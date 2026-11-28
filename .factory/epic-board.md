# Elephant Ass Wiper — Epic Board

The board tracks the delivery epics of EAW. An epic is marked complete only
when the actual evidence demonstrates the capability, not when the
documentation or the interface exists.

| Epic   | Description                          | State       | Evidence                                       |
| ------ | ------------------------------------ | ----------- | ---------------------------------------------- |
| EAW-00 | Foundation and reconnaissance        | IN_PROGRESS | M0 ACT: foundation, gates, compatibility matrix; live recon pending |
| EAW-01 | Read-only Kubernetes diagnostics     | PARTIAL     | M0 ACT: `eaw list` / `eaw inspect` over kubectl; 260 witnesses qualified |
| EAW-02 | PostgreSQL and WAL telemetry         | PLANNED     | M1: CNPG metrics scrape, WAL causality model   |
| EAW-03 | Historical replica health assessment | PLANNED     | M2: progress history, replica identity        |
| EAW-04 | Remediation policy and authorization | PLANNED     | M3: safety policy, budgets, operation identity |
| EAW-05 | Durable operation journal            | PLANNED     | M3: durable journal across restarts            |
| EAW-06 | CNPG-native remediation executor     | PLANNED     | M4: annotation backend, destructive lab tests  |
| EAW-07 | Destructive lab qualification        | PLANNED     | M4: lab-only destruction qualification        |
| EAW-08 | Kubernetes deployment                | PLANNED     | M5: observe-only deployment                    |
| EAW-09 | Production canary                    | PLANNED     | M5: controlled canary                          |
| EAW-10 | Additional maintenance policies      | BACKLOG     | after the elephant path is proven              |

## State definitions

| State       | Meaning                                                          |
| ----------- | ---------------------------------------------------------------- |
| `BACKLOG`   | Not started.                                                     |
| `PLANNED`   | Understood and specified, not implemented.                        |
| `PARTIAL`   | A usable subset exists; a named gap remains.                     |
| `IN_PROGRESS` | Work is under way in the current ACT.                           |
| `DONE`      | The capability is implemented **and** qualified by evidence.      |

## Notes per epic

### EAW-00 — Foundation and reconnaissance

Delivered by `ACT-EAW-M0-FOUNDATION-AND-CNPG-RECON-01`.

* The Nim toolchain, the repository layout and the qualification gate are
  in place.
* The CNPG compatibility matrix is recorded in
  `docs/cnpg-compatibility.md`, with the upstream sources it was verified
  against.
* The telemetry acquisition decision is recorded.
* The future safety invariants are recorded in
  `docs/safety-contract.md`.

Remaining: the operator version deployed in the target infrastructure is
still unverified, and no authorized live reconnaissance context has been
designated. The epic therefore stays `IN_PROGRESS`, not `DONE`. The
foundation is qualified; the reconnaissance half is pending.

Delivered in the M0 ACT:

* the Nim toolchain, the repository layout and the qualification gate;
* the CNPG compatibility matrix for 1.27 through 1.31.0-rc1, verified
  against the upstream release notes, the documentation and the operator
  source at the release branches;
* the telemetry acquisition decision;
* the future safety invariants;
* 260 executed witnesses across three suites, with all 30 mandatory
  witnesses present;
* five demonstrated negative controls, with the production code restored
  byte for byte afterwards.

### EAW-01 — Read-only Kubernetes diagnostics

Partially delivered by the M0 ACT.

Present: the CNPG Cluster, Pod, PVC, Job and Lease collection; the
conservative lifecycle classification; the separated topology, replication
and archive health; the stable machine-readable schema; the documented
exit-code contract; the bounded `kubectl` adapter with a deadline, a
bounded output capture and child cleanup; the offline fixture adapter that
exercises the identical production assessment path.

Gap: no PostgreSQL-level telemetry, so the replication and archive health
remain `unknown`. That gap is closed by EAW-02, not by EAW-01.

### EAW-02 — PostgreSQL and WAL telemetry

The next ACT. The direct CNPG metrics scrape is the chosen mechanism; the
Prometheus-compatible API is the optional second step. Direct SQL is
deferred.
