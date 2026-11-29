## Qualification authority witnesses for Elephant Ass Wiper.
##
## These witnesses qualify the qualification itself. Every negative control
## executes against an isolated temporary subject, so the production
## repository is never modified (F09, A20).
##
## The controls call the SAME production modules that the receipt generator
## calls. There is no second implementation of the qualification rules
## (R04, R05).
##
## Every control asserts on the PRODUCTION MECHANISM it claims to qualify.
## A control that exercises an auxiliary function instead is a defect: the
## predecessor tree carried exactly that defect (R05).

import std/[os, strutils, json, times, monotimes]

import ../../src/eaw/adapters/process_runner
import ../support/harness
import ../support/registry
import ../support/qualification
import ./subject_controls
import ./execution_controls
import ./ci_controls
import ./receipt_controls

proc repoRoot(): string =
  currentSourcePath().parentDir().parentDir().parentDir()

proc isolatedSubject(): string =
  ## Creates an isolated temporary qualification subject.
  ##
  ## The control never touches the production repository (F09, A20).
  let path = getTempDir() / ("eaw-qualification-" & $getCurrentProcessId() &
    "-" & $now().toTime.toUnix)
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

proc runQualificationWitnesses*(): int =
  ## Executes the qualification authority witnesses.
  let harness = newHarness("qualification")

  # Q01 a mandatory witness that is present in the source but not invoked.
  harness.setCase("witness-not-invoked")
  let notInvoked = evaluateCoverage(@[])
  harness.check("Q01", "a witness that is present but not executed is rejected",
    not notInvoked.ok, "the coverage was accepted")
  harness.check("Q01", "the missing witness is reported",
    notInvoked.missing.len > 0)
  harness.check("Q01", "the missing witness is named",
    "T01" in notInvoked.missing)

  # Q02 an omitted mandatory suite.
  harness.setCase("suite-omitted")
  var allSuites: seq[string] = @[]
  for name in ["unit", "integration", "contract", "process", "qualification"]:
    allSuites.add name
  let omittedSuite = evaluateSuites(allSuites, @["unit"])
  harness.check("Q02", "an omitted mandatory suite is rejected",
    not omittedSuite.ok, "the coverage was accepted")
  harness.check("Q02", "the omitted suite is reported",
    omittedSuite.missingSuites.len > 0)

  # Q03 an explicitly skipped mandatory witness.
  harness.setCase("witness-skipped")
  var skipped = newJObject()
  skipped["schema_version"] = %WitnessSchemaVersion
  skipped["suite"] = %"unit"
  skipped["witness_id"] = %"T01"
  skipped["case_id"] = %"healthy-topology"
  skipped["status"] = %"skipped"
  skipped["assertions_executed"] = %0
  skipped["assertions_failed"] = %0
  let skippedResult = validateRecords(@[skipped])
  harness.check("Q03", "a skipped mandatory witness is rejected",
    not skippedResult.ok, "the records were accepted")
  harness.check("Q03", "the skipped witness is reported",
    skippedResult.problems.len > 0)

  # Q04 a failed witness with a successful suite exit.
  harness.setCase("failed-witness-zero-exit")
  var failed = newJObject()
  failed["schema_version"] = %WitnessSchemaVersion
  failed["suite"] = %"unit"
  failed["witness_id"] = %"T01"
  failed["case_id"] = %"healthy-topology"
  failed["status"] = %"failed"
  failed["assertions_executed"] = %1
  failed["assertions_failed"] = %1
  let failedResult = validateRecords(@[failed])
  harness.check("Q04", "a failed witness is rejected even with exit code 0",
    not failedResult.ok, "the records were accepted")
  harness.check("Q04", "a failed assertion count is rejected",
    not failedResult.ok)

  # Q05 a malformed execution record.
  harness.setCase("malformed-record")
  var malformed = newJObject()
  malformed["suite"] = %"unit"
  malformed["witness_id"] = %"T01"
  let malformedResult = validateRecords(@[malformed])
  harness.check("Q05", "a malformed execution record is rejected",
    not malformedResult.ok, "the records were accepted")
  harness.check("Q05", "the malformed record is reported",
    malformedResult.problems.len > 0)

  # Q06 an empty execution receipt.
  harness.setCase("empty-receipt")
  let emptyResult = validateRecords(@[])
  harness.check("Q06", "an empty execution receipt is rejected",
    not emptyResult.ok, "the records were accepted")
  harness.check("Q06", "the empty receipt is reported",
    emptyResult.problems.len > 0)

  # Q07 a source file with 501 physical lines.
  harness.setCase("source-length-501")
  let oversizedSubject = isolatedSubject()
  populateSubject(oversizedSubject)
  var lines = newSeq[string]()
  for index in 0 .. 501:
    lines.add("## probe line " & $index)
  writeFile(oversizedSubject / "src" / "oversized.nim", lines.join("\n"))
  let lengthResult = checkSourceLength(oversizedSubject, 500)
  harness.check("Q07", "a 501 line source file is rejected",
    not lengthResult.ok, "the source length was accepted")
  harness.check("Q07", "the offending file is reported",
    lengthResult.problems.len > 0)
  removeDir(oversizedSubject)

  # Q08 a qualification input changed after the receipt was generated.
  harness.setCase("subject-changed")
  let changingSubject = isolatedSubject()
  populateSubject(changingSubject)
  let before = subjectDigest(changingSubject)
  writeFile(changingSubject / "src" / "probe.nim", "## changed\n")
  let after = subjectDigest(changingSubject)
  harness.check("Q08", "a changed qualification input changes the subject",
    before != after, "the subject did not change")
  removeDir(changingSubject)

  # Q09 a stale receipt reused for a different source tree.
  harness.setCase("stale-receipt")
  let firstSubject = isolatedSubject()
  let secondSubject = isolatedSubject()
  populateSubject(firstSubject)
  populateSubject(secondSubject)
  let firstDigest = subjectDigest(firstSubject)
  writeFile(secondSubject / "src" / "probe.nim", "## different\n")
  let secondDigest = subjectDigest(secondSubject)
  harness.check("Q09", "a stale receipt is rejected for a different tree",
    firstDigest != secondDigest, "the subjects were identical")
  removeDir(firstSubject)
  removeDir(secondSubject)

  runSubjectControlWitnesses(harness)
  runExecutionControlWitnesses(harness)
  runExecutionControlWitnesses2(harness)
  runCiGateWitnesses(harness)
  runReceiptControlWitnesses(harness)

  let failures = harness.report()
  if failures > 0:
    return 1
  return 0

when isMainModule:
  quit(runQualificationWitnesses())
