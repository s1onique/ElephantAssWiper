## The public contract of the bounded process runner for Elephant Ass Wiper.
##
## The runner uses:
##  * an argument vector, never a command string (PROC-01);
##  * a monotonic deadline (PROC-02);
##  * bounded stdout and stderr collection (PROC-03);
##  * nonblocking pipe reads driven by ``poll`` (PROC-04);
##  * an output drain that continues after the parent exits (PROC-05);
##  * an owned process group, so that a descendant holding the pipe open
##    cannot block EAW indefinitely (PROC-06, PROC-07);
##  * explicit reaping of every owned child (PROC-08);
##  * a distinct outcome for output overflow (PROC-09);
##  * explicit descriptor cleanup on every path (PROC-10);
##  * an explicit launch-error channel, so that a failed ``exec`` is never
##    mistaken for a command that exited with 127 (PROC-11);
##  * independent completion facts, so that the exit of the direct child
##    never implies the completion of the invocation (PROC-12, R07).
##
## The shared types live in ``process_runner_types.nim``. The POSIX
## implementation lives in ``process_runner_posix.nim``. This module is the
## ONE public entry point, so every caller sees the same contract.
##
## The realistic limits of the cleanup are documented in
## ``docs/safety-contract.md``: a descendant that escapes the process group
## cannot be terminated by the group signal, and a child that cannot be
## reaped immediately is reported rather than waited for indefinitely.

import std/[os, monotimes]

import ./process_runner_types

export ProcessOutcome, ProcessResult
export DefaultOutputLimit, GraceMillis, TerminationGraceMillis, ReadChunkBytes

proc monotonicMillis(): int64 =
  ## A monotonic clock reading in milliseconds.
  ##
  ## The wall clock may jump backwards, so it can never bound a deadline
  ## (PROC-02). The monotonic clock is unaffected by clock adjustments.
  getMonoTime().ticks.int64 div 1_000_000

proc sleepMillis(millis: int) =
  ## Sleeps for a bounded period, in MILLISECONDS.
  ##
  ## ``posix.sleep`` takes SECONDS. Using it for a millisecond delay turned
  ## every bounded pause into a multi-second pause (R07).
  os.sleep(millis)

when defined(posix):
  import ./process_runner_posix
else:
  proc posixRunBoundedProcess(executable: string; args: seq[string];
                              timeoutMs: int; outputLimit: int;
                              workingDir: string): ProcessResult {.raises: [].} =
    ## The bounded runner is not available on this platform.
    var res: ProcessResult
    res.outcome = poLaunchFailed
    res.exitCode = -1
    res

proc runBoundedProcess*(executable: string; args: seq[string];
                        timeoutMs: int;
                        outputLimit: int = DefaultOutputLimit;
                        workingDir: string = ""): ProcessResult =
  ## Runs one bounded subprocess.
  ##
  ## The completion facts are tracked independently: the exit of the direct
  ## child never implies the completion of the invocation, and a descendant
  ## that retains the pipe keeps the invocation open (R07).
  posixRunBoundedProcess(executable, args, timeoutMs, outputLimit, workingDir)
