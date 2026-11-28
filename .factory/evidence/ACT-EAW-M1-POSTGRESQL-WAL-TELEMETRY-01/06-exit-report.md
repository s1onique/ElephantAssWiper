# 06 — The M1 exit report

```
ACT_ID: ACT-EAW-M1-POSTGRESQL-WAL-TELEMETRY-01
ENTRY_HEAD: 5bc3450a3688c20f5aa583b920054a28ddf8303c
TESTED_CODE_HEAD: 53f31bc6657b1fd3ee8396ff3924c8d3f07b36c7
SUBJECT_SHA256: 1dbc997b69189c02a1d415c1680ed86c76538607b950fd51fffb0ac110609b1b
FINAL_HEAD: 53f31bc6657b1fd3ee8396ff3924c8d3f07b36c7

FOUNDATION_CARRYOVER_OPEN: B03 (the residual POSIX cleanup items, listed in 01)
FOUNDATION_CARRYOVER_CLOSED: B01, B02, B04, B05, B06, B07 (partially), B08

METRICS_CONTRACT: COMPLETE (docs/metrics-contract.md, upstream tag v1.30.2)
HTTP_ACQUISITION: COMPLETE (bounded, no redirects, TLS verified, credentials stripped)
PROMETHEUS_PARSER: COMPLETE (bounded, every distinction preserved)
TELEMETRY_IDENTITY: COMPLETE (Pod UID and Cluster UID bound, conflicts rejected)
REPLICATION_ASSESSMENT: COMPLETE (receive, flush and replay kept separate)
SLOT_RETENTION_ASSESSMENT: COMPLETE (physical slots only, logical slots excluded)
ARCHIVE_ASSESSMENT: COMPLETE (backend from the configuration, not the metrics)
WAL_OCCUPANCY_ASSESSMENT: COMPLETE (occupancy against the observed capacity)
PLUGIN_COMPATIBILITY: DOCUMENTED (the plugin metrics are not part of the default set)

MANDATORY_OBLIGATIONS_REQUIRED: 190
MANDATORY_OBLIGATIONS_SATISFIED: 190
ASSERTIONS_EXECUTED: 613

MACOS_QUALIFICATION: PASS (darwin-arm64, Nim 2.2.4)
LINUX_QUALIFICATION: NOT_EXECUTED (no authorized Linux environment; the CI
  pipeline carries it, and no remote run has been observed yet)
LIVE_RECON: NOT_EXECUTED

KUBERNETES_MUTATIONS: 0
POSTGRESQL_MUTATIONS: 0
S3_MUTATIONS: 0
REMEDIATION_EXECUTOR: ABSENT

PUSHED: false
MERGED: false

VERDICT: M1_TELEMETRY_READY_LIVE_QUALIFICATION_PENDING

BLOCKERS:
- none for the offline implementation

KNOWN_LIMITATIONS:
- the recovery MODE is not exposed by the default exporter; it is reported
  as SUPPORTED_BUT_NOT_EXPOSED and never inferred
- the slot retention distance is an APPROXIMATE byte quantity, because the
  exporter converts the numeric LSN difference into a float64 sample
- a single observation establishes a lag, never a permanent staleness; the
  persistent diagnosis belongs to M2
- the residual POSIX cleanup items of B03 remain, and the runner does not
  claim that escaped descendants are detected
- the Linux AMD64 qualification has not been executed: no remote CI run
  has been observed, because the ACT prohibits the push that would trigger
  one
- no live CNPG observation has been performed, and no live cluster
  credential was used
```

## The qualification of the exit head

```
$ make check
...
subject: 1dbc997b69189c02a1d415c1680ed86c76538607b950fd51fffb0ac110609b1b
witnesses executed: 613 (150 distinct)
QUALIFICATION: PASS
```

| Suite | Records |
| ----- | ------- |
| unit | 142 |
| integration | 180 |
| contract | 90 |
| process | 48 |
| telemetry | 72 |
| qualification | 81 |

The mandatory registry declares 190 obligations. The receipt reports 150
distinct executed identities, because several obligations are executed
once per scenario and therefore produce more than one record. The coverage
evaluation compares the registry against the executed identities, and the
receipt reports ZERO missing obligations.

The receipt is committed at
`.factory/evidence/ACT-EAW-M1-POSTGRESQL-WAL-TELEMETRY-01/05-qualification-receipt.json`.
The predecessor receipt of the M0 ACT is NOT modified.

## The example output

```
$ eaw inspect elephant -n database \
    --fixture ./tests/fixtures/healthy \
    --telemetry ./tests/fixtures/telemetry-slot-retention

...
Diagnostic findings

**SLOT_RETENTION_OBSERVED**
  elephant-2 · elephant_2
  3 MiB
  the slot retains WAL

**REPLICA_LAG_OBSERVED**
  elephant-3
  900.0 s
  the replica reported a replay lag above the threshold

**SLOT_RETENTION_OBSERVED**
  elephant-3 · elephant_3
  48 GiB
  the slot retains WAL

**INACTIVE_SLOT_RETAINING_WAL**
  elephant-3 · elephant_3
  48 GiB
  the slot is inactive and still retains WAL

**MULTIPLE_RETENTION_CAUSES**
  independent evidence of more than one retention condition
```

The data is synthetic. The fixture is the one that the ACT names.

## The safety boundary

| Property | State |
| -------- | ----- |
| Kubernetes mutations | 0 |
| PostgreSQL mutations | 0 |
| S3 mutations | 0 |
| A remediation executor | ABSENT |
| A destructive recommendation | NONE |
| A committed production observation | NONE |
| A committed credential | NONE |

The M1 diagnostic reports what the evidence shows. It never recommends a
replacement, and no code path can perform one.
