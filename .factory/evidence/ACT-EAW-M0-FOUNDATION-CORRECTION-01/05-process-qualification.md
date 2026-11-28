# 05 — Process qualification (W4, closes F06)

## The replacement

`src/eaw/adapters/process_runner.nim` replaces the thread-based runner. It
is a small, self-contained POSIX implementation:

* `fork` plus `execvp` from an argument vector, never a command string;
* the child runs in its **own process group**, so the group can be
  terminated without touching an unrelated process;
* nonblocking pipes driven by `poll`;
* a monotonic deadline from `std/monotimes`;
* explicit reaping of every owned child;
* explicit descriptor cleanup on every path.

## The invariants

| ID      | Invariant                                                     | How it is met                                                     |
| ------- | ------------------------------------------------------------- | ----------------------------------------------------------------- |
| PROC-01 | Argument vector execution, no shell interpolation              | `execvp` with a NULL-terminated `cstring` array.                   |
| PROC-02 | Monotonic deadline                                             | `getMonoTime()`, never `epochTime()`.                               |
| PROC-03 | Bounded stdout and stderr collection                           | A per-stream byte bound.                                           |
| PROC-04 | No unbounded reader-thread join                                | The reader is a `poll` loop in the parent, not a thread.           |
| PROC-05 | Parent exit does not bypass the output-drain deadline          | The drain continues for a bounded grace period after the deadline. |
| PROC-06 | A descendant-held pipe cannot block EAW indefinitely           | The process group is killed and the drain has a grace bound.       |
| PROC-07 | Only process groups owned by the invocation may be terminated  | `kill(-pgid, ...)`, and the pgid is the forked child.             |
| PROC-08 | Every owned, waitable child is reaped                           | `waitpid` on both the normal and the deadline path.                |
| PROC-09 | Output overflow is distinguishable from ordinary failure        | A dedicated `poOutputLimitExceeded` outcome.                       |
| PROC-10 | Repeated executions do not leak descriptors or process handles  | Explicit `close` on every path; `P10` and `A14` verify it.        |
| PROC-11 | No unrelated process is terminated                              | Only the owned process group is signalled.                         |

## The adversarial scenarios

The helper `tests/support/proc_helper.nim` is a deterministic Nim program.
It never depends on a shell command, so the qualification measures the
runner and not the shell.

| Witness | Scenario                       | Expected outcome         |
| ------- | ------------------------------ | ------------------------ |
| P01     | Normal bounded output          | `poCompleted`            |
| P02     | Silent child exceeds the deadline | `poDeadlineExceeded`  |
| P03     | Child ignores SIGTERM          | `poDeadlineExceeded`     |
| P04     | Child produces unbounded output| `poOutputLimitExceeded` |
| P05     | Descendant holds stdout open   | `poDeadlineExceeded`     |
| P06     | Parent exits, descendant keeps the pipe | bounded duration    |
| P07     | Large simultaneous stdout and stderr | `poOutputLimitExceeded` |
| P08     | Nonzero exit with bounded diagnostics | `poCompleted`, exit 3 |
| P09     | Invalid executable             | `poLaunchFailed`         |
| P10     | Repeated execution             | no leak                  |

Each timeout scenario runs under an **independent outer watchdog**, so a
broken timeout witness fails the qualification instead of hanging it.

## The corrected overflow witness

The predecessor reused the `sleep` configuration, so `T20` executed
`sleep -c 'printf ...'`. The corrected witness uses the helper:

```
OUTPUT_LIMIT_BYTES:    1024
ATTEMPTED_OUTPUT_BYTES: 65536
EXPECTED_OUTCOME:      poOutputLimitExceeded
```

and asserts that the collected output is **exactly** the bound, not merely
below it.

## The defects of the predecessor implementation that this removed

| Defect                                       | Correction                                |
| -------------------------------------------- | ----------------------------------------- |
| `joinThread(reader)` without a deadline       | No thread at all.                         |
| `state.stream.close()` on a process-owned stream | The parent owns the descriptors.       |
| `epochTime()` for the deadline                | A monotonic clock.                        |
| `process.close()` never called                | Explicit descriptor cleanup.              |
| A descendant could hold the pipe open forever  | The process group is killed.              |
| Output overflow reported as `coFailed`        | A dedicated `coOutputLimitExceeded`.      |

## Platform qualification

| Platform       | Status       |
| -------------- | ------------ |
| macOS ARM64    | **qualified** |
| Linux AMD64    | **not executed** — no Linux runner in this environment. Recorded as unqualified, not as passed. |
