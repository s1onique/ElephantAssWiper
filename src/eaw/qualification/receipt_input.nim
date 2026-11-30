## The construction of the CI gate input from a qualification receipt.
##
## The receipt is translated into the facts that the PRODUCTION gate
## evaluates. The translation lives in the PRODUCTION tree, so that the CI
## executable and the receipt mutation controls apply the SAME translation
## to the SAME document.
##
## The predecessor implemented the translation TWICE: once in the CI
## executable and once in the qualification controls. The controls
## therefore qualified their OWN translation and never the translation that
## the continuous integration actually applies (B-R03).
##
## The module reads a receipt DOCUMENT. It never interprets the
## qualification with its own rules: the rules live in the gate module, and
## this module only assembles the observed facts.

import std/[json, tables]

import ./ci_gate
import ./validation

type
  ReceiptInputExpectation* = object
    ## The facts that the CALLER expects the receipt to carry.
    mode*: CiValidationMode
      ## The validation mode of the gate.
    expectedSubject*: string
      ## The subject identity that the receipt MUST carry.
    expectedRegistry*: string
      ## The registry identity that the receipt MUST carry.
    expectedTestedHead*: string
      ## The commit that the receipt MUST have tested.
    expectedOs*: string
      ## The operating system of the EXPECTED PRODUCER.
    expectedArch*: string
      ## The architecture of the EXPECTED PRODUCER.
    actualOs*: string
      ## The operating system of the host that validates the receipt.
    actualArch*: string
      ## The architecture of the host that validates the receipt.
    canonicalManifest*: seq[PublishedManifestEntry]
      ## The CANONICAL subject manifest of the checkout.
    subjectManifestMissing*: seq[string]
      ## The tracked inputs that the published manifest does not cover.

proc isHexadecimalDigest*(text: string): bool =
  ## True when the text is a lowercase hexadecimal SHA-256 digest.
  ##
  ## A LENGTH check alone accepts 64 arbitrary characters, and a forged
  ## digest must not satisfy the gate (B-R17).
  if text.len != 64:
    return false
  for ch in text:
    if not (ch in {'0' .. '9'} or ch in {'a' .. 'f'}):
      return false
  true

proc gateInputFromReceipt*(receipt: JsonNode;
                           expectation: ReceiptInputExpectation): CiGateInput =
  ## Builds the gate input from a receipt.
  ##
  ## The EXPECTED facts come from the CALLER, and they are NEVER derived
  ## from the receipt. A gate that compares a receipt with ITSELF
  ## establishes nothing (M1-F10).
  ##
  ## The EXECUTION RECORDS are validated by the CANONICAL validator, and
  ## the placement of every witness is validated by the CANONICAL
  ## placement validator. The translation never applies a weaker rule of
  ## its own (B-R03).
  var input: CiGateInput
  input.mode = expectation.mode
  input.platform = CiPlatform(expectedOs: expectation.expectedOs,
    expectedArch: expectation.expectedArch, actualOs: expectation.actualOs,
    actualArch: expectation.actualArch)
  input.expectedSubject = expectation.expectedSubject
  input.expectedRegistry = expectation.expectedRegistry
  input.expectedTestedHead = expectation.expectedTestedHead
  input.receiptStatus = if receipt.hasKey("status"): receipt["status"].getStr
                         else: ""
  input.mandatoryRequired = if receipt.hasKey("mandatory_witnesses_required"):
    receipt["mandatory_witnesses_required"].getInt else: 0
  input.mandatoryExecuted = if receipt.hasKey("mandatory_witnesses_executed"):
    receipt["mandatory_witnesses_executed"].getInt else: 0
  if receipt.hasKey("mandatory_witnesses_missing"):
    let missing = receipt["mandatory_witnesses_missing"]
    if missing.kind == JArray:
      for item in missing.items:
        input.mandatoryMissing.add(item.getStr)
    elif missing.kind == JInt and missing.getInt > 0:
      input.mandatoryMissing.add("the receipt reports " & $missing.getInt &
        " missing mandatory obligations")
  input.assertionCount = if receipt.hasKey("assertions_executed"):
    receipt["assertions_executed"].getInt else: 0
  input.receiptSubject = if receipt.hasKey("subject_sha256"):
    receipt["subject_sha256"].getStr else: ""
  if input.receiptSubject.len > 0 and
     not isHexadecimalDigest(input.receiptSubject):
    input.mandatoryMissing.add("the receipt carries a malformed subject identity")
  input.receiptSchema = if receipt.hasKey("schema_version"):
    receipt["schema_version"].getStr else: ""
  input.registryIdentity = if receipt.hasKey("registry_sha256"):
    receipt["registry_sha256"].getStr else: ""
  input.receiptTestedHead = if receipt.hasKey("tested_head"):
    receipt["tested_head"].getStr else: ""
  input.receiptSubjectAuthority = if receipt.hasKey("subject_authority"):
    receipt["subject_authority"].getStr else: ""
  if input.receiptSubjectAuthority != "git":
    input.mandatoryMissing.add("the receipt carries no Git subject authority")
  if receipt.hasKey("platform") and receipt["platform"].kind == JObject:
    let platform = receipt["platform"]
    let os = if platform.hasKey("os"): platform["os"].getStr else: ""
    let arch = if platform.hasKey("architecture"):
      platform["architecture"].getStr else: ""
    if os.len > 0 and arch.len > 0:
      input.receiptPlatform = os & "/" & arch
  # The EXECUTION RECORDS.
  var records: seq[JsonNode] = @[]
  if receipt.hasKey("execution_records") and
     receipt["execution_records"].kind == JArray:
    for record in receipt["execution_records"].items:
      records.add record
  let recordValidation = validateRecords(records)
  if not recordValidation.ok:
    for problem in recordValidation.problems:
      input.mandatoryMissing.add("the execution records: " & problem)
  let placement = evaluateWitnessPlacement(records)
  if not placement.ok:
    for problem in placement.problems:
      input.mandatoryMissing.add("the execution records: " & problem)
  # The MANDATORY COVERAGE. Record validity, witness placement and
  # mandatory coverage are THREE DIFFERENT properties: a collection of
  # individually valid, correctly placed, PASSING records need not contain
  # every mandatory witness.
  #
  # The reconciliation is the CANONICAL one, so that the gate and the
  # receipt generator apply the SAME rule (D-R02). The predecessor
  # translated the receipt without it, and a receipt that had every
  # execution record of one mandatory witness REMOVED passed the gate.
  var executedIds: seq[string] = @[]
  for record in records:
    if record.kind != JObject or not record.hasKey("witness_id"):
      continue
    let id = record["witness_id"].getStr
    if id notin executedIds:
      executedIds.add(id)
  let coverage = evaluateCoverage(executedIds)
  for id in coverage.missing:
    input.mandatoryMissing.add(id)
  # The MANDATORY SUITES.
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
  # The EXECUTABLE identities.
  var executableNames: seq[string] = @[]
  if receipt.hasKey("executables") and receipt["executables"].kind == JArray:
    for executable in receipt["executables"].items:
      if executable.kind != JObject:
        continue
      if not executable.hasKey("binary") or not executable.hasKey("sha256"):
        input.missingExecutables.add "an executable without an identity"
        continue
      let digest = executable["sha256"].getStr
      if not isHexadecimalDigest(digest):
        input.missingExecutables.add executable["binary"].getStr
        continue
      executableNames.add executable["binary"].getStr
  for binary in ["eaw", "gates", "receipt", "ci_gate", "test_unit",
                 "test_integration", "test_contract", "test_process",
                 "test_telemetry", "test_qualification", "tls_probe"]:
    if binary notin executableNames:
      input.absentExecutables.add binary
  # The PUBLISHED manifest and the CANONICAL manifest.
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
  input.canonicalManifest = expectation.canonicalManifest
  input.subjectManifestMissing = expectation.subjectManifestMissing
  input
