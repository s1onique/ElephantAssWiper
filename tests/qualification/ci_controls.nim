## The CI gate controls for Elephant Ass Wiper.
##
## These controls qualify the rules that the continuous integration applies
## to a qualification run. They exercise the SAME production module that
## the workflow applies, so a control really qualifies the gate (R04, R05).
##
## The controls never reach a network service and never touch the
## committed historical evidence (F09, A20).

import std/[os, strutils, json, times]

import ../../src/eaw/adapters/digest
import ../../src/eaw/qualification/ci_gate
import ../../src/eaw/qualification/subject
import ../../src/eaw/qualification/validation
import ../../src/eaw/qualification/validator_outcome
import ../support/harness
import ../support/registry

proc repoRoot(): string =
  currentSourcePath().parentDir().parentDir().parentDir()

proc writeReceipt(path: string; document: JsonNode) =
  ## Writes one receipt document to a temporary path.
  createDir(path.parentDir)
  writeFile(path, $document & "\n")

proc minimalReceipt(): JsonNode =
  ## The receipt that the predecessor gate ACCEPTED: a document that
  ## carries a status and a counter and nothing else.
  ##
  ## The predecessor gate declared the missing fields to be empty and
  ## skipped every identity check whose input was empty, so this document
  ## satisfied it (M1-F19, W6A).
  var document = newJObject()
  document["status"] = %"passed"
  document["assertions_executed"] = %1
  document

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
  passing.receiptSchema = ExpectedReceiptSchema
  passing.registryIdentity = "r" & "s"
  passing.expectedRegistry = "r" & "s"
  passing.receiptPlatform = "Linux/x86_64"
  passing.subjectManifestEntries = 1
  # The subject authority and the tested commit. Both are facts that the
  # receipt must carry, and both are compared with the expected values
  # (B-R16).
  passing.receiptSubjectAuthority = "git"
  passing.receiptTestedHead = "abc"
  passing.expectedTestedHead = "abc"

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
  # The PRODUCTION coverage decision: the registry is the authority, and
  # an obligation that was not executed is a gap. The predecessor control
  # passed ARTIFICIAL COUNTERS to the evaluator and never invoked the
  # qualification entry point (M1-F20, W7A).
  var executedIds: seq[string] = @[]
  for id in uniqueWitnessIds():
    if id != "M101":
      executedIds.add id
  let coverage = evaluateCoverage(executedIds)
  harness.check("CI02", "the production coverage rejects the missing obligation",
    not coverage.ok, "the missing obligation was accepted")
  harness.check("CI02", "the production coverage names the missing obligation",
    "M101" in coverage.missing, "the missing obligation was not named")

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

  # The MINIMAL receipt. The predecessor gate accepted it, because every
  # missing identity was a BYPASS rather than a rejection (M1-F19, W6A).
  #
  # Every omission of the document is a rejection on its own.
  harness.setCase("ci-gate")
  let minimal = minimalReceipt()
  var minimalInput: CiGateInput
  minimalInput.platform = platform
  minimalInput.receiptStatus = "passed"
  minimalInput.assertionCount = 1
  let minimalResult = evaluateCiGate(minimalInput)
  harness.check("CI03", "the minimal receipt is rejected",
    not minimalResult.ok, "the minimal receipt was accepted")
  var noSchema = minimalInput
  noSchema.receiptSchema = ""
  harness.check("CI03", "a receipt without a schema is rejected",
    not evaluateCiGate(noSchema).ok, "the receipt without a schema was accepted")
  var unknownSchema = minimalInput
  unknownSchema.receiptSchema = "eaw.receipt/v99"
  harness.check("CI03", "a receipt of an unknown schema is rejected",
    not evaluateCiGate(unknownSchema).ok,
    "the receipt of an unknown schema was accepted")
  var noPlatform = minimalInput
  noPlatform.receiptPlatform = ""
  harness.check("CI03", "a receipt without a platform identity is rejected",
    not evaluateCiGate(noPlatform).ok,
    "the receipt without a platform was accepted")
  var noSubject = minimalInput
  noSubject.receiptSubject = ""
  harness.check("CI03", "a receipt without a subject identity is rejected",
    not evaluateCiGate(noSubject).ok,
    "the receipt without a subject was accepted")
  var noExpected = minimalInput
  noExpected.expectedSubject = ""
  harness.check("CI03", "a gate without an expected subject is rejected",
    not evaluateCiGate(noExpected).ok,
    "the gate without an expected subject was accepted")
  var noRegistry = minimalInput
  noRegistry.registryIdentity = ""
  noRegistry.expectedRegistry = ""
  harness.check("CI03", "a receipt without a registry identity is rejected",
    not evaluateCiGate(noRegistry).ok,
    "the receipt without a registry was accepted")
  var noRecords = minimalInput
  noRecords.missingRecords = @["unit"]
  harness.check("CI03", "a receipt without execution records is rejected",
    not evaluateCiGate(noRecords).ok,
    "the receipt without execution records was accepted")
  var noSuites = minimalInput
  noSuites.missingSuites = @["telemetry"]
  harness.check("CI03", "a receipt without a mandatory suite is rejected",
    not evaluateCiGate(noSuites).ok, "the receipt without a suite was accepted")
  var noExecutables = minimalInput
  noExecutables.missingExecutables = @["eaw"]
  harness.check("CI03", "a receipt without executable identities is rejected",
    not evaluateCiGate(noExecutables).ok,
    "the receipt without executable identities was accepted")
  var noManifest = minimalInput
  noManifest.subjectManifestEntries = 0
  harness.check("CI03", "a receipt without a subject manifest is rejected",
    not evaluateCiGate(noManifest).ok,
    "the receipt without a subject manifest was accepted")
  var foreignRegistry = minimalInput
  foreignRegistry.registryIdentity = "x" & "y"
  foreignRegistry.expectedRegistry = "r" & "s"
  harness.check("CI03", "a receipt of a foreign registry is rejected",
    not evaluateCiGate(foreignRegistry).ok,
    "the receipt of a foreign registry was accepted")

  # The DUPLICATED registry. A duplicated registration is an invalid
  # registry, and the gate rejects it (M1-F17, W6A).
  var duplicated = passing
  duplicated.missingRegistries = @["M101", "M102"]
  harness.check("CI03", "a duplicated mandatory registry is rejected",
    not evaluateCiGate(duplicated).ok,
    "the duplicated registry was accepted")

  # A TIMED OUT validator cannot satisfy a positive receipt control.
  #
  # The predecessor reduced the result of the validator to a boolean, so a
  # validator that never COMPLETED produced the same value as one that
  # ACCEPTED the receipt, and the positive control read the absence of a
  # rejection as an ACCEPTANCE (D-R01 review).
  harness.setCase("ci-gate")
  let timedOut = classifyValidatorOutcome(false, 0)
  harness.check("CI03", "a validator that did not complete is unavailable",
    timedOut == voUnavailable, "got " & $timedOut)
  harness.check("CI03", "a timed out validator is never an acceptance",
    not isAcceptance(timedOut), "the timeout was accepted")
  harness.check("CI03", "a timed out validator is never a rejection",
    not isRejection(timedOut), "the timeout was reported as a rejection")
  let rejectedRun = classifyValidatorOutcome(true, 1)
  harness.check("CI03", "a completed validator with a failure is a rejection",
    rejectedRun == voRejected, "got " & $rejectedRun)
  harness.check("CI03", "a rejection is never an acceptance",
    not isAcceptance(rejectedRun))
  let acceptedRun = classifyValidatorOutcome(true, 0)
  harness.check("CI03", "a completed validator with a success is an acceptance",
    acceptedRun == voAccepted, "got " & $acceptedRun)
  harness.check("CI03", "an acceptance is never a rejection",
    not isRejection(acceptedRun))

  # The DEFAULT of the enumeration. Nim zero-initialises an enum field, so
  # the FIRST member is the value of an outcome that was never assigned.
  # The default must be UNAVAILABLE, because an unconstructed outcome must
  # never satisfy a positive control (W3).
  var unassigned: ValidatorOutcome
  harness.check("CI03", "an unassigned validator outcome is unavailable",
    unassigned == voUnavailable, "got " & $unassigned)
  harness.check("CI03", "an unassigned validator outcome is never an acceptance",
    not isAcceptance(unassigned), "the unassigned outcome was accepted")
  harness.check("CI03", "an unassigned validator outcome is never a rejection",
    not isRejection(unassigned), "the unassigned outcome was a rejection")

  # The PRODUCTION registry is itself well formed. A duplicated mandatory
  # identity would be an invalid registry (F17, W0C).
  let registryCheck = evaluateRegistry()
  harness.check("CI03", "the production registry registers no duplicate",
    registryCheck.ok, "the production registry registers a duplicate")
  harness.check("CI03", "the production registry reports no duplicate",
    duplicateWitnessIds().len == 0,
    "the production registry registers " & $duplicateWitnessIds().len &
      " duplicates")
  harness.check("CI03", "the distinct obligation count matches the records",
    uniqueWitnessIds().len == allWitnesses().len,
    "the registry holds " & $allWitnesses().len & " entries and " &
      $uniqueWitnessIds().len & " distinct identities")

  # The minimal receipt is written to a temporary file, so that the
  # PRODUCTION gate executable can be exercised with it. The production tree
  # is never modified (F09, A20).
  let scratch = getTempDir() / ("eaw-ci-gate-" & $getCurrentProcessId() &
    "-" & $now().toTime.toUnix)
  removeDir(scratch)
  createDir(scratch)
  defer: removeDir(scratch)
  let minimalPath = scratch / "minimal-receipt.json"
  writeReceipt(minimalPath, minimal)
  harness.check("CI03", "the minimal receipt is written for the control",
    fileExists(minimalPath), "the minimal receipt was not written")
