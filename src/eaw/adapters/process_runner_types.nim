## The shared contract of the bounded process runner.
##
## The types and the constants live in their own module so that the
## platform implementation and the public API can both use them without
## importing each other.

import std/[os, monotimes]

type
  ProcessOutcome* = enum
    ## The outcome of one bounded subprocess execution.
    ##
    ## ``poLaunchFailed`` is the first member on purpose: a zero-initialised
    ## result must never be reported as a successful execution.
    poLaunchFailed
      ## The executable could not be started.
    poCompleted
      ## The child ran to completion and its exit code was captured.
    poDeadlineExceeded
      ## The invocation outlived the deadline and was terminated.
    poOutputLimitExceeded
      ## The child produced more output than the configured bound (PROC-09).
    poSignalled
      ## The child was terminated by a signal.

  ProcessResult* = object
    ## The result of one bounded subprocess execution.
    outcome*: ProcessOutcome
    stdout*: string
    stderr*: string
    exitCode*: int
    signalled*: bool
    durationMs*: int
    childExited*: bool
      ## The direct child was reaped.
    stdoutClosed*: bool
      ## The stdout pipe reached end of file.
    stderrClosed*: bool
      ## The stderr pipe reached end of file.
    deadlineExpired*: bool
      ## The deadline was reached.
    outputLimitExceeded*: bool
      ## The configured output bound was reached.
    cleanupCompleted*: bool
      ## Every owned child was reaped and every descriptor was closed.
    descendantsSurvived*: bool
      ## A descendant of the owned group survived the cleanup (R07).
    supervisorOutcome*: string
      ## The outcome reported by an external supervisor, when one was used.
      ## It is empty when the invocation was not supervised.

const
  DefaultOutputLimit* = 1024 * 1024
    ## The default bound of the collected output, per stream.
  GraceMillis* = 500
    ## The bounded grace period of the post-termination drain.
  TerminationGraceMillis* = 60
    ## The pause between SIGTERM and SIGKILL of the owned group, in
    ## MILLISECONDS. ``posix.sleep`` takes seconds: the predecessor pause
    ## was therefore sixty SECONDS, not sixty milliseconds (R07).
  ReadChunkBytes* = 65536
    ## The size of one bounded read.

proc monotonicMillis*(): int64 =
  ## A monotonic clock reading in milliseconds.
  ##
  ## The wall clock may jump backwards, so it can never bound a deadline
  ## (PROC-02). The monotonic clock is unaffected by clock adjustments.
  getMonoTime().ticks.int64 div 1_000_000

proc sleepMillis*(millis: int) =
  ## Sleeps for a bounded period, in MILLISECONDS.
  ##
  ## ``posix.sleep`` takes SECONDS. The predecessor used it for a
  ## millisecond grace period, so every bounded pause became a pause of
  ## sixty SECONDS (R07).
  os.sleep(millis)
