## The CI gate entry point for Elephant Ass Wiper.
##
## The tool reads the qualification receipt that the authoritative
## qualification produced and applies the PRODUCTION gate rules to it. The
## workflow therefore never interprets the qualification itself: it calls
## the same module that the negative controls qualify (R04, R05).
##
## The tool validates the ACTUAL receipt: the execution records, the
## executable identities, the suite results, the registry identity and the
## published subject manifest. It does NOT trust the summary counters: a
## document that declares a passing count without carrying the records
## establishes nothing (M1-F19, W6A).
##
## The tool never modifies the receipt, and it never modifies the committed
## historical evidence. It only reads and reports.

import std/[os, json, tables]

import ../src/eaw/qualification/ci_gate
import ../src/eaw/qualification/subject
import ../src/eaw/qualification/platform
import ../tests/support/registry

const
  MandatorySuites* = ["unit", "integration", "contract", "process", "telemetry",
                       "qualification"]
    ## Every mandatory suite. A receipt that omits one of them does not
    ## qualify the whole qualification (M1-F19).

proc repoRoot(): string =
  currentSourcePath().parentDir().parentDir()

proc main(): int =
  let root = repoRoot()
  let args = commandLineParams()
  var receiptPath = root / "build" / "evidence" / "receipt.json"
  var expectedSubject = ""
  var expectedOs = ""
  var expectedArch = ""
  var expectedRegistry = ""
  var printSubject = false
  var printManifest = false
  var index = 0
  while index < args.len:
    case args[index]
    of "--receipt":
      index += 1
      if index < args.len:
        receiptPath = args[index]
    of "--subject":
      index += 1
      if index < args.len:
        expectedSubject = args[index]
    of "--registry":
      index += 1
      if index < args.len:
        expectedRegistry = args[index]
    of "--print-subject":
      # The canonical subject identity of the checkout. The gate uses it
      # as the EXPECTED identity, so that the comparison with the receipt
      # is INDEPENDENT of the receipt (M1-F10).
      printSubject = true
    of "--print-subject-manifest":
      # The COMPLETE subject manifest of the checkout, published in full
      # so that the coverage of the subject is verifiable (F16, W0B).
      printManifest = true
    of "--os":
      index += 1
      if index < args.len:
        expectedOs = args[index]
    of "--arch":
      index += 1
      if index < args.len:
        expectedArch = args[index]
    else:
      discard
    index += 1

  if printSubject:
    let manifest = subjectManifest(root)
    if manifest.authority != saGit:
      echo "CI GATE: FAIL"
      echo "  the checkout carries no Git authority for the subject identity"
      return 1
    let uncovered = reconcileSubjectPaths(root, manifest)
    if uncovered.len > 0:
      echo "CI GATE: FAIL"
      echo "  the subject manifest omits the tracked qualification inputs:"
      for path in uncovered:
        echo "  - " & path
      return 1
    echo subjectDigestOf(manifest)
    return 0

  if printManifest:
    let manifest = subjectManifest(root)
    if manifest.authority != saGit:
      echo "CI GATE: FAIL"
      echo "  the checkout carries no Git authority for the subject manifest"
      return 1
    # The manifest is published in full, so that the coverage of the
    # subject is verifiable and not merely a cardinality (F16, W0B).
    for entry in manifest.entries:
      echo entry.path & "  " & entry.mode & "  " & entry.digest
    return 0

  if not fileExists(receiptPath):
    echo "CI GATE: FAIL"
    echo "  the qualification receipt " & receiptPath & " is missing"
    return 1
  var receipt: JsonNode
  try:
    receipt = parseJson(readFile(receiptPath))
  except JsonParsingError as e:
    echo "CI GATE: FAIL"
    echo "  the qualification receipt is not valid JSON: " & e.msg
    return 1
  if receipt.kind != JObject:
    echo "CI GATE: FAIL"
    echo "  the qualification receipt is not an object"
    return 1

  var input: CiGateInput
  # The ACTUAL platform is the one of the running system. The EXPECTED
  # platform is the one that the caller declares. The gate compares them,
  # so a run on the wrong platform can never pass (CI01).
  let actualOs = observedOperatingSystem()
  let actualArch = observedArchitecture()
  input.platform = CiPlatform(expectedOs: expectedOs, expectedArch: expectedArch,
    actualOs: actualOs, actualArch: actualArch)
  input.receiptStatus = if receipt.hasKey("status"):
    receipt["status"].getStr else: ""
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
      # The receipt reports the COUNT of the missing obligations. A count
      # above zero is a missing obligation, and the gate rejects it.
      input.mandatoryMissing.add("the receipt reports " & $missing.getInt &
        " missing mandatory obligations")
  input.assertionCount = if receipt.hasKey("assertions_executed"):
    receipt["assertions_executed"].getInt else: 0
  input.receiptSubject = if receipt.hasKey("subject_sha256"):
    receipt["subject_sha256"].getStr else: ""
  input.expectedSubject = expectedSubject
  input.receiptSchema = if receipt.hasKey("schema_version"):
    receipt["schema_version"].getStr else: ""
  input.registryIdentity = if receipt.hasKey("registry_sha256"):
    receipt["registry_sha256"].getStr else: ""
  input.expectedRegistry = if expectedRegistry.len > 0: expectedRegistry
                           else: registryDigest()

  # The PLATFORM of the receipt. The receipt reports the platform that it
  # actually ran on, and the gate requires that it agrees with the
  # platform of the run (M1-F19).
  if receipt.hasKey("platform") and receipt["platform"].kind == JObject:
    let platform = receipt["platform"]
    let os = if platform.hasKey("os"): platform["os"].getStr else: ""
    let arch = if platform.hasKey("architecture"):
      platform["architecture"].getStr else: ""
    if os.len > 0 and arch.len > 0:
      input.receiptPlatform = os & "/" & arch

  # The DUPLICATED mandatory identities of the registry. The registry is
  # the authority on the obligations, and a duplicated registration is an
  # invalid registry (M1-F17).
  for id in duplicateWitnessIds():
    input.missingRegistries.add id

  # The MANDATORY SUITES. The receipt must report every one of them, and
  # each of them must carry its execution records (M1-F19).
  var reportedSuites: seq[string] = @[]
  var recordsBySuite: Table[string, int] = initTable[string, int]()
  if receipt.hasKey("suites") and receipt["suites"].kind == JArray:
    for suite in receipt["suites"].items:
      let name = if suite.hasKey("suite"): suite["suite"].getStr else: "unknown"
      reportedSuites.add name
      let code = if suite.hasKey("exit_code"): suite["exit_code"].getInt else: 0
      if code != 0:
        input.suiteFailures.add(name)
      let records = if suite.hasKey("records"): suite["records"].getInt else: 0
      recordsBySuite[name] = records
  for name in MandatorySuites:
    if name notin reportedSuites:
      input.missingSuites.add name
    elif recordsBySuite[name] == 0:
      input.missingRecords.add name

  # The EXECUTION RECORDS. The receipt must carry them, and the distinct
  # identities they carry must cover the mandatory obligations.
  var recordIdentities: seq[string] = @[]
  if receipt.hasKey("execution_records") and
     receipt["execution_records"].kind == JArray:
    for record in receipt["execution_records"].items:
      if record.kind != JObject or not record.hasKey("witness_id"):
        continue
      let id = record["witness_id"].getStr
      if id notin recordIdentities:
        recordIdentities.add id
  for id in uniqueWitnessIds():
    if id notin recordIdentities:
      input.mandatoryMissing.add id

  # The EXECUTABLE identities. A receipt that does not carry the identity
  # of every executable it ran cannot establish what it ran (M1-F19).
  var executableNames: seq[string] = @[]
  if receipt.hasKey("executables") and receipt["executables"].kind == JArray:
    for executable in receipt["executables"].items:
      if executable.kind != JObject:
        continue
      if not executable.hasKey("binary") or not executable.hasKey("sha256"):
        input.missingExecutables.add "an executable without an identity"
        continue
      let digest = executable["sha256"].getStr
      if digest.len != 64:
        input.missingExecutables.add executable["binary"].getStr
        continue
      executableNames.add executable["binary"].getStr
  for binary in ["eaw", "gates", "receipt", "ci_gate"]:
    if binary notin executableNames:
      input.missingExecutables.add binary

  # The PUBLISHED subject manifest. The coverage of the subject must be
  # verifiable, not merely a cardinality (M1-F16, W6A).
  if receipt.hasKey("subject_manifest") and
     receipt["subject_manifest"].kind == JArray:
    var published: seq[string] = @[]
    for entry in receipt["subject_manifest"].items:
      if entry.kind != JObject or not entry.hasKey("path"):
        continue
      published.add entry["path"].getStr
    input.subjectManifestEntries = published.len
    # The manifest is reconciled against the Git index of the checkout, so
    # that an omitted tracked input is detected even when the whole
    # subject is wrong.
    let manifest = subjectManifest(root)
    if manifest.authority == saGit:
      let uncovered = reconcileSubjectPaths(root, manifest)
      for path in uncovered:
        input.subjectManifestMissing.add path
    else:
      # The checkout carries no Git authority: the manifest cannot be
      # reconciled, and the gate says so rather than passing quietly.
      input.subjectManifestMissing.add("the checkout carries no Git authority")

  let result = evaluateCiGate(input)
  if result.ok:
    echo "CI GATE: PASS"
    echo "  mandatory obligations: " & $input.mandatoryExecuted
    echo "  assertions: " & $input.assertionCount
    return 0
  echo "CI GATE: FAIL"
  for problem in result.problems:
    echo "  - " & problem
  return 1

when isMainModule:
  quit(main())
