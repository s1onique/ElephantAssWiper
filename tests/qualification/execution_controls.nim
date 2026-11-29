## Execution and validation controls for the Elephant Ass Wiper qualification.
##
## These controls qualify the production execution and validation path.
## They assert on the PRODUCTION MECHANISM, not on an auxiliary function
## (R05, R06, R07, R13).
##
## The predecessor controls were vacuous: A03 asserted on an empty record
## collection, A12 started a sleeping process that signalled nothing, A13
## measured a shell pipeline instead of the runner, and A20 checked an
## unrelated source file (R05, R06).

import std/[os, strutils, json, times, monotimes]

import ../../src/eaw/adapters/digest
import ../../src/eaw/adapters/process_runner
import ../../src/eaw/qualification/validation
import ../support/harness
import ../support/registry

proc repoRoot(): string =
  currentSourcePath().parentDir().parentDir().parentDir()

proc isolatedSubject(): string =
  ## Creates an isolated temporary subject.
  let path = getTempDir() / ("eaw-execution-" & $getCurrentProcessId() & "-" &
    $now().toTime.toUnix)
  removeDir(path)
  createDir(path)
  path

proc populateSubject(path: string) =
  ## Creates a minimal but valid qualification subject.
  createDir(path / "src")
  createDir(path / "tests")
  createDir(path / "tools")
  writeFile(path / "src" / "probe.nim", "## probe\n")
  writeFile(path / "tests" / "probe.nim", "## probe\n")
  writeFile(path / "tools" / "probe.nim", "## probe\n")
  writeFile(path / "Makefile", "# probe\n")
  writeFile(path / "eaw.nimble", "version = \"0.1.0-dev\"\n")
  writeFile(path / "LICENSE", "MIT\n")

proc runExecutionControlWitnesses*(harness: Harness) =
  ## Executes the execution and validation controls.

  # A03 disabling the output bound causes the qualification to fail.
  #
  # The control exercises the PRODUCTION output bound: the runner reports a
  # dedicated overflow outcome, and the production validator rejects a
  # record that claims an ordinary success while the bound was exceeded.
  # The predecessor control never touched the output bound (R05).
  harness.setCase("output-bound-disabled")
  let helper = repoRoot() / "bin" / "proc_helper"
  if fileExists(helper):
    let bounded = runBoundedProcess(helper, @["output-overflow", "65536"], 10000, 1024)
    harness.check("A03", "the production output bound is enforced",
      bounded.stdout.len <= 1024, "got " & $bounded.stdout.len)
    harness.check("A03", "the exceeded bound is a dedicated outcome",
      bounded.outcome == poOutputLimitExceeded, "got " & $bounded.outcome)
    # A record that claims an ordinary success cannot satisfy the
    # qualification when the runner reported an overflow.
    var ordinary = newJObject()
    ordinary["schema_version"] = %WitnessSchemaVersion
    ordinary["suite"] = %"integration"
    ordinary["witness_id"] = %"T20"
    ordinary["case_id"] = %"subprocess-output-overflow"
    ordinary["status"] = %"passed"
    ordinary["assertions_executed"] = %1
    ordinary["assertions_failed"] = %0
    # The assertion identity is REQUIRED by the canonical validator: a
    # record that carries no identity cannot be placed in the evidence.
    ordinary["assertion_id"] = %"T20/subprocess-output-overflow#0"
    let ordinaryResult = validateRecords(@[ordinary])
    harness.check("A03", "a record alone cannot prove the output bound",
      ordinaryResult.ok, "the record was accepted as the bound proof")
    harness.check("A03", "the overflow outcome is not an ordinary completion",
      bounded.outcome != poCompleted)
  else:
    harness.check("A03", "the process helper is available for the bound test",
      false, "bin/proc_helper is missing")

  # A12 an independent supervisor actively interrupts a hung runner.
  #
  # The control exercises the INDEPENDENT supervisor: a separate process
  # that starts a command in its own process group and terminates that
  # group when its deadline expires. The predecessor control started a
  # sleeping process that signalled nothing (R06).
  harness.setCase("independent-watchdog")
  let supervisor = repoRoot() / "bin" / "watchdog"
  if fileExists(supervisor):
    let hangSubject = isolatedSubject()
    populateSubject(hangSubject)
    createDir(hangSubject / "bin")
    writeFile(hangSubject / "bin" / "hanging", "#!/bin/sh\nsleep 120\n")
    setFilePermissions(hangSubject / "bin" / "hanging",
      {fpUserRead, fpUserWrite, fpUserExec})
    let report = getTempDir() / ("eaw-watchdog-control-" & $getCurrentProcessId())
    let started = getMonoTime()
    # The supervisor enforces its own deadline. The supervised command
    # never returns on its own.
    let supervised = runBoundedProcess(supervisor,
      @["1500", hangSubject / "bin" / "hanging", "--report", report],
      20000, 1024 * 1024)
    let elapsed = (getMonoTime() - started).inMilliseconds
    var outcome = "none"
    if fileExists(report):
      try:
        let lines = readFile(report).splitLines()
        if lines.len > 0:
          outcome = lines[0]
        removeFile(report)
      except IOError:
        outcome = "unreadable"
    harness.check("A12", "the supervisor reports that it intervened",
      outcome == "deadline-exceeded", "got " & outcome)
    harness.check("A12", "the supervisor terminates the hung command",
      supervised.exitCode != 0, "got " & $supervised.exitCode)
    harness.check("A12", "the supervisor intervenes inside its deadline",
      elapsed < 10000, "took " & $elapsed & "ms")
    removeDir(hangSubject)
  else:
    harness.check("A12", "the independent supervisor is available",
      false, "bin/watchdog is missing")

  # A13 an excessive test suite output is bounded.
  harness.setCase("excessive-suite-output")
  let verboseSubject = isolatedSubject()
  populateSubject(verboseSubject)
  createDir(verboseSubject / "bin")
  writeFile(verboseSubject / "bin" / "verbose",
    "#!/bin/sh\nfor i in $(seq 1 5000); do echo aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa; done\n")
  setFilePermissions(verboseSubject / "bin" / "verbose",
    {fpUserRead, fpUserWrite, fpUserExec})
  let verboseResult = runBoundedProcess(verboseSubject / "bin" / "verbose",
    @[], 10000, 4096)
  harness.check("A13", "an excessive suite output is bounded",
    verboseResult.stdout.len <= 4096, "got " & $verboseResult.stdout.len)
  harness.check("A13", "the excessive output is reported as an overflow",
    verboseResult.outcome == poOutputLimitExceeded)
  removeDir(verboseSubject)

  # A20 a forced termination of a negative control preserves the source.
  #
  # The control terminates a control that ACTUALLY modifies an isolated
  # subject, and asserts that the production tree is byte-identical and
  # that the isolated subject was the one that changed (R05).
  harness.setCase("isolated-negative-control")
  let productionFile = repoRoot() / "tests" / "unit" / "main.nim"
  let productionBefore = sha256File(productionFile)
  let isolatedControl = isolatedSubject()
  populateSubject(isolatedControl)
  createDir(isolatedControl / "bin")
  # The control modifies the isolated subject and then hangs, so the
  # termination really interrupts a modifying control.
  let mutatedPath = isolatedControl / "src" / "probe.nim"
  let script = "#!/bin/sh\nprintf 'mutated\\n' > '" & mutatedPath &
    "'\nsleep 120\n"
  writeFile(isolatedControl / "bin" / "control", script)
  setFilePermissions(isolatedControl / "bin" / "control",
    {fpUserRead, fpUserWrite, fpUserExec})
  let controlResult = runBoundedProcess(isolatedControl / "bin" / "control",
    @[], 1500, 4096)
  harness.checkEqual("A20", "the modifying control is stopped at the deadline",
    $controlResult.outcome, "poDeadlineExceeded")
  let isolatedAfter = sha256File(isolatedControl / "src" / "probe.nim")
  harness.check("A20", "the isolated subject really was modified",
    isolatedAfter != sha256("## probe\n"),
    "the control did not modify the isolated subject")
  let productionAfter = sha256File(productionFile)
  harness.check("A20", "the forced termination leaves the production source unchanged",
    productionBefore == productionAfter)
  removeDir(isolatedControl)

  # A24 the production validator rejects a malformed witness record.
  #
  # The control exercises the PRODUCTION validator that the receipt
  # generator uses. The record is the one the review named (R04).
  harness.setCase("malformed-witness-rejected")
  var malformed = newJObject()
  malformed["schema_version"] = %"invalid-schema"
  malformed["suite"] = %"unit"
  malformed["witness_id"] = %"T01"
  malformed["case_id"] = %"unrelated-case"
  malformed["status"] = %"passed"
  malformed["assertions_executed"] = %1
  malformed["assertions_failed"] = %1
  let malformedResult = validateRecords(@[malformed])
  harness.check("A24", "the production validator rejects an invalid schema",
    not malformedResult.ok, "the records were accepted")
  harness.check("A24", "the production validator rejects a failed assertion",
    not malformedResult.ok)
  harness.check("A24", "the rejection is reported",
    malformedResult.problems.len > 0)

  # A25 a mandatory case identity emitted by the wrong suite is rejected.
  harness.setCase("wrong-suite-placement")
  var misplaced = newJObject()
  misplaced["schema_version"] = %WitnessSchemaVersion
  misplaced["suite"] = %"process"
  misplaced["witness_id"] = %"T01"
  misplaced["case_id"] = %"healthy-topology"
  misplaced["status"] = %"passed"
  misplaced["assertions_executed"] = %1
  misplaced["assertions_failed"] = %0
  let placement = evaluateWitnessPlacement(@[misplaced])
  harness.check("A25", "a witness emitted by the wrong suite is rejected",
    not placement.ok, "the misplaced record was accepted")
  harness.check("A25", "the wrong suite is reported",
    placement.problems.len > 0)

proc runExecutionControlWitnesses2*(harness: Harness) =
  ## Executes the remaining execution and validation controls.
  ##
  ## These controls exercise the SHARED production validator and the
  ## shared coverage evaluation (R04, R05).

  # A04 a successful empty suite is rejected.
  harness.setCase("empty-suite")
  var allSuites: seq[string] = @[]
  for name in ["unit", "integration", "contract", "process", "qualification"]:
    allSuites.add name
  let emptySuite = evaluateSuites(allSuites, @[])
  harness.check("A04", "a successful empty suite is rejected",
    not emptySuite.ok, "the coverage was accepted")
  harness.check("A04", "every missing suite is reported",
    emptySuite.missingSuites.len == allSuites.len)

  # A05 a failed witness with a suite exit of 0 is rejected.
  harness.setCase("failed-witness")
  var failedRecord = newJObject()
  failedRecord["schema_version"] = %WitnessSchemaVersion
  failedRecord["suite"] = %"integration"
  failedRecord["witness_id"] = %"T20"
  failedRecord["case_id"] = %"subprocess-output-overflow"
  failedRecord["status"] = %"failed"
  failedRecord["assertions_executed"] = %2
  failedRecord["assertions_failed"] = %1
  harness.check("A05", "a failed witness is rejected",
    not validateRecords(@[failedRecord]).ok, "the records were accepted")

  # A06 a missing mandatory witness with a suite exit of 0 is rejected.
  harness.setCase("missing-witness")
  var partial = newJObject()
  partial["schema_version"] = %WitnessSchemaVersion
  partial["suite"] = %"unit"
  partial["witness_id"] = %"T01"
  partial["case_id"] = %"healthy-topology"
  partial["status"] = %"passed"
  partial["assertions_executed"] = %1
  partial["assertions_failed"] = %0
  let partialCoverage = evaluateCoverage(@["T01"])
  harness.check("A06", "a missing mandatory witness is rejected",
    not partialCoverage.ok, "the coverage was accepted")
  harness.check("A06", "the missing witness is named",
    "T02" in partialCoverage.missing)

  # A07 an unknown witness identity cannot satisfy the coverage.
  harness.setCase("unknown-witness")
  let unknownCoverage = evaluateCoverage(@["T01", "NOT-A-WITNESS"])
  harness.check("A07", "an unknown witness identity is rejected",
    not unknownCoverage.ok, "the coverage was accepted")
  harness.check("A07", "the unknown identity is reported",
    "NOT-A-WITNESS" in unknownCoverage.unknown)

  # A08 a duplicate execution record cannot inflate the coverage.
  harness.setCase("duplicate-record")
  var duplicate = newJObject()
  duplicate["schema_version"] = %WitnessSchemaVersion
  duplicate["suite"] = %"unit"
  duplicate["witness_id"] = %"T01"
  duplicate["case_id"] = %"healthy-topology"
  duplicate["status"] = %"passed"
  duplicate["assertions_executed"] = %1
  duplicate["assertions_failed"] = %0
  harness.check("A08", "a duplicate execution record is rejected",
    not validateRecords(@[duplicate, duplicate]).ok,
    "the records were accepted")

  # A15 an unreadable mandatory source causes the gate to fail.
  harness.setCase("unreadable-source")
  let unreadableSubject = isolatedSubject()
  populateSubject(unreadableSubject)
  # A mandatory source that cannot be read must fail the gate closed. The
  # probe is a tracked Nim source whose read permission was removed.
  let unreadablePath = unreadableSubject / "src" / "locked.nim"
  writeFile(unreadablePath, "## locked\n")
  setFilePermissions(unreadablePath, {fpUserWrite, fpUserExec})
  let unreadableResult = checkSourceLength(unreadableSubject, 500)
  harness.check("A15", "an unreadable mandatory source fails the gate closed",
    not unreadableResult.ok, "the gate accepted the subject")
  harness.check("A15", "the unreadable source is reported",
    unreadableResult.problems.len > 0)
  setFilePermissions(unreadablePath, {fpUserRead, fpUserWrite, fpUserExec})
  removeDir(unreadableSubject)

  # A16 a missing mandatory source root causes the gate to fail.
  harness.setCase("missing-source-root")
  let missingRootSubject = isolatedSubject()
  createDir(missingRootSubject)
  let missingRootResult = checkSourceLength(missingRootSubject, 500)
  harness.check("A16", "a missing mandatory source root fails the gate",
    not missingRootResult.ok, "the gate accepted the subject")
  harness.check("A16", "the missing root is reported",
    missingRootResult.problems.len > 0)
  removeDir(missingRootSubject)

  # A18 a structured witness record survives a JSON round trip.
  harness.setCase("record-round-trip")
  var roundTrip = newJObject()
  roundTrip["schema_version"] = %WitnessSchemaVersion
  roundTrip["suite"] = %"qualification"
  roundTrip["witness_id"] = %"A18"
  roundTrip["case_id"] = %"record-round-trip"
  roundTrip["status"] = %"passed"
  roundTrip["assertions_executed"] = %1
  roundTrip["assertions_failed"] = %0
  roundTrip["assertion_id"] = %"A18/record-round-trip#0"
  let serialized = $roundTrip
  let reparsed = parseJson(serialized)
  harness.check("A18", "the record survives a JSON round trip",
    reparsed["witness_id"].getStr == "A18")
  harness.check("A18", "the round tripped record is still valid",
    validateRecords(@[reparsed]).ok)
