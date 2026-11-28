# 05 — Process qualification (W2, closes F06, F17, PROC-01 to PROC-12 and R06, R07)

## The architecture

The runner is a bounded POSIX process runner. It is split into three
modules so that no file exceeds the source-length limit and so that the
public contract stays readable:

| Module                                    | Responsibility                        |
| ----------------------------------------- | ------------------------------------- |
| `src/eaw/adapters/process_runner_types.nim` | The shared types and the constants   |
| `src/eaw/adapters/process_runner_posix.nim` | The POSIX implementation              |
| `src/eaw/adapters/process_runner.nim`       | The ONE public entry point            |

## The guarantees

| Guarantee                                       | Witness | Rule    |
| ----------------------------------------------- | -------- | ------- |
| The argument vector, never a command string      | T21      | PROC-01 |
| A monotonic deadline                             | P02      | PROC-02 |
| Bounded stdout and stderr collection            | P04, P07 | PROC-03 |
| Nonblocking reads driven by poll                | P04      | PROC-04 |
| The drain continues after the parent exits      | P05, P06 | PROC-05 |
| An owned process group                           | P05, P06 | PROC-06 |
| The group is signalled, no unrelated process     | P05      | PROC-07 |
| Every owned child is reaped                      | P03      | PROC-08 |
| A distinct output overflow outcome               | P04, A01 | PROC-09 |
| Explicit descriptor cleanup on every path        | P10, A14 | PROC-10 |
| An explicit launch-error channel                 | P09      | PROC-11 |
| Independent completion facts                      | P06      | PROC-12 |

## The independent completion facts

The runner distinguishes, independently:

```
childExited          the direct child was reaped
stdoutClosed         the stdout pipe reached end of file
stderrClosed         the stderr pipe reached end of file
deadlineExpired      the deadline was reached
outputLimitExceeded  the configured output bound was reached
cleanupCompleted     every owned child was reaped and every descriptor closed
descendantsSurvived  a descendant of the owned group survived the cleanup
```

The exit of the direct child NEVER implies the completion of the
invocation. The predecessor skipped the timeout cleanup whenever the child
had exited, so a descendant that retained the pipe was reported as a
SUCCESSFUL completion with exit code zero, and the descendants were leaked
(R07).

## The independent supervisor

The predecessor watchdog was `/bin/sleep 30`. It signalled nothing, so a
hung runner simply kept hanging (R06).

`tests/support/watchdog.nim` is a real supervisor. It is a separate
process that:

1. starts the command in its OWN process group;
2. waits for the command with a bounded deadline;
3. terminates the WHOLE group when the deadline expires;
4. reports the outcome through a report file and its exit status.

It shares no code with the runner under test, so a defect in the runner
cannot disable the supervision. The A12 witness asserts that the supervisor
REPORTED that it intervened, that it terminated the hung command and that it
did so inside its own deadline.

## Two further defects that the review did not name

**The argument vector could be freed by the garbage collector.** A
`cstring` is a raw pointer: it does not keep the Nim string alive. If the
collector ran between the construction of the argument vector and the
`exec`, the argument data was freed and the child received garbage. The
argument vector is now allocated with `allocCStringArray`, which allocates
in C memory that the collector cannot reach.

**The bounded pause was sixty seconds, not sixty milliseconds.** The runner
used `posix.sleep`, which takes SECONDS, for a grace period that was meant
to be milliseconds. Every bounded pause of the predecessor runner was
therefore sixty seconds long. The pause now uses the millisecond sleep, and
the constant carries the unit in its name.

## The shell is never involved

The predecessor used `execvp`, which invokes a shell when the executable has
an unrecognised format (ENOEXEC). The runner now uses `execv`, which never
does. Because `execv` does not search the PATH, the executable is resolved
to an absolute path BEFORE the fork.

## The limits of the cleanup

| Situation                                      | Behaviour                              |
| ---------------------------------------------- | -------------------------------------- |
| A descendant escapes the process group         | It survives. The invocation is reported with `descendantsSurvived`, and it is never a successful completion. |
| A child cannot be reaped immediately           | The reaping is bounded and the failure is reported. It is never waited for indefinitely. |
| The `fcntl` of a descriptor fails              | The descriptor is closed and the read is skipped. |
| The `poll` fails                              | The collection loop ends and the cleanup runs. |
| The process group cannot be established        | The direct child is signalled individually. A group identity that this invocation does not own is NEVER signalled. |

## The repaired witnesses

| Witness | Required correction                                | Correction                                      |
| ------- | -------------------------------------------------- | ----------------------------------------------- |
| P06      | Assert the timeout outcome and the cleanup          | Asserts `poDeadlineExceeded`, `childExited`, `cleanupCompleted` and `descendantsSurvived = false` |
| P07      | Generate simultaneous stdout and stderr            | The helper interleaves both streams; both are bounded and both are produced |
| P10      | Measure the actual descriptor conservation          | Counts the open descriptors of the process before and after 50 executions |
| A14      | Measure the actual descriptor conservation          | Reuses the P10 measurement                      |
| A03      | Disable the output bound and observe the failure   | Exercises the production bound and the dedicated overflow outcome |
| A12      | Prove that an independent watchdog interrupts      | The supervisor reports that it intervened         |
| A13      | Verify that the production qualification rejects an overflow outcome | The overflow is a dedicated outcome that the validator cannot mistake for a completion |
| A20      | Terminate a control that actually modifies an isolated subject | The control modifies the isolated subject and then hangs |
