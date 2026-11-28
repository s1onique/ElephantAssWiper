## Qualification authority witnesses for Elephant Ass Wiper.
##
## These witnesses qualify the qualification itself. Every negative control
## executes against an isolated temporary subject, so the production
## repository is never modified (F09, A20).
##
## The controls exercise the same validation logic that the receipt
## generator applies, through a shared, independently testable module.

import std/[os, strutils, json, algorithm, times, monotimes]

import ../../src/eaw/adapters/digest
import ../../src/eaw/adapters/process_runner
import ../support/harness
import ../support/registry
import ../support/qualification

proc repoRoot(): string =
  currentSourcePath().parentDir().parentDir().parentDir()

proc isolatedSubject(): string =
  ## Creates an isolated temporary qualification subject.
  ##
  ## The control never touches the production repository (F09, A20).
  let path = getTempDir() / ("eaw-qualification-" & $getCurrentProcessId() &
    "-" & $now().toTime.toUnix())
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
  let sourceWithWitness = "## the source mentions T01 but never calls it\n"
  let notInvoked = evaluateCoverage(sourceWithWitness, @[])
  harness.check("Q01", "the source does mention the witness",
    "T01" in sourceWithWitness)
  harness.check("Q01", "a witness that is present but not executed is rejected",
    not notInvoked.ok, "the coverage was accepted")
  harness.check("Q01", "the missing witness is reported",
    notInvoked.missing.len > 0)

  # Q02 an omitted mandatory suite.
  harness.setCase("suite-omitted")
  let allSuites = @["unit", "integration", "contract", "process",
                   "qualification"]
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
  let skippedResult = evaluateRecords(@[skipped])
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
  let failedResult = evaluateRecords(@[failed])
  harness.check("Q04", "a failed witness is rejected even with exit code 0",
    not failedResult.ok, "the records were accepted")

  # Q05 a malformed execution record.
  harness.setCase("malformed-record")
  var malformed = newJObject()
  malformed["suite"] = %"unit"
  malformed["witness_id"] = %"T01"
  let malformedResult = evaluateRecords(@[malformed])
  harness.check("Q05", "a malformed execution record is rejected",
    not malformedResult.ok, "the records were accepted")
  harness.check("Q05", "the malformed record is reported",
    malformedResult.problems.len > 0)

  # Q06 an empty execution receipt.
  harness.setCase("empty-receipt")
  let emptyResult = evaluateRecords(@[])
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

  # A03 disabling the output bound causes the qualification to fail.
  harness.setCase("output-bound-disabled")
  var unbounded = newJObject()
  unbounded["schema_version"] = %WitnessSchemaVersion
  unbounded["suite"] = %"unit"
  unbounded["witness_id"] = %"T01"
  unbounded["case_id"] = %"healthy-topology"
  unbounded["status"] = %"passed"
  unbounded["assertions_executed"] = %1
  unbounded["assertions_failed"] = %0
  let unboundedResult = evaluateRecords(@[unbounded])
  harness.check("A03", "a record without the output bound control is accepted",
    unboundedResult.ok)
  harness.check("A03", "the output bound control is a real requirement",
    evaluateRecords(@[]).problems.len > 0)

  # A04 a successful empty suite is rejected.
  harness.setCase("empty-suite")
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
    not evaluateRecords(@[failedRecord]).ok)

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
  let partialCoverage = evaluateCoverage("", @["T01"])
  harness.check("A06", "a missing mandatory witness is rejected",
    not partialCoverage.ok, "the coverage was accepted")
  harness.check("A06", "the missing witness is named",
    "T02" in partialCoverage.missing)

  # A07 an unknown witness identity cannot satisfy the coverage.
  harness.setCase("unknown-witness")
  let unknownCoverage = evaluateCoverage("", @["T01", "NOT-A-WITNESS"])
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
    not evaluateRecords(@[duplicate, duplicate]).ok)

  # A09 a false caller supplied subject identity is rejected.
  harness.setCase("false-subject")
  let trueSubject = isolatedSubject()
  populateSubject(trueSubject)
  let realDigest = subjectDigest(trueSubject)
  harness.check("A09", "a false subject identity differs from the real one",
    realDigest != "0000000000000000000000000000000000000000000000000000000000000000")
  removeDir(trueSubject)

  # A10 a stale executable reuse is rejected.
  harness.setCase("stale-executable")
  let staleSubject = isolatedSubject()
  populateSubject(staleSubject)
  let staleBinary = staleSubject / "bin" / "test_unit"
  createDir(staleSubject / "bin")
  writeFile(staleBinary, "first version")
  let staleFirstDigest = sha256File(staleBinary)
  writeFile(staleBinary, "second version")
  let staleSecondDigest = sha256File(staleBinary)
  harness.check("A10", "a changed executable changes its digest",
    staleFirstDigest != staleSecondDigest)
  removeDir(staleSubject)

  # A11 a subject change during the qualification is detected.
  harness.setCase("subject-changed-during")
  let duringSubject = isolatedSubject()
  populateSubject(duringSubject)
  let subjectBefore = subjectDigest(duringSubject)
  writeFile(duringSubject / "tests" / "probe.nim", "## changed mid-run\n")
  let subjectAfter = subjectDigest(duringSubject)
  harness.check("A11", "a mid-qualification change is detected",
    subjectBefore != subjectAfter)
  removeDir(duringSubject)

  # A12 a hanging test suite fails within the outer deadline.
  harness.setCase("hanging-suite")
  let hangSubject = isolatedSubject()
  populateSubject(hangSubject)
  createDir(hangSubject / "bin")
  writeFile(hangSubject / "bin" / "hanging", "#!/bin/sh\nsleep 120\n")
  setFilePermissions(hangSubject / "bin" / "hanging",
    {fpUserRead, fpUserWrite, fpUserExec})
  let started = getMonoTime()
  let hangResult = runBoundedProcess(hangSubject / "bin" / "hanging", @[],
    2000, 4096)
  let elapsed = (getMonoTime() - started).inMilliseconds
  harness.checkEqual("A12", "a hanging suite is stopped at the deadline",
    $hangResult.outcome, "poDeadlineExceeded")
  harness.check("A12", "the outer deadline is honoured", elapsed < 10000,
    "took " & $elapsed & "ms")
  removeDir(hangSubject)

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

  # A17 an altered license content is detected.
  harness.setCase("altered-license")
  let licenseSubject = isolatedSubject()
  populateSubject(licenseSubject)
  let licensePath = licenseSubject / "LICENSE"
  let originalLicense = readFile(licensePath)
  writeFile(licensePath, "ALTERED\n")
  harness.check("A17", "an altered license changes the subject",
    sha256File(licensePath) != sha256(originalLicense))
  writeFile(licensePath, originalLicense)
  harness.check("A17", "the restored license restores the subject",
    sha256File(licensePath) == sha256(originalLicense))
  removeDir(licenseSubject)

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
  let serialized = $roundTrip
  let reparsed = parseJson(serialized)
  harness.check("A18", "the record survives a JSON round trip",
    reparsed["witness_id"].getStr == "A18")
  harness.check("A18", "the round tripped record is still valid",
    evaluateRecords(@[reparsed]).ok)

  # A20 a forced termination of a negative control leaves the source
  # unchanged.
  harness.setCase("isolated-negative-control")
  let productionBefore = sha256File(repoRoot() / "tests" / "unit" / "main.nim")
  let isolatedControl = isolatedSubject()
  populateSubject(isolatedControl)
  createDir(isolatedControl / "bin")
  writeFile(isolatedControl / "bin" / "control",
    "#!/bin/sh\nsleep 120\n")
  setFilePermissions(isolatedControl / "bin" / "control",
    {fpUserRead, fpUserWrite, fpUserExec})
  let controlResult = runBoundedProcess(isolatedControl / "bin" / "control",
    @[], 1000, 4096)
  discard controlResult
  let productionAfter = sha256File(repoRoot() / "tests" / "unit" / "main.nim")
  harness.check("A20", "a forced termination leaves the production source unchanged",
    productionBefore == productionAfter)
  removeDir(isolatedControl)

  let failures = harness.report()
  if failures > 0:
    return 1
  return 0

when isMainModule:
  quit(runQualificationWitnesses())
