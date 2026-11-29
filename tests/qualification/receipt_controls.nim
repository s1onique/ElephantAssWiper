## The receipt mutation controls for Elephant Ass Wiper.
##
## The controls qualify the authority of the qualification RECEIPT. They
## mutate a VALID receipt and require that the gate rejects the mutation.
##
## The predecessor controls used artificially MINIMAL input objects, so
## they proved that a document with nothing in it was rejected, and they
## proved nothing about a receipt that LOOKS valid. A structurally
## plausible corrupted receipt satisfied the predecessor gate (B-R17).
##
## The controls therefore operate on a receipt that the PRODUCTION gate
## accepts, and they mutate it in one documented way at a time. The
## controls never modify the committed historical evidence: the receipt is
## copied into a temporary directory first (F09, A20, B-R17).

import std/[os, strutils, json, times, options, tables]

import ../../src/eaw/adapters/digest
import ../../src/eaw/qualification/ci_gate
import ../../src/eaw/qualification/subject
import ../../src/eaw/qualification/platform
import ../../src/eaw/qualification/validation
import ../support/harness
import ../support/registry
import ./receipt_mutations

proc gateInputFor(receipt: JsonNode; mode: CiValidationMode;
                  expectedSubject: string; expectedRegistry: string;
                  expectedTestedHead: string;
                  expectedOs: string; expectedArch: string): CiGateInput =
  ## Builds the gate input from a receipt, exactly as the CI executable
  ## builds it.
  ##
  ## The construction lives HERE so that the controls exercise the
  ## PRODUCTION gate rules with the same facts that the tool supplies.
  var input: CiGateInput
  input.mode = mode
  # The EXPECTED PRODUCER is FIXED by the caller, and it is NOT derived
  # from the receipt. The aggregate mode compares the receipt with the
  # EXPECTED PRODUCER, and the local mode compares it with the ACTUAL
  # host. A receipt of a SWAPPED platform therefore disagrees with the
  # expectation and is rejected (B-R02).
  input.platform = CiPlatform(expectedOs: expectedOs, expectedArch: expectedArch,
    actualOs: observedOperatingSystem(), actualArch: observedArchitecture())
  input.receiptStatus = if receipt.hasKey("status"): receipt["status"].getStr
                         else: ""
  input.mandatoryRequired = if receipt.hasKey("mandatory_witnesses_required"):
    receipt["mandatory_witnesses_required"].getInt else: 0
  input.mandatoryExecuted = if receipt.hasKey("mandatory_witnesses_executed"):
    receipt["mandatory_witnesses_executed"].getInt else: 0
  if receipt.hasKey("mandatory_witnesses_missing") and
     receipt["mandatory_witnesses_missing"].kind == JArray:
    for item in receipt["mandatory_witnesses_missing"].items:
      input.mandatoryMissing.add item.getStr
  input.assertionCount = if receipt.hasKey("assertions_executed"):
    receipt["assertions_executed"].getInt else: 0
  input.receiptSubject = if receipt.hasKey("subject_sha256"):
    receipt["subject_sha256"].getStr else: ""
  input.expectedSubject = expectedSubject
  input.receiptSchema = if receipt.hasKey("schema_version"):
    receipt["schema_version"].getStr else: ""
  input.registryIdentity = if receipt.hasKey("registry_sha256"):
    receipt["registry_sha256"].getStr else: ""
  input.expectedRegistry = expectedRegistry
  input.receiptPlatform = ""
  if receipt.hasKey("platform") and receipt["platform"].kind == JObject:
    let platform = receipt["platform"]
    let os = if platform.hasKey("os"): platform["os"].getStr else: ""
    let arch = if platform.hasKey("architecture"):
      platform["architecture"].getStr else: ""
    if os.len > 0 and arch.len > 0:
      input.receiptPlatform = os & "/" & arch
  input.receiptTestedHead = if receipt.hasKey("tested_head"):
    receipt["tested_head"].getStr else: ""
  input.receiptSubjectAuthority = if receipt.hasKey("subject_authority"):
    receipt["subject_authority"].getStr else: ""
  input.expectedTestedHead = expectedTestedHead
  # The EXECUTION RECORDS are validated by the CANONICAL validator.
  var records: seq[JsonNode] = @[]
  var recordIdentities: seq[string] = @[]
  if receipt.hasKey("execution_records") and
     receipt["execution_records"].kind == JArray:
    for record in receipt["execution_records"].items:
      records.add record
      if record.kind != JObject or not record.hasKey("witness_id"):
        continue
      let id = record["witness_id"].getStr
      if id notin recordIdentities:
        recordIdentities.add id
  let validation = validateRecords(records)
  if not validation.ok:
    for problem in validation.problems:
      input.mandatoryMissing.add("the execution records: " & problem)
  let placement = evaluateWitnessPlacement(records)
  if not placement.ok:
    for problem in placement.problems:
      input.mandatoryMissing.add("the execution records: " & problem)
  for id in uniqueWitnessIds():
    if id notin recordIdentities:
      input.mandatoryMissing.add id
  # The SUITES. A missing exit status is NOT a passing suite.
  var reportedSuites: seq[string] = @[]
  var recordsBySuite = initTable[string, int]()
  if receipt.hasKey("suites") and receipt["suites"].kind == JArray:
    for suite in receipt["suites"].items:
      let name = if suite.hasKey("suite"): suite["suite"].getStr else: "unknown"
      reportedSuites.add name
      if not suite.hasKey("exit_code"):
        input.suiteFailures.add(name & " (no exit status)")
      elif suite["exit_code"].getInt != 0:
        input.suiteFailures.add name
      let count = if suite.hasKey("records"): suite["records"].getInt else: 0
      recordsBySuite[name] = count
  for name in ["unit", "integration", "contract", "process", "telemetry",
               "qualification"]:
    if name notin reportedSuites:
      input.missingSuites.add name
    elif recordsBySuite[name] == 0:
      input.missingRecords.add name
  # The EXECUTABLES. A digest of 64 NON HEXADECIMAL characters is not a
  # digest.
  var executableNames: seq[string] = @[]
  if receipt.hasKey("executables") and receipt["executables"].kind == JArray:
    for executable in receipt["executables"].items:
      if executable.kind != JObject:
        continue
      if not executable.hasKey("binary") or not executable.hasKey("sha256"):
        input.missingExecutables.add "an executable without an identity"
        continue
      let digest = executable["sha256"].getStr
      var hexadecimal = digest.len == 64
      if hexadecimal:
        for ch in digest:
          if not (ch in {'0' .. '9'} or ch in {'a' .. 'f'}):
            hexadecimal = false
            break
      if not hexadecimal:
        input.missingExecutables.add executable["binary"].getStr
        continue
      executableNames.add executable["binary"].getStr
  for binary in ["eaw", "gates", "receipt", "ci_gate", "test_unit",
                 "test_integration", "test_contract", "test_process",
                 "test_telemetry", "test_qualification"]:
    if binary notin executableNames:
      input.absentExecutables.add binary
  # The PUBLISHED manifest and the CANONICAL manifest. The comparison
  # lives in the PRODUCTION gate, so that the tool and the controls apply
  # the same rule (B-R16).
  if receipt.hasKey("subject_manifest") and
     receipt["subject_manifest"].kind == JArray:
    input.subjectManifestEntries = receipt["subject_manifest"].len
    for entry in receipt["subject_manifest"].items:
      if entry.kind != JObject or not entry.hasKey("path"):
        input.publishedManifest.add(PublishedManifestEntry(path: "",
          mode: "", digest: ""))
        continue
      input.publishedManifest.add(PublishedManifestEntry(
        path: entry["path"].getStr,
        mode: (if entry.hasKey("mode"): entry["mode"].getStr else: ""),
        digest: (if entry.hasKey("digest"): entry["digest"].getStr else: "")))
  let manifest = subjectManifest(repoRoot())
  if manifest.authority == saGit:
    for entry in manifest.entries:
      input.canonicalManifest.add(PublishedManifestEntry(path: entry.path,
        mode: entry.mode, digest: entry.digest))
  input

type
  ReceiptMutation = enum
    ## The documented mutations of a valid receipt.
    rmManifestUnrelatedPath
    rmManifestChangedDigest
    rmManifestDuplicatedPath
    rmWitnessFailedStatus
    rmWitnessChangedSuite
    rmAssertionIdentityRemoved
    rmAssertionIdentityDuplicated
    rmSuiteExitStatusRemoved
    rmExecutableIdentityRemoved
    rmInvalidHexadecimalDigest
    rmChangedTestedHead
    rmRemovedSubjectAuthority
    rmForgedSummaryCounters
    rmSwappedProducerPlatform

proc applyMutation(receipt: var JsonNode; mutation: ReceiptMutation) =
  ## Applies ONE documented mutation to a receipt.
  case mutation
  of rmManifestUnrelatedPath:
    mutateManifestPath(receipt, "unrelated.txt")
  of rmManifestChangedDigest:
    mutateManifestDigest(receipt)
  of rmManifestDuplicatedPath:
    duplicateManifestPath(receipt)
  of rmWitnessFailedStatus:
    mutateWitnessStatus(receipt)
  of rmWitnessChangedSuite:
    mutateWitnessSuite(receipt)
  of rmAssertionIdentityRemoved:
    removeAssertionIdentity(receipt)
  of rmAssertionIdentityDuplicated:
    duplicateAssertionIdentity(receipt)
  of rmSuiteExitStatusRemoved:
    removeSuiteExitStatus(receipt)
  of rmExecutableIdentityRemoved:
    removeExecutableIdentity(receipt)
  of rmInvalidHexadecimalDigest:
    mutateSubjectDigest(receipt)
  of rmChangedTestedHead:
    mutateTestedHead(receipt)
  of rmRemovedSubjectAuthority:
    removeSubjectAuthority(receipt)
  of rmForgedSummaryCounters:
    forgeSummaryCounters(receipt)
  of rmSwappedProducerPlatform:
    swapPlatforms(receipt)

proc runReceiptControlWitnesses*(harness: Harness) =
  ## Executes the receipt mutation controls.
  ##
  ## The controls mutate a VALID receipt and require that the gate rejects
  ## the mutation. A control that cannot obtain a valid receipt is
  ## REPORTED and not silently skipped, so that a missing evidence file
  ## never hides a broken gate.
  let (available, receipt, detail) = syntheticReceipt()
  harness.setCase("ci-gate")
  harness.check("CI03", "the committed receipt is available", available, detail)
  if not available:
    return
  # The receipt of the committed evidence belongs to the PREVIOUS
  # amendment, so its subject does not match the current checkout. The
  # controls therefore compare the MUTATED receipt against the SAME
  # receipt, and they require that the mutation introduces a NEW rejection.
  #
  # The baseline is the receipt as it is: the subject, the registry and
  # the platform are supplied as the receipt reports them, so that the
  # ONLY difference between the baseline and a mutation is the mutation.
  let producerOs = if receipt.hasKey("platform") and
                     receipt["platform"].kind == JObject and
                     receipt["platform"].hasKey("os"):
                     receipt["platform"]["os"].getStr else: ""
  let producerArch = if receipt.hasKey("platform") and
                       receipt["platform"].kind == JObject and
                       receipt["platform"].hasKey("architecture"):
                       receipt["platform"]["architecture"].getStr else: ""
  let baselineInput = gateInputFor(receipt, cvmAggregate,
    receipt["subject_sha256"].getStr, receipt["registry_sha256"].getStr,
    receipt["tested_head"].getStr, producerOs, producerArch)
  let baseline = evaluateCiGate(baselineInput)
  harness.check("CI03", "the unmutated receipt passes the gate",
    baseline.ok, "the baseline was rejected: " & baseline.problems.join("; "))

  template rejects(control: string; witness: string; description: string;
                   mutation: ReceiptMutation): untyped =
    ## Requires that the mutation is rejected by the gate.
    ##
    ## The control identity is the DOCUMENTED control of the amendment, and
    ## the witness identity is the EXISTING mandatory obligation that the
    ## control qualifies. The framework is not expanded: the mutation
    ## controls reuse the obligations that already describe the property
    ## that the mutation violates (W5, W6).
    ##
    ## The receipt is DEEP COPIED before the mutation. A ``JsonNode`` is a
    ## reference, so a mutation that operated on the shared document would
    ## contaminate every later control.
    block:
      var mutated = parseJson($receipt)
      applyMutation(mutated, mutation)
      let mutatedInput = gateInputFor(mutated, cvmAggregate,
        receipt["subject_sha256"].getStr, receipt["registry_sha256"].getStr,
        receipt["tested_head"].getStr, producerOs, producerArch)
      let mutatedResult = evaluateCiGate(mutatedInput)
      harness.check(witness, control & ": " & description,
        not mutatedResult.ok, "the mutation was accepted")

  # RC01 the published manifest is replaced with one unrelated path.
  rejects("RC01", "CI03",  "manifest with one unrelated path is rejected",
    rmManifestUnrelatedPath)

  # RC02 the digest of one manifest entry is changed.
  rejects("RC02", "CI03",  "changed manifest content digest is rejected",
    rmManifestChangedDigest)

  # RC03 a manifest path is duplicated.
  rejects("RC03", "CI03",  "duplicated manifest path is rejected",
    rmManifestDuplicatedPath)

  # RC04 a witness status becomes failed.
  rejects("RC04", "CI03",  "failed witness status is rejected",
    rmWitnessFailedStatus)

  # RC05 the suite of a witness changes.
  rejects("RC05", "CI03",  "changed witness suite is rejected",
    rmWitnessChangedSuite)

  # RC06 the assertion identity of a witness is removed.
  rejects("RC06", "CI03",  "removed assertion identity is rejected",
    rmAssertionIdentityRemoved)

  # RC07 an assertion identity is duplicated.
  rejects("RC07", "CI03",  "duplicated assertion identity is rejected",
    rmAssertionIdentityDuplicated)

  # RC08 the exit status of a suite is removed.
  rejects("RC08", "CI03",  "removed suite exit status is rejected",
    rmSuiteExitStatusRemoved)

  # RC09 the identity of a test executable is removed.
  rejects("RC09", "CI03",  "removed test executable identity is rejected",
    rmExecutableIdentityRemoved)

  # RC10 the subject digest is replaced with invalid hexadecimal.
  rejects("RC10", "CI05",  "digest of invalid hexadecimal is rejected",
    rmInvalidHexadecimalDigest)

  # RC11 the tested commit changes.
  rejects("RC11", "CI05",  "changed tested HEAD is rejected",
    rmChangedTestedHead)

  # RC12 the Git subject authority is removed.
  rejects("RC12", "CI05",  "removed Git subject authority is rejected",
    rmRemovedSubjectAuthority)

  # RC13 the summary counters are forged.
  rejects("RC13", "CI03", "forged summary counters are rejected",
    rmForgedSummaryCounters)

  # RC14 a genuine receipt of a REMOTE producer is validated from a
  # DIFFERENT host. The receipt of the committed evidence was produced on
  # Darwin ARM64, and the controls run on whichever host executes them.
  # The aggregate mode accepts it, because the producer is what matters
  # (B-R02).
  harness.setCase("ci-gate")
  let remoteInput = gateInputFor(receipt, cvmAggregate,
    receipt["subject_sha256"].getStr, receipt["registry_sha256"].getStr,
    receipt["tested_head"].getStr, producerOs, producerArch)
  let remoteResult = evaluateCiGate(remoteInput)
  harness.check("CI04",
    "a genuine remote producer receipt is accepted in the aggregate mode",
    remoteResult.ok, "the remote receipt was rejected: " &
      remoteResult.problems.join("; "))
  # The LOCAL mode rejects the same receipt, because the receipt was not
  # produced on the validating host.
  let localInput = gateInputFor(receipt, cvmLocal,
    receipt["subject_sha256"].getStr, receipt["registry_sha256"].getStr,
    receipt["tested_head"].getStr, producerOs, producerArch)
  let localResult = evaluateCiGate(localInput)
  harness.check("CI04",
    "the local mode rejects a receipt of a foreign producer",
    not localResult.ok or
      receipt["platform"]["os"].getStr == observedOperatingSystem(),
    "the local mode accepted a receipt of a foreign producer")

  # RC15 the platform of the receipt is swapped.
  rejects("RC15", "CI04",  "swapped producer platform is rejected",
    rmSwappedProducerPlatform)
