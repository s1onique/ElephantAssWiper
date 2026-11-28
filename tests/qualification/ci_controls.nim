## The CI gate controls for Elephant Ass Wiper.
##
## These controls qualify the rules that the continuous integration applies
## to a qualification run. They exercise the SAME production module that
## the workflow applies, so a control really qualifies the gate (R04, R05).
##
## The controls never reach a network service and never touch the
## committed historical evidence (F09, A20).

import std/[os, strutils, json]

import ../../src/eaw/adapters/digest
import ../../src/eaw/qualification/ci_gate
import ../../src/eaw/qualification/subject
import ../../src/eaw/qualification/validation
import ../support/harness
import ../support/registry

proc repoRoot(): string =
  currentSourcePath().parentDir().parentDir().parentDir()

proc runCiGateWitnesses*(harness: Harness) =
  ## Executes the CI gate controls.
  let platform = CiPlatform(expectedOs: "Linux", expectedArch: "x86_64",
    actualOs: "Linux", actualArch: "x86_64")

  # A run that satisfies every rule.
  var passing: CiGateInput
  passing.platform = platform
  passing.receiptStatus = "passed"
  passing.mandatoryRequired = 144
  passing.mandatoryExecuted = 144
  passing.assertionCount = 600
  passing.receiptSubject = "a" & "b"
  passing.expectedSubject = "a" & "b"

  # CI01 an incorrect expected architecture is rejected.
  harness.setCase("ci-gate")
  var wrongArch = passing
  wrongArch.platform = CiPlatform(expectedOs: "Linux", expectedArch: "x86_64",
    actualOs: "Linux", actualArch: "aarch64")
  let wrongArchResult = evaluateCiGate(wrongArch)
  harness.check("CI01", "an incorrect architecture is rejected",
    not wrongArchResult.ok, "the incorrect architecture was accepted")
  harness.check("CI01", "the incorrect architecture is reported",
    wrongArchResult.problems.len > 0)

  # CI02 a missing mandatory witness fails the qualification entry.
  var missingWitness = passing
  missingWitness.mandatoryMissing = @["M101"]
  missingWitness.mandatoryExecuted = 143
  let missingResult = evaluateCiGate(missingWitness)
  harness.check("CI02", "a missing mandatory witness is rejected",
    not missingResult.ok, "the missing witness was accepted")
  harness.check("CI02", "the missing witness is reported",
    missingResult.problems.len > 0)

  # CI03 an invalid receipt cannot produce a successful gate.
  var invalidReceipt = passing
  invalidReceipt.receiptStatus = "failed"
  let invalidResult = evaluateCiGate(invalidReceipt)
  harness.check("CI03", "a failed receipt is rejected",
    not invalidResult.ok, "the failed receipt was accepted")
  var emptyReceipt = passing
  emptyReceipt.assertionCount = 0
  let emptyResult = evaluateCiGate(emptyReceipt)
  harness.check("CI03", "a receipt without an assertion is rejected",
    not emptyResult.ok, "the empty receipt was accepted")
  var failedSuite = passing
  failedSuite.suiteFailures = @["process"]
  let suiteResult = evaluateCiGate(failedSuite)
  harness.check("CI03", "a failed suite is rejected",
    not suiteResult.ok, "the failed suite was accepted")

  # CI04 a failed mandatory platform cannot produce a success.
  var failedPlatform = passing
  failedPlatform.platform = CiPlatform(expectedOs: "Linux",
    expectedArch: "x86_64", actualOs: "Darwin", actualArch: "x86_64")
  let platformResult = evaluateCiGate(failedPlatform)
  harness.check("CI04", "a failed mandatory platform is rejected",
    not platformResult.ok, "the failed platform was accepted")

  # CI05 a receipt of a different subject is rejected.
  var otherSubject = passing
  otherSubject.receiptSubject = "c" & "d"
  otherSubject.expectedSubject = "a" & "b"
  let subjectResult = evaluateCiGate(otherSubject)
  harness.check("CI05", "a receipt of a different subject is rejected",
    not subjectResult.ok, "the other receipt was accepted")
  harness.check("CI05", "the other subject is reported",
    subjectResult.problems.len > 0)

  # CI06 an ordinary run does not modify the committed evidence.
  #
  # The committed historical receipt is byte identical before and after the
  # control. The control never writes to it (F09, R11).
  let historical = repoRoot() / ".factory" / "evidence" /
    "ACT-EAW-M0-FOUNDATION-CORRECTION-01" / "09-test-receipt.json"
  if fileExists(historical):
    let before = sha256File(historical)
    let manifest = subjectManifest(repoRoot())
    let subject = subjectDigestOf(manifest)
    let after = sha256File(historical)
    harness.check("CI06", "the ordinary run does not modify the committed receipt",
      before == after, "the committed receipt was modified")
    harness.check("CI06", "the ordinary run yields a subject of its own",
      subject.len == 64, "the subject is not a content digest")
  else:
    harness.check("CI06", "the committed historical receipt is present",
      false, "the committed receipt is missing")

  # The passing run is accepted. The gate therefore discriminates, and it
  # does not reject every input.
  let passingResult = evaluateCiGate(passing)
  harness.check("CI01", "a complete run passes the gate",
    passingResult.ok, "the complete run was rejected")
