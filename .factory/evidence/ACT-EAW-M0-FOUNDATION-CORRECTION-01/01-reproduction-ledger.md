# 01 — Reproduction ledger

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
