# 08 — Exit Report

## The final report

```
ACT_ID: ACT-EAW-M0-FOUNDATION-AND-CNPG-RECON-01
ENTRY_HEAD: aa4b9266a755775824ef008856a661896c21600c
TESTED_CODE_HEAD: 75557ad33beaeba6dec7fde33fe35cc5aeab44b7
SUBJECT_TREE_OID: 355ec8db4f1f59f15c8ee0f7fcd9ac470cf0b78b
FINAL_HEAD: 38dffcea1d3ee0ee3041d08f5e4e2dab4862b1f0
WORKING_BRANCH: act/eaw-m0-foundation-01
WORKING_TREE_STATUS: clean

NIM_VERSION: 2.2.4 [MacOSX: arm64]
BUILD_STATUS: PASS
OFFLINE_QUALIFICATION: PASS
MANDATORY_WITNESSES: 30 of 30 distinct, 260 executed, 0 failed
NEGATIVE_CONTROLS: 5 of 5 demonstrated, production code restored
SOURCE_LENGTH_GATE: PASS
SECRET_SCAN: PASS

CNPG_COMPATIBILITY_STATUS: COMPLETE for 1.27 through 1.31.0-rc1
TELEMETRY_RECON_STATUS: COMPLETE (design decision recorded)
LIVE_RECON_STATUS: NOT_EXECUTED (NO_AUTHORIZED_TARGET)

KUBERNETES_MUTATIONS: 0
POSTGRESQL_MUTATIONS: 0
PUSHED: false
MERGED: false

VERDICT: FOUNDATION_READY_LIVE_RECON_PENDING
BLOCKERS: none
KNOWN_LIMITATIONS: (see below)
NEXT_RECOMMENDED_ACT: (see below)
```

## What was delivered

| Area                      | Delivered                                                        |
| ------------------------- | ---------------------------------------------------------------- |
| The Nim project           | `src/eaw.nim`, `eaw.nimble`, `Makefile`, `.gitignore`             |
| The functional core       | `src/eaw/domain/`: identity, observation, lifecycle, assessment   |
| The imperative shell      | `src/eaw/adapters/`: kubernetes, cnpg, fixtures                   |
| The engine                | `src/eaw/engine/inspect.nim`                                      |
| The CLI                   | `src/eaw/cli.nim`: version, list, inspect, help                   |
| The qualification gate    | `tools/gates.nim`                                                 |
| The test suites           | unit, integration, contract                                       |
| The fixtures              | 17 synthetic observation sets                                     |
| The documentation         | architecture, safety contract, CNPG compatibility                 |
| The CI                    | `.github/workflows/ci.yml`, Linux AMD64, pinned toolchain         |
| The evidence              | 9 files under `.factory/evidence/`                                |

## The subject identity

The subject tree is the tree object of the tested source, computed over
`src/`, `tests/` and `tools/` only:

```
$ git archive HEAD src tests tools | tar -x -C <tmp>
$ cd <tmp> && git init -q . && git add -A && git write-tree
355ec8db4f1f59f15c8ee0f7fcd9ac470cf0b78b
```

The evidence files are deliberately **outside** the subject. The subject is
recorded separately from the receipt, so committing the receipt does not
invalidate its own subject identity through self-reference. The receipt
carries the same OID, and the two agree.

The subject contains 123 files.

The `FINAL_HEAD` field records the commit that carries this report. A
commit cannot contain its own hash, so the field is necessarily one
commit behind the true final head. The authoritative final head is the
`git rev-parse HEAD` of the branch at the time of the exit, which is
recorded in the final message of this ACT.

The `TESTED_CODE_HEAD` field records the first commit, the one that
carries the implementation under test. The subject tree covers `src/`,
`tests/` and `tools/` across **both** commits, so the subject identifies
the tested source as a whole.

## The qualification

```
$ make clean
$ make build
$ make check
```

```
GATES: PASS
  source-length limit: 500 lines
  mandatory witnesses:  30
== 36 witnesses executed, 0 failed ==     (unit)
== 164 witnesses executed, 0 failed ==    (integration)
== 60 witnesses executed, 0 failed ==     (contract)
QUALIFICATION: PASS
```

**260 witnesses executed, 0 failed, 30 distinct mandatory witnesses, every
one of T01 through T30 present.**

The counts are the actual executions, collected by `tools/receipt.nim`
from the test binaries' own output. They are not a claimed number.

## The required commands

```
$ ./bin/eaw version
Elephant Ass Wiper v0.1.0-dev
schema-version: eaw.observation/v1

$ ./bin/eaw --help
... (usage, options, exit codes)

$ ./bin/eaw list --context lab -A
eaw: the CNPG clusters could not be collected
$ echo $?
4

$ ./bin/eaw inspect --context lab -n database postgres
eaw: the CNPG clusters could not be collected
$ echo $?
4

$ ./bin/eaw inspect --fixture tests/fixtures/healthy
Elephant Ass Wiper v0.1.0-dev

Cluster:      database/elephant
Desired:      3 instances
Observed:     3 instances
Ready:        3 instances
Primary:      elephant-1
Lifecycle:    HEALTHY

elephant-1
TARGET_PRIMARY · READY
...
Topology health:    HEALTHY
Replication health: UNKNOWN
Archive health:     UNKNOWN
Evidence:           COMPLETE
Verdict:            INVESTIGATION_REQUIRED
```

The live commands fail with exit code 4 because the `lab` context does not
exist on this host. That is the correct behaviour: an unavailable
observation is never reported as an empty cluster collection.

## The safety properties

| Property                                        | Evidence                                    |
| ----------------------------------------------- | ------------------------------------------- |
| No Kubernetes mutation                          | No mutating verb exists; witness T26       |
| No PostgreSQL mutation                          | No SQL connection exists at all             |
| No Secrets are read                            | The adapter never requests a Secret        |
| No shell interpolation                          | Argument vector; witness T21                |
| Bounded subprocesses                            | Deadline, bounded output, cleanup; T19, T20 |
| Errors are never empty collections              | Distinct outcomes; T16, T17                 |
| Unknown never becomes healthy                   | T03, T11, T12, T13, T14, T25                |
| The domain is pure                              | It imports no adapter and no side effect   |
| No production evidence is committed             | Synthetic fixtures only                     |

## The negative controls

All five mandated controls were demonstrated and the production code was
restored byte for byte. The details are in `06-negative-controls.md`.

The two gate controls are also permanent witnesses (T27 and T28), so the
gate's ability to fail is itself qualified.

## Known limitations

1. **No PostgreSQL-level telemetry.** The replication and archive health
   are always `unknown`. A healthy topology therefore yields the verdict
   `investigation_required`, never `healthy`. This is deliberate and is
   closed by EAW-02.

2. **The live path was not exercised against a real cluster.** No
   authorized context was designated. The adapter's error handling was
   qualified against a non-existent context and a non-existent binary, but
   a real CNPG installation was never read.

3. **The deployed operator version is unverified.** The compatibility
   matrix describes the upstream release families 1.27 through 1.31.0-rc1,
   not the installation in the target infrastructure.

4. **The `kubectl` adapter is a bootstrap decision.** It depends on
   `kubectl` being installed and inherits the caller's kubeconfig.

5. **The metrics endpoint is out of reach from outside the cluster.** EAW
   runs outside the cluster in M0, so a pod-local scrape of port 9187 needs
   a port forward or an in-cluster deployment. The deployment design
   belongs to EAW-08.

6. **The slot retention bytes are not directly exposed** by a predefined
   CNPG metric. The M1 design must resolve this, either through a custom
   query over `pg_replication_slots` or through the `safe_wal_size` field.

7. **The 30 second exporter cache** means a scrape is not a fresh
   reading. The staleness model of M2 must account for it.

8. **`status.divergedInstances` exists only on CNPG 1.31+.** On an older
   operator, EAW reports no divergence, which is a statement about the
   operator's capability, not about the cluster.

## The verdict

```
FOUNDATION_READY_LIVE_RECON_PENDING
```

The offline foundation is implemented, qualified and reproducible. The live
reconnaissance remains pending because it requires an authorization that
this ACT did not have.

**This verdict authorizes no automatic remediation.** No executor exists,
and the safety invariants in `docs/safety-contract.md` are documentation,
not an implementation.

## The next recommended ACT

**EAW-M1 — PostgreSQL and WAL telemetry.**

The scope:

* Implement the direct CNPG metrics scrape, as the chosen acquisition
  mechanism.
* Establish the WAL causality model: distinguish a replica that is
  archive-recovering from one that is disconnected and stalled, using the
  slot activity, the archive backlog, the retained WAL bytes and the replay
  position.
* Add the replication and archive health to the assessment, so that a
  genuinely healthy cluster can be reported as healthy.
* Establish the operation identity and the durable journal foundation that
  M2 and M3 depend on.

The preconditions:

* Designate an authorized Kubernetes context and establish the read-only
  permissions, so the live reconnaissance can actually be executed.
* Confirm the deployed CNPG operator version and the PostgreSQL operand
  versions, and re-verify the compatibility matrix against them.
* Decide the deployment shape, because the metrics endpoint is pod-local.

The scope must remain read-only. No mutation, no executor and no
persistence layer before the telemetry model is proven.
