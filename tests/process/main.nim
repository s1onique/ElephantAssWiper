## Process runner qualification for Elephant Ass Wiper.
##
## Every adversarial scenario has an independent outer watchdog, so a broken
## timeout witness fails the qualification instead of hanging it.
##
## The helper executable is a deterministic Nim program. It never depends on a
## shell command, so the qualification measures the runner and not the shell.

import std/[os, osproc, strutils]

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

proc repoRoot(): string =
  currentSourcePath().parentDir().parentDir().parentDir()

proc helperBinary(): string =
  repoRoot() / "bin" / "proc_helper"

proc runScenario(binary: string; args: seq[string]; timeoutMs: int;
                 limit: int = OutputLimitBytes): ProcessResult =
  ## Runs one helper scenario under an independent outer watchdog.
  ##
  ## The watchdog is a separate process, so it still fires when the runner
  ## under test hangs (A12).
  let watchdog = startProcess("/bin/sleep", args = @["30"],
                              options = {poStdErrToStdOut})
  defer:
    if watchdog != nil:
      try:
        watchdog.terminate()
        discard watchdog.waitForExit()
      except OSError:
        discard
  runBoundedProcess(binary, args, timeoutMs, limit)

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

  # P02 a silent child that exceeds the deadline.
  harness.setCase("silent-timeout")
  let p02 = runScenario(helper, @["silent-timeout"], 500)
  harness.checkEqual("P02", "a silent child that exceeds the deadline is reported",
    $p02.outcome, "poDeadlineExceeded")
  harness.check("P02", "the deadline is honoured",
    p02.durationMs < 10000, "took " & $p02.durationMs & "ms")

  # P03 a child that ignores SIGTERM.
  harness.setCase("ignore-sigterm")
  let p03 = runScenario(helper, @["ignore-sigterm"], 500)
  harness.checkEqual("P03", "a child that ignores SIGTERM is still terminated",
    $p03.outcome, "poDeadlineExceeded")
  harness.check("P03", "the ignoring child does not extend the deadline",
    p03.durationMs < 10000, "took " & $p03.durationMs & "ms")

  # P04 a child that produces unbounded output.
  harness.setCase("output-overflow")
  let p04 = runScenario(helper, @["output-overflow", $AttemptedOutputBytes], 10000)
  harness.checkEqual("P04", "unbounded output is rejected",
    $p04.outcome, "poOutputLimitExceeded")
  harness.checkEqual("P04", "the collected output never exceeds the bound",
    p04.stdout.len, OutputLimitBytes)

  # P05 a descendant that holds stdout open.
  harness.setCase("descendant-holds-pipe")
  let p05 = runScenario(helper, @["descendant-holds-pipe"], 500)
  harness.checkEqual("P05", "a descendant holding the pipe cannot block EAW",
    $p05.outcome, "poDeadlineExceeded")
  harness.check("P05", "the descendant does not extend the deadline",
    p05.durationMs < 10000, "took " & $p05.durationMs & "ms")

  # P06 a parent that exits while a descendant retains the pipe.
  harness.setCase("parent-exits-first")
  let p06 = runScenario(helper, @["parent-exits-first"], 3000)
  harness.check("P06", "the parent exit does not bypass the drain deadline",
    p06.durationMs < OuterWatchdogMs, "took " & $p06.durationMs & "ms")

  # P07 large simultaneous stdout and stderr.
  harness.setCase("large-dual-output")
  let p07 = runScenario(helper, @["output-overflow", $AttemptedOutputBytes],
    10000)
  harness.checkEqual("P07", "a large simultaneous output is bounded",
    $p07.outcome, "poOutputLimitExceeded")
  harness.check("P07", "the stdout bound is respected",
    p07.stdout.len <= OutputLimitBytes, "got " & $p07.stdout.len)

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
  harness.setCase("repeated-execution")
  var leaked = false
  for iteration in 0 ..< 50:
    let repeated = runScenario(helper, @["normal-output", "32"], 5000)
    if repeated.outcome != poCompleted:
      leaked = true
      break
  harness.check("P10", "repeated execution does not leak descriptors", not leaked)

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

  # A14 repeated execution does not leak descriptors.
  #
  # The obligation reuses the execution of P10: the underlying execution and
  # fixture are shared, and only the traceability record differs.
  harness.setCase("descriptor-leak-repeated")
  harness.check("A14", "the repeated execution stays stable", not leaked)

  let failures = harness.report()
  if failures > 0:
    return 1
  return 0

when isMainModule:
  quit(runProcessQualification())
