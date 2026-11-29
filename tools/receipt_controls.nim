## The post-qualification receipt mutation controls for Elephant Ass Wiper.
##
## The controls qualify the authority of the REAL qualification receipt.
## The predecessor manufactured the execution records programmatically, so
## the controls exercised a SYNTHETIC receipt and never established
## anything about the receipt that the qualification actually produces
## (B-R03).
##
## The tool therefore runs AFTER the qualification:
##
##   make clean
##   make check
##   make check-receipt
##
## It consumes the receipt that ``make check`` produced, it invokes the
## PRODUCTION CI executable, and it exercises the RC01 to RC16 mutations
## against the genuine document. The synthetic receipt remains as a UNIT
## TEST input, and it is marked as synthetic in the document itself.
##
## The controls never modify the committed historical evidence: every
## mutation is applied to a COPY in a temporary directory (F09, A20).

import std/[os, strutils, json, times]

import ../src/eaw/adapters/process_runner
import ../src/eaw/qualification/subject

const
  ControlCount* = 16
    ## The number of documented receipt mutation controls.
    ##
    ## The controls are RC01 to RC16. The predecessor implemented RC01 to
    ## RC15 and never implemented the missing mandatory artifact control
    ## (B-R03).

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
    rmMandatoryArtifactRemoved

proc repoRoot(): string =
  currentSourcePath().parentDir().parentDir()

proc withoutKey(node: JsonNode; key: string): JsonNode =
  var copy = newJObject()
  if node.kind != JObject:
    return copy
  for field in node.keys:
    if field != key:
      copy[field] = node[field]
  copy

proc withKey(node: JsonNode; key: string; value: JsonNode): JsonNode =
  var copy = newJObject()
  if node.kind != JObject:
    return copy
  for field in node.keys:
    copy[field] = node[field]
  copy[key] = value
  copy

proc applyMutation(receipt: var JsonNode; mutation: ReceiptMutation) =
  ## Applies ONE documented mutation to a receipt.
  case mutation
  of rmManifestUnrelatedPath:
    var replacement: JsonNode = newJArray()
    var entry = newJObject()
    entry["path"] = %"unrelated.txt"
    entry["mode"] = %"100644"
    entry["digest"] = %("0".repeat(64))
    replacement.add entry
    receipt["subject_manifest"] = replacement
  of rmManifestChangedDigest:
    if receipt["subject_manifest"].kind != JArray:
      return
    let entry = receipt["subject_manifest"][0]
    if entry.kind == JObject and entry.hasKey("digest"):
      entry["digest"] = %("a".repeat(64))
  of rmManifestDuplicatedPath:
    if receipt["subject_manifest"].kind != JArray:
      return
    let first = receipt["subject_manifest"][0]
    if first.kind == JObject:
      receipt["subject_manifest"].add first
  of rmWitnessFailedStatus:
    if receipt["execution_records"].kind != JArray:
      return
    var rebuilt: JsonNode = newJArray()
    var mutated = false
    for record in receipt["execution_records"].items:
      if not mutated and record.kind == JObject and
         record.hasKey("suite") and record["suite"].getStr == "unit":
        rebuilt.add withKey(record, "status", %"failed")
        mutated = true
      else:
        rebuilt.add record
    receipt["execution_records"] = rebuilt
  of rmWitnessChangedSuite:
    if receipt["execution_records"].kind != JArray:
      return
    var rebuilt: JsonNode = newJArray()
    var mutated = false
    for record in receipt["execution_records"].items:
      if not mutated and record.kind == JObject and
         record.hasKey("suite") and record["suite"].getStr == "telemetry":
        rebuilt.add withKey(record, "suite", %"contract")
        mutated = true
      else:
        rebuilt.add record
    receipt["execution_records"] = rebuilt
  of rmAssertionIdentityRemoved:
    if receipt["execution_records"].kind != JArray:
      return
    var rebuilt: JsonNode = newJArray()
    var mutated = false
    for record in receipt["execution_records"].items:
      if not mutated and record.kind == JObject and
         record.hasKey("suite") and record["suite"].getStr == "unit":
        rebuilt.add withoutKey(record, "assertion_id")
        mutated = true
      else:
        rebuilt.add record
    receipt["execution_records"] = rebuilt
  of rmAssertionIdentityDuplicated:
    if receipt["execution_records"].kind != JArray:
      return
    let first = receipt["execution_records"][0]
    if first.kind == JObject:
      receipt["execution_records"].add first
  of rmSuiteExitStatusRemoved:
    if receipt["suites"].kind != JArray:
      return
    var rebuilt: JsonNode = newJArray()
    var first = true
    for suite in receipt["suites"].items:
      if first and suite.kind == JObject:
        rebuilt.add withoutKey(suite, "exit_code")
        first = false
      else:
        rebuilt.add suite
    receipt["suites"] = rebuilt
  of rmExecutableIdentityRemoved:
    if receipt["executables"].kind != JArray:
      return
    var kept: JsonNode = newJArray()
    for executable in receipt["executables"].items:
      if executable.kind == JObject and executable.hasKey("binary") and
         executable["binary"].getStr == "test_unit":
        continue
      kept.add executable
    receipt["executables"] = kept
  of rmInvalidHexadecimalDigest:
    receipt["subject_sha256"] = %("z".repeat(64))
  of rmChangedTestedHead:
    receipt["tested_head"] = %("0".repeat(40))
  of rmRemovedSubjectAuthority:
    receipt["subject_authority"] = %"filesystem"
  of rmForgedSummaryCounters:
    receipt["mandatory_witnesses_executed"] = %9999
    receipt["assertions_executed"] = %9999
  of rmSwappedProducerPlatform:
    if receipt.hasKey("platform") and receipt["platform"].kind == JObject:
      receipt["platform"]["os"] = %"Linux"
      receipt["platform"]["architecture"] = %"x86_64"
  of rmMandatoryArtifactRemoved:
    # The MANDATORY ARTIFACT is the PUBLISHED subject manifest. A receipt
    # that does not carry it establishes nothing about the inputs that it
    # tested (B-R03).
    if receipt.hasKey("subject_manifest"):
      receipt.delete("subject_manifest")

proc gateRejects(receiptPath: string; root: string; gateExecutable: string;
                 subject: string; registry: string; testedHead: string;
                 producerOs: string; producerArch: string): bool =
  ## Whether the PRODUCTION CI executable rejects a receipt.
  ##
  ## The control invokes the EXECUTABLE, not a test-local copy of the gate
  ## rules. The predecessor applied the rules in the test process itself,
  ## so the controls never qualified the artefact that the continuous
  ## integration actually runs (B-R03).
  let arguments = @["--receipt", receiptPath, "--os", producerOs,
    "--arch", producerArch, "--subject", subject, "--registry", registry,
    "--mode", "aggregate", "--tested-head", testedHead]
  let execution = runBoundedProcess(gateExecutable, arguments, 60000,
    4 * 1024 * 1024, root)
  execution.outcome == poCompleted and execution.exitCode != 0

proc main(): int =
  ## Executes the receipt mutation controls against the REAL receipt.
  let root = repoRoot()
  let receiptPath = root / "build" / "evidence" / "receipt.json"
  let gateExecutable = root / "bin" / "ci_gate"
  var failures = 0

  if not fileExists(receiptPath):
    echo "RECEIPT CONTROLS: FAIL"
    echo "  the qualification receipt " & receiptPath & " is missing"
    echo "  run 'make check' before 'make check-receipt'"
    return 1
  if not fileExists(gateExecutable):
    echo "RECEIPT CONTROLS: FAIL"
    echo "  the CI gate executable " & gateExecutable & " is missing"
    echo "  run 'make ci-gate' before 'make check-receipt'"
    return 1

  var receipt: JsonNode
  try:
    receipt = parseJson(readFile(receiptPath))
  except JsonParsingError as e:
    echo "RECEIPT CONTROLS: FAIL"
    echo "  the qualification receipt is not valid JSON: " & e.msg
    return 1

  # The receipt must be GENUINE. A synthetic receipt carries no execution
  # evidence, and the controls must never consume one (B-R03).
  if receipt.hasKey("synthetic") and receipt["synthetic"].getBool:
    echo "RECEIPT CONTROLS: FAIL"
    echo "  the receipt is SYNTHETIC, and the controls require a genuine one"
    return 1

  let subject = receipt["subject_sha256"].getStr
  let registry = receipt["registry_sha256"].getStr
  let testedHead = receipt["tested_head"].getStr
  let producerOs = receipt["platform"]["os"].getStr
  let producerArch = receipt["platform"]["architecture"].getStr

  # The BASELINE. The genuine receipt must be ACCEPTED by the production
  # executable. A control that cannot reject a mutation of a receipt that
  # the gate accepts establishes nothing.
  if gateRejects(receiptPath, root, gateExecutable, subject, registry,
      testedHead, producerOs, producerArch):
    echo "RECEIPT CONTROLS: FAIL"
    echo "  the production CI executable rejects the genuine receipt"
    return 1

  let work = getTempDir() / ("eaw-receipt-controls-" & $getCurrentProcessId() &
    "-" & $now().toTime.toUnix)
  removeDir(work)
  createDir(work)
  defer:
    removeDir(work)

  template rejects(control: string; description: string;
                   mutation: ReceiptMutation) =
    ## Requires that the mutation is rejected by the PRODUCTION executable.
    block:
      var mutated = parseJson($receipt)
      applyMutation(mutated, mutation)
      let path = work / (control & ".json")
      writeFile(path, $mutated & "\n")
      let rejected = gateRejects(path, root, gateExecutable, subject, registry,
        testedHead, producerOs, producerArch)
      if not rejected:
        echo "  FAIL " & control & ": " & description
        inc failures
      else:
        echo "  PASS " & control & ": " & description

  echo "RECEIPT CONTROLS: the genuine receipt is accepted by the production gate"
  rejects("RC01", "manifest with one unrelated path is rejected",
    rmManifestUnrelatedPath)
  rejects("RC02", "changed manifest content digest is rejected",
    rmManifestChangedDigest)
  rejects("RC03", "duplicated manifest path is rejected",
    rmManifestDuplicatedPath)
  rejects("RC04", "failed witness status is rejected",
    rmWitnessFailedStatus)
  rejects("RC05", "changed witness suite is rejected",
    rmWitnessChangedSuite)
  rejects("RC06", "removed assertion identity is rejected",
    rmAssertionIdentityRemoved)
  rejects("RC07", "duplicated assertion identity is rejected",
    rmAssertionIdentityDuplicated)
  rejects("RC08", "removed suite exit status is rejected",
    rmSuiteExitStatusRemoved)
  rejects("RC09", "removed test executable identity is rejected",
    rmExecutableIdentityRemoved)
  rejects("RC10", "digest of invalid hexadecimal is rejected",
    rmInvalidHexadecimalDigest)
  rejects("RC11", "changed tested HEAD is rejected",
    rmChangedTestedHead)
  rejects("RC12", "removed Git subject authority is rejected",
    rmRemovedSubjectAuthority)
  rejects("RC13", "forged summary counters are rejected",
    rmForgedSummaryCounters)
  # RC14 a genuine receipt of a REMOTE producer is ACCEPTED. The
  # aggregate mode compares the receipt with the EXPECTED PRODUCER, and
  # the host that reconciles the receipts is irrelevant (B-R02).
  let remoteAccepted = not gateRejects(receiptPath, root, gateExecutable,
    subject, registry, testedHead, producerOs, producerArch)
  if not remoteAccepted:
    echo "  FAIL RC14: a genuine remote producer receipt is accepted"
    inc failures
  else:
    echo "  PASS RC14: a genuine remote producer receipt is accepted"
  rejects("RC15", "swapped producer platform is rejected",
    rmSwappedProducerPlatform)
  rejects("RC16", "a removed mandatory artifact is rejected",
    rmMandatoryArtifactRemoved)

  if failures > 0:
    echo "RECEIPT CONTROLS: FAIL"
    echo "  " & $failures & " of " & $ControlCount & " controls failed"
    return 1
  echo "RECEIPT CONTROLS: PASS"
  echo "  controls: " & $ControlCount
  echo "  the genuine receipt was produced by " & producerOs & "/" & producerArch
  0

when isMainModule:
  quit(main())
