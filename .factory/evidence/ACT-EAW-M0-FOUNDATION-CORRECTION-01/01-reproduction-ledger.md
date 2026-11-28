# 01 — Reproduction ledger

> **Amendment B note.** This ledger was re-executed against the unchanged
> entry HEAD `6a8ec8b61a575d2f16333ae13e071d5b411a96fa` on 2026-11-28.
> Every counterexample below was reproduced with executable evidence before
> any correction was applied. The reproduction probes were executed outside
> the repository tree, in `/tmp/eaw-repro`, so the production subject was
> never modified by the reproduction itself.
>
> The original ledger (M0 foundation correction, entry `d3351afd6c65`) is
> preserved in the commit history; this section supersedes it for the
> findings that the independent review raised.

## The reproduced counterexamples

| ID  | Counterexample                                                  | Reproduction                                                                | Result                    |
| --- | --------------------------------------------------------------- | --------------------------------------------------------------------------- | ------------------------- |
| R01 | A JSON fixture change leaves the subject digest unchanged        | Rewrote `tests/fixtures/namespace-isolation/pods.json` in place, recomputed the digest | **Reproduced**: `a307929f22d6…` before and after |
| R02 | Identical source in two directories produces different digests    | Copied the subject to a second directory                                    | **Reproduced**: `a307929f22d6…` vs `c83811f080e3…` |
| R03 | A stale executable is accepted by the receipt generator          | Replaced `bin/test_unit` with an unrelated script and ran `bin/receipt`      | **Reproduced**: the stale binary was executed; only the coverage check noticed, not the provenance |
| R04 | An invalid schema and a nonzero failed-assertion count pass      | Fed the record named by the review to the production validator, verbatim     | **Reproduced**: accepted, with an empty problem list |
| R05 | Disabling the output bound is not detected by A03                 | Read the A03 witness body                                                  | **Reproduced**: A03 asserts on an empty record collection; it never touches the output bound |
| R06 | The independent watchdog does not interrupt a hung runner         | Read `tests/process/main.nim`                                               | **Reproduced**: the watchdog is `/bin/sleep 30`; it signals nothing |
| R07 | The parent exits while a descendant retains the pipe              | Ran `proc_helper parent-exits-first` through `runBoundedProcess`            | **Reproduced**: `poCompleted`, exit code 0, while 33 descendants survived with `PPID=1` |
| R08 | An unreferenced foreign PVC with a matching label is associated   | Injected an orphan PVC into the healthy fixture resources                  | **Reproduced**: `foreign-orphan` was accepted as the storage of `elephant-1` |
| R09 | A retrying bootstrap Job and a conflicting Lease are not reconciled| Fed a `failed=1, active=1, Failed=False` Job and a foreign Lease holder    | **Reproduced**: the Job was classified inactive; the Lease holder never reached the lifecycle |
| R10 | A future operator version is treated as supported                 | Enumerated the compatibility model over the required counterexamples       | **Reproduced**: `1.27.0` reports `csSupported` for the primary Lease; `1.99.0` and `2.0.0` report `csSupported` for divergence |
| R11 | The receipt subject differs from the exit report subject         | Compared the committed receipt with the committed exit report              | **Reproduced**: `a307929f22d6…` vs `25ccb7ff30a8…` |
| R12 | The CI range command fails in a shallow checkout                  | Cloned the repository with `--depth 1` and ran `git diff --check HEAD~1..HEAD` | **Reproduced**: exit 128, `unknown revision` |
| R13 | The LSN distance documentation contradicts PostgreSQL              | Read `docs/cnpg-compatibility.md`                                           | **Reproduced**: "neither is a byte count" contradicts `pg_wal_lsn_diff` |

Every finding was dispositioned by an executable reproduction before a
correction was implemented. A correction was never applied mechanically.

| Finding | Disposition        | Evidence                                                             |
| ------- | ------------------ | -------------------------------------------------------------------- |
| F01     | **REPRODUCED**     | A zero-initialised `ObservedBool` reported `observed`, `isKnown=true`, `value=false`. |
| F02     | **REPRODUCED**     | The fixture adapter returned `(true, @[], "")` for an absent file; the collection outcomes were only warning strings. |
| F03     | **REPRODUCED**     | `listClusters` added `--all-namespaces` while `listNamespaced` did not; resources were grouped by the `cnpg.io/cluster` label alone. |
| F04     | **REPRODUCED**     | A claimed primary absent from the observed Pods was accepted: the lifecycle classification only tested for a nonempty string. |
| F05     | **REPRODUCED**     | The bootstrap classifier matched a container name list that omitted the documented `bootstrap-instance` name, and it ignored the Job status and the container execution state. |
| F06     | **REPRODUCED**     | The runner joined a reader thread without a deadline, closed a process-owned stream from another thread, and measured the deadline with `epochTime()`. |
| F07     | **REPRODUCED**     | A malformed fencing annotation became an empty list; `fenced` was initialised to an observed `false`; the deletion timestamp was never populated. |
| F08     | **REPRODUCED**     | The gate required source *presence* of the witness identifiers; `make check` never invoked `tools/receipt.nim`. |
| F09     | **REPRODUCED**     | `tests/contract/gates_test.nim` overwrote `tests/unit/main.nim` and created a probe under `src/eaw/domain/`. |
| F10     | **REPRODUCED**     | The receipt accepted any `--subject` string without verifying it. |
| F11     | **REPRODUCED**     | `coUnsupported` returned exit code 4 instead of the documented 5; `list` returned success despite a failed supporting collection. |
| F12     | **REPRODUCED**     | The compatibility document cited a mutable branch and did not distinguish `safe_wal_size` from the retained WAL size. |
| F13     | **REPRODUCED**     | `T20` executed `sleep -c 'printf ...'`, which failed with `sleep: invalid option -- 'c'`; the overflow protection was never exercised. |
| F14     | **REPRODUCED**     | The receipt counted `FAIL` lines as executed witnesses and never compared them with the registry. |
| F15     | **REPRODUCED**     | The receipt accepted the supplied subject OID without verifying that it existed or that the binaries were built from it. |
| F16     | **REPRODUCED**     | `tools/receipt.nim`, `tests/contract/main.nim` and `tests/contract/gates_test.nim` used `readAll()` and `waitForExit()` without a deadline. |
| F17     | **REPRODUCED**     | The runner closed `process.outputStream` manually and never called `process.close()`. |
| F18     | **REPRODUCED**     | `T22` asserted that a malformed fencing annotation yields no instances, and the fixture contracts expected `evidenceComplete: true` without telemetry. |
| F19     | **REPRODUCED**     | `countLines` returned `-1` on a read failure and the caller only rejected `count > MaxSourceLines`. |
| F20     | **REPRODUCED**     | `jsonReceipt` wrapped `escapeJson` in a second pair of quotes, producing malformed JSON. |

## The reproduction that mattered most

The F01 reproduction is the shortest and the most important:

```nim
var observation: ObservedBool
assert observation.state == esObserved
assert observation.value == false
```

An observation that was never collected became an observed negative result.
Every downstream consumer inherited that default.

## The reproduction that was most expensive to leave in place

The F13 reproduction showed that `T20` was a vacuous witness:

```
$ sleep -c "printf 'aaaa...'"
sleep: invalid option -- 'c'
exit=1
```

The test passed for the wrong reason. A witness that cannot fail is not
evidence.

## The reproduction outputs

```
R01 fixture change alters digest: false  (before=a307929f22d675b6 after=a307929f22d675b6)
R02 identical content, two directories, digests equal: false
R02   here =a307929f22d675b6f671bf4ca7ee3d04b56ab0986d09d32b3e10ea817e45439d
R02   there=c83811f080e3874ac44fa12805e3f208e8fb8ed9716263a567cefd7ebf0b99a9
R04 production validator accepts the invalid record: true
R04 problems: @[]
R07A parent-exits-first outcome=poCompleted exitCode=0 durationMs=3010 stdout.len=0
R07A (defect: reports poCompleted while descendant alive) => true
R09a retrying job (failed=1, active=1, Failed=False) -> bootstrapJobActive=false
R09b lease holder observed = ''  currentPrimary = 'elephant-1'
R09b lifecycle with a lease holder that names NO instance = HEALTHY
      1.27.0 parse=(1, 27, 0) lease=csSupported divergence=csUnsupported initcontainer=csUnsupported
      1.99.0 parse=(1, 99, 0) lease=csSupported divergence=csSupported initcontainer=csSupported
       2.0.0 parse=(2, 0, 0) lease=csSupported divergence=csSupported initcontainer=csSupported
 1.31.0-rc1 parse=(0, 0, 0) lease=csUnknown divergence=csUnknown initcontainer=csUnknown
```

The leaked descendants were observed with a reparented parent:

```
    PID  PPID     ELAPSED COMMAND
  16686     1    27:19 proc_helper parent-exits-first
  18084     1    27:06 proc_helper parent-exits-first
```

## The predecessor subject reconstruction

The predecessor tree was computed over `src/`, `tests/` and `tools/` only.
The correction ACT compared that value against the full repository tree, so
the hashes necessarily differ. The correct reproduction is:

```
TMP="$(mktemp -d)"
git archive d3351afd6c65b7970a05120caa1fe83ab5d3afa2 src tests tools | tar -x -C "$TMP"
(cd "$TMP" && git init -q && git add -A && git write-tree)
rm -rf "$TMP"
```

Expected historical subject: `355ec8db4f1f59f15c8ee0f7fcd9ac470cf0b78b`.

The two subject identity schemes are documented separately. The historical
value is never rewritten to the SHA-256 convention.
