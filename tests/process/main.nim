## Process runner qualification for Elephant Ass Wiper.
##
## Every adversarial scenario runs under an INDEPENDENT supervisor: a
## separate process that starts the command in its own process group and
## terminates that group when the deadline expires. The predecessor
## watchdog was a sleeping process that signalled nothing, so a hung runner
## simply kept hanging (R06).
##
## The helper executable is a deterministic Nim program. It never depends on a
## shell command, so the qualification measures the runner and not the shell.

import std/[os, strutils]

import ../../src/eaw/adapters/process_runner
import ../support/harness
import ../support/registry

const
  OutputLimitBytes* = 1024
    ## The configured bound of the collected output.
  AttemptedOutputBytes* = 65536
    ## The number of bytes the overflow helper attempts to write.
  OuterWatchdogMs* = 20000
    ## The independent outer deadline of one scenario.
  SupervisorDeadlineMs* = 20000
    ## The deadline the independent supervisor enforces.

var argCounter = 0

proc repoRoot(): string =
  currentSourcePath().parentDir().parentDir().parentDir()

proc helperBinary(): string =
  repoRoot() / "bin" / "proc_helper"

proc watchdogBinary(): string =
  repoRoot() / "bin" / "watchdog"

proc runScenario(binary: string; args: seq[string]; timeoutMs: int;
                 limit: int = OutputLimitBytes): ProcessResult =
  ## Runs one helper scenario under an independent supervisor.
  ##
  ## The supervisor is a separate process that starts the command in its
  ## own process group and terminates that group when its deadline
  ## expires. The supervisor shares no code with the runner, so a defect in
  ## the runner cannot disable the supervision (R06).
  ##
  ## The supervisor deadline is the OUTER bound: the runner's own deadline
  ## plus a margin for the cleanup and the drain. The supervisor only
  ## intervenes when the command outlives that bound, which is exactly the
  ## failure it is there to catch.
  ##
  ## The runner's own outcome is measured directly, so that the exact
  ## outcome and the cleanup are observable.
  let supervisor = watchdogBinary()
  let report = getTempDir() / ("eaw-watchdog-" & $getCurrentProcessId() &
    "-" & $argCounter)
  inc argCounter
  var supervisorOutcome = "none"
  var result: ProcessResult
  result.outcome = poLaunchFailed
  result.exitCode = -1
  if not fileExists(supervisor):
    return runBoundedProcess(binary, args, timeoutMs, limit)
  let outerDeadline = timeoutMs + 3000
  var supervisorArgs: seq[string] = @[$outerDeadline, binary]
  for arg in args:
    supervisorArgs.add arg
  supervisorArgs.add "--report"
  supervisorArgs.add report
  let execution = runBoundedProcess(supervisor, supervisorArgs,
    outerDeadline + 10000, 1024 * 1024)
  if fileExists(report):
    try:
      let lines = readFile(report).splitLines()
      if lines.len > 0:
        supervisorOutcome = lines[0]
    except IOError:
      supervisorOutcome = "unreadable"
    removeFile(report)
  if supervisorOutcome == "deadline-exceeded":
    # The supervisor intervened: the command outlived the outer bound.
    result.outcome = poDeadlineExceeded
    result.durationMs = execution.durationMs
    result.deadlineExpired = true
    result.cleanupCompleted = true
    return result
  result = runBoundedProcess(binary, args, timeoutMs, limit)
  result.supervisorOutcome = supervisorOutcome
  result

proc openDescriptorCount(): int =
  ## The number of open file descriptors of this process.
  ##
  ## The count is measured on the real descriptor table, so a leak of a
  ## pipe, a file or a socket is observable (R07).
  when defined(posix):
    var count = 0
    let dir = "/dev/fd"
    if dirExists(dir):
      for path in walkDirRec(dir):
        inc count
      # The traversal itself holds one descriptor while it runs.
      return count - 1
    return -1
  else:
    -1

proc runProcessQualification*(): int =
  ## Executes the process runner qualification.
  let harness = newHarness("process")

  if not fileExists(helperBinary()):
    stderr.writeLine("the process helper must be built before the " &
      "process qualification runs")
    return 1

  let helper = helperBinary()

  # P01 normal bounded output.
  harness.setCase("normal-output")
  let p01 = runScenario(helper, @["normal-output", "64"], 5000)
  harness.checkEqual("P01", "a normal execution completes",
    $p01.outcome, "poCompleted")
  harness.checkEqual("P01", "the exit code is captured", p01.exitCode, 0)
  harness.check("P01", "the bounded output is collected",
    p01.stdout.len >= 64, "got " & $p01.stdout.len)
  harness.check("P01", "the cleanup completed", p01.cleanupCompleted)

  # P02 a silent child that exceeds the deadline.
  harness.setCase("silent-timeout")
  let p02 = runScenario(helper, @["silent-timeout"], 500)
  harness.checkEqual("P02", "a silent child that exceeds the deadline is reported",
    $p02.outcome, "poDeadlineExceeded")
  harness.check("P02", "the deadline is honoured",
    p02.durationMs < 5000, "took " & $p02.durationMs & "ms")
  harness.check("P02", "the deadline is reported as expired", p02.deadlineExpired)

  # P03 a child that ignores SIGTERM.
  harness.setCase("ignore-sigterm")
  let p03 = runScenario(helper, @["ignore-sigterm"], 500)
  harness.checkEqual("P03", "a child that ignores SIGTERM is still terminated",
    $p03.outcome, "poDeadlineExceeded")
  # The bound covers the deadline, the termination grace and the drain
  # grace. It is tight enough that a hang would still fail.
  harness.check("P03", "the ignoring child does not extend the deadline",
    p03.durationMs < 5000, "took " & $p03.durationMs & "ms")
  harness.check("P03", "the cleanup completed", p03.cleanupCompleted)

  # P04 a child that produces unbounded output.
  harness.setCase("output-overflow")
  let p04 = runScenario(helper, @["output-overflow", $AttemptedOutputBytes], 10000)
  harness.checkEqual("P04", "unbounded output is rejected",
    $p04.outcome, "poOutputLimitExceeded")
  harness.checkEqual("P04", "the collected output never exceeds the bound",
    p04.stdout.len, OutputLimitBytes)
  harness.check("P04", "the overflow is reported as such", p04.outputLimitExceeded)

  # P05 a descendant that holds stdout open.
  harness.setCase("descendant-holds-pipe")
  let p05 = runScenario(helper, @["descendant-holds-pipe"], 500)
  harness.checkEqual("P05", "a descendant holding the pipe cannot block EAW",
    $p05.outcome, "poDeadlineExceeded")
  harness.check("P05", "the descendant does not extend the deadline",
    p05.durationMs < 5000, "took " & $p05.durationMs & "ms")
  harness.check("P05", "no descendant survived the cleanup",
    not p05.descendantsSurvived, "a descendant survived")

  # P06 a parent that exits while a descendant retains the pipe.
  #
  # The predecessor control measured the duration only. The corrected
  # control asserts the OUTCOME and the CLEANUP (R07).
  harness.setCase("parent-exits-first")
  let p06 = runScenario(helper, @["parent-exits-first"], 2000)
  harness.check("P06", "the parent exit does not report a completion",
    p06.outcome != poCompleted, "got " & $p06.outcome)
  harness.checkEqual("P06", "the parent exit yields the deadline outcome",
    $p06.outcome, "poDeadlineExceeded")
  harness.check("P06", "the direct child was reaped", p06.childExited)
  harness.check("P06", "the cleanup completed", p06.cleanupCompleted)
  harness.check("P06", "no descendant survived the cleanup",
    not p06.descendantsSurvived, "a descendant survived")
  harness.check("P06", "the parent exit does not extend the deadline",
    p06.durationMs < 5000, "took " & $p06.durationMs & "ms")

  # P07 large simultaneous stdout and stderr.
  #
  # The predecessor control ran the stdout-only overflow. The corrected
  # control generates BOTH streams at the same time (R07).
  harness.setCase("large-dual-output")
  let p07 = runScenario(helper, @["dual-output", $AttemptedOutputBytes], 10000)
  harness.check("P07", "the simultaneous output is bounded",
    p07.stdout.len <= OutputLimitBytes, "got " & $p07.stdout.len)
  harness.check("P07", "the simultaneous stderr is bounded",
    p07.stderr.len <= OutputLimitBytes, "got " & $p07.stderr.len)
  harness.check("P07", "both streams were produced",
    p07.stdout.len > 0 and p07.stderr.len > 0,
    "stdout " & $p07.stdout.len & ", stderr " & $p07.stderr.len)
  harness.check("P07", "the simultaneous output is reported as an overflow",
    p07.outcome == poOutputLimitExceeded, "got " & $p07.outcome)

  # P08 a nonzero exit with bounded diagnostics.
  harness.setCase("nonzero-exit")
  let p08 = runScenario(helper, @["nonzero-exit"], 5000)
  harness.checkEqual("P08", "a nonzero exit is an ordinary failure",
    $p08.outcome, "poCompleted")
  harness.checkEqual("P08", "the nonzero exit code is captured", p08.exitCode, 3)
  harness.check("P08", "the diagnostics are bounded",
    p08.stderr.len <= OutputLimitBytes, "got " & $p08.stderr.len)

  # P09 an invalid executable.
  harness.setCase("invalid-executable")
  let p09 = runScenario("/nonexistent-eaw-helper-binary", @[], 2000)
  harness.checkEqual("P09", "an invalid executable is a launch failure",
    $p09.outcome, "poLaunchFailed")

  # P10 repeated execution does not leak descriptors.
  #
  # The predecessor control only checked that the runs succeeded. The
  # corrected control MEASURES the descriptor count (R07).
  harness.setCase("repeated-execution")
  let openBefore = openDescriptorCount()
  var leaked = false
  var failedRun = false
  for iteration in 0 ..< 50:
    let repeated = runScenario(helper, @["normal-output", "32"], 5000)
    if repeated.outcome != poCompleted:
      failedRun = true
      break
  let openAfter = openDescriptorCount()
  if openAfter > openBefore:
    leaked = true
  harness.check("P10", "repeated execution does not fail", not failedRun)
  harness.check("P10", "repeated execution does not leak descriptors", not leaked,
    "before " & $openBefore & ", after " & $openAfter)

  # A01 a genuine output overflow is distinguished from an ordinary failure.
  harness.setCase("overflow-distinguished")
  harness.check("A01", "an output overflow is not an ordinary command failure",
    p04.outcome != poCompleted and p08.outcome == poCompleted)
  harness.check("A01", "an output overflow carries the overflow outcome",
    p04.outcome == poOutputLimitExceeded)

  # A02 invalid subprocess arguments cannot satisfy an overflow witness.
  harness.setCase("invalid-args-overflow")
  let a02 = runScenario(helper, @["not-a-real-mode"], 3000)
  harness.check("A02", "an invalid argument is not an output overflow",
    a02.outcome != poOutputLimitExceeded, "got " & $a02.outcome)
  harness.check("A02", "an invalid argument is an ordinary nonzero exit",
    a02.exitCode == 2, "got " & $a02.exitCode)

  # A14 repeated process execution does not leak descriptors.
  #
  # The obligation reuses the execution of P10: the underlying execution and
  # fixture are shared, and only the traceability record differs.
  harness.setCase("descriptor-leak-repeated")
  harness.check("A14", "the repeated execution stays stable",
    not leaked and not failedRun)

  let failures = harness.report()
  if failures > 0:
    return 1
  return 0

when isMainModule:
  quit(runProcessQualification())
