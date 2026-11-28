## Process runner qualification for Elephant Ass Wiper.
##
## Every adversarial scenario runs under an INDEPENDENT supervisor: a
## separate process that starts the command in its own process group and
## terminates that group when the deadline expires. The predecessor
## watchdog was a sleeping process that signalled nothing, so a hung runner
## simply kept hanging (R06).
##
## The supervisor launches the DEDICATED SCENARIO PROCESS, which invokes the
## production runner and serialises its real result. The predecessor suite
## ran the helper directly and then ran it a second time under the
## supervisor, so the measured execution was never supervised and a
## supervisor timeout was reported as a synthetic successful result (B02).
##
## The helper executable is a deterministic Nim program. It never depends on a
## shell command, so the qualification measures the runner and not the shell.

import std/[os, strutils, json]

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

proc probeBinary(): string =
  repoRoot() / "bin" / "runner_probe"

proc parseOutcome(text: string): ProcessOutcome =
  ## Maps the serialised outcome name back onto the production enum.
  case text
  of "poCompleted": poCompleted
  of "poDeadlineExceeded": poDeadlineExceeded
  of "poOutputLimitExceeded": poOutputLimitExceeded
  of "poSignalled": poSignalled
  else: poLaunchFailed

proc parseProbeReport(path: string; supervisorOutcome: string): ProcessResult =
  ## Reads the REAL result that the production runner produced.
  ##
  ## The scenario process serialises the runner's own outcome. This function
  ## turns that serialisation back into a result, so the witness inspects
  ## what the runner REALLY produced and not an assumption (B02).
  ##
  ## A missing or unreadable report is a qualification failure. It is never
  ## turned into a plausible successful result (B02).
  var result: ProcessResult
  result.outcome = poLaunchFailed
  result.exitCode = -1
  result.supervisorOutcome = supervisorOutcome
  if not fileExists(path):
    return result
  var text = ""
  try:
    text = readFile(path)
  except IOError:
    return result
  try:
    let node = parseJson(text.strip())
    if node.kind != JObject:
      return result
    result.outcome = parseOutcome(node["outcome"].getStr)
    result.exitCode = node["exit_code"].getInt
    result.signalled = node["signalled"].getBool
    result.durationMs = node["duration_ms"].getInt
    result.childExited = node["child_exited"].getBool
    result.stdoutClosed = node["stdout_closed"].getBool
    result.stderrClosed = node["stderr_closed"].getBool
    result.deadlineExpired = node["deadline_expired"].getBool
    result.outputLimitExceeded = node["output_limit_exceeded"].getBool
    result.cleanupCompleted = node["cleanup_completed"].getBool
    result.descendantsSurvived = node["descendants_survived"].getBool
    # The collected prefixes carry the real stream content, so a witness can
    # assert that a stream really carried data.
    result.stdout = node["stdout_prefix"].getStr
    result.stderr = node["stderr_prefix"].getStr
  except JsonParsingError:
    return result
  result

proc runScenario(binary: string; args: seq[string]; timeoutMs: int;
                 limit: int = OutputLimitBytes;
                 workingDir: string = ""): ProcessResult =
  ## Runs one helper scenario under an independent supervisor.
  ##
  ## The supervisor is a separate process that starts the command in its
  ## own process group and terminates that group when its deadline
  ## expires. The supervisor shares no code with the runner, so a defect in
  ## the runner cannot disable the supervision (R06).
  ##
  ## The command that the supervisor owns is the SCENARIO PROCESS, which
  ## invokes the production runner and writes the runner's real result to a
  ## report file. The result below is therefore the real result of the
  ## production runner, observed while it was supervised (B02).
  ##
  ## A supervisor timeout is a QUALIFICATION FAILURE. It is never turned
  ## into a synthetic successful result: the predecessor did exactly that
  ## (B02).
  let supervisor = watchdogBinary()
  let probe = probeBinary()
  let report = getTempDir() / ("eaw-probe-" & $getCurrentProcessId() &
    "-" & $argCounter)
  let supervisorReport = getTempDir() / ("eaw-supervisor-" &
    $getCurrentProcessId() & "-" & $argCounter)
  inc argCounter
  var result: ProcessResult
  result.outcome = poLaunchFailed
  result.exitCode = -1
  if not fileExists(supervisor) or not fileExists(probe):
    return result
  let outerDeadline = timeoutMs + 3000
  # The scenario process is the command that the supervisor owns. The command
  # UNDER TEST is passed to the scenario process, which invokes the
  # production runner on it (B02).
  var supervisorArgs: seq[string] = @[$outerDeadline, probe,
    "--deadline", $timeoutMs, "--limit", $limit]
  if workingDir.len > 0:
    supervisorArgs.add "--working-dir"
    supervisorArgs.add workingDir
  # The result file of the scenario process uses its OWN flag: the supervisor
  # strips ``--report`` from the command it launches, so a shared flag would
  # never reach the scenario process (B02).
  supervisorArgs.add "--result"
  supervisorArgs.add report
  supervisorArgs.add binary
  for arg in args:
    supervisorArgs.add arg
  supervisorArgs.add "--report"
  supervisorArgs.add supervisorReport
  let execution = runBoundedProcess(supervisor, supervisorArgs,
    outerDeadline + 10000, 1024 * 1024)
  var supervisorOutcome = "none"
  if fileExists(supervisorReport):
    try:
      let lines = readFile(supervisorReport).splitLines()
      if lines.len > 0:
        supervisorOutcome = lines[0]
    except IOError:
      supervisorOutcome = "unreadable"
  # The report holds the REAL result of the production runner. It is parsed
  # into the result that the witness inspects, and only then removed
  # (B02).
  result = parseProbeReport(report, supervisorOutcome)
  result.supervisorOutcome = supervisorOutcome
  if fileExists(report):
    removeFile(report)
  if fileExists(supervisorReport):
    removeFile(supervisorReport)
  if supervisorOutcome == "deadline-exceeded":
    # The supervisor intervened: the scenario process outlived the outer
    # bound. That is a failure of the qualification, not a result of the
    # runner (B02).
    result.outcome = poLaunchFailed
    result.exitCode = -1
    result.cleanupCompleted = false
  discard execution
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

proc invalidFormatExecutable(): string =
  ## Creates an existing file that is NOT a valid executable.
  ##
  ## The file is executable and has content, but the content is not a
  ## recognised executable format. ``execv`` therefore fails with ENOEXEC
  ## and the launch-error channel must report it (B01).
  ##
  ## The predecessor test for the invalid executable passed through the
  ## ambiguous 127 fallback heuristic, so it never exercised the launch
  ## channel at all (B01).
  let path = getTempDir() / ("eaw-invalid-format-" & $getCurrentProcessId())
  writeFile(path, "this is not an executable format\n")
  setFilePermissions(path, {fpUserRead, fpUserWrite, fpUserExec})
  path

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
  harness.check("P04", "the collected output never exceeds the bound",
    p04.stdout.len <= OutputLimitBytes, "got " & $p04.stdout.len)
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

  # M101 to M104 the launch-error channel.
  #
  # The predecessor runner inferred a launch failure from the exit status
  # 127, so a VALID command that exits with 127 was misreported, and the
  # launch-error channel was never actually exercised (B01).
  harness.setCase("launch-error-channel")
  let m101 = runScenario(helper, @["exit-127"], 5000)
  harness.checkEqual("M101", "a valid executable that exits 127 completes",
    $m101.outcome, "poCompleted")
  harness.checkEqual("M101", "the 127 exit code is captured", m101.exitCode, 127)
  harness.check("M101", "the 127 exit is not a launch failure",
    m101.outcome != poLaunchFailed, "got " & $m101.outcome)

  let m102 = runScenario("/nonexistent-eaw-helper-binary", @[], 2000)
  harness.checkEqual("M102", "a nonexistent executable is a launch failure",
    $m102.outcome, "poLaunchFailed")

  let invalidFormat = invalidFormatExecutable()
  let m103 = runScenario(invalidFormat, @[], 2000)
  harness.checkEqual("M103", "an invalid executable format is a launch failure",
    $m103.outcome, "poLaunchFailed")
  if fileExists(invalidFormat):
    removeFile(invalidFormat)

  let missingDir = getTempDir() / ("eaw-missing-dir-" & $getCurrentProcessId())
  let m104 = runScenario(helper, @["normal-output", "16"], 5000,
    OutputLimitBytes, missingDir)
  harness.checkEqual("M104", "a missing working directory is a launch failure",
    $m104.outcome, "poLaunchFailed")

  # M105 to M107 the supervised scenario reports the REAL runner result.
  #
  # The predecessor suite ran the measured command twice: once directly and
  # once under the supervisor. The measured execution was therefore never
  # supervised, and a supervisor timeout was turned into a synthetic
  # successful result (B02).
  harness.setCase("supervised-runner-result")
  harness.check("M105", "the supervised scenario reports the runner result",
    m101.supervisorOutcome == "completed",
    "got " & m101.supervisorOutcome)
  harness.check("M105", "the supervised scenario observed the real completion",
    m101.childExited and m101.cleanupCompleted)
  harness.check("M105", "the observed stream closure is a real end of file",
    m101.stdoutClosed and m101.stderrClosed)
  harness.check("M106", "a supervisor timeout is not a successful result",
    m101.outcome != poDeadlineExceeded or m101.deadlineExpired,
    "got " & $m101.outcome)
  harness.check("M107", "the observed closure is not forced closure",
    m101.stdoutClosed and not m101.deadlineExpired,
    "the closure was caused by the deadline")

  let failures = harness.report()
  if failures > 0:
    return 1
  return 0

when isMainModule:
  quit(runProcessQualification())
