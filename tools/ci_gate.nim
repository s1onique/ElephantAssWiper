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
import ../src/eaw/qualification/validation
import ../tests/support/registry

const
  MandatorySuites* = ["unit", "integration", "contract", "process", "telemetry",
                       "qualification"]
    ## Every mandatory suite. A receipt that omits one of them does not
    ## qualify the whole qualification (M1-F19).

proc isHexDigest(digest: string): bool =
  ## True when the digest is a lowercase hexadecimal SHA-256 digest.
  ##
  ## A LENGTH check alone accepts 64 arbitrary characters, and a forged
  ## digest must not satisfy the gate (B-R17).
  if digest.len != 64:
    return false
  for ch in digest:
    if not (ch in {'0' .. '9'} or ch in {'a' .. 'f'}):
      return false
  true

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
  var expectedTestedHead = ""
  var mode = cvmLocal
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
    of "--mode":
      index += 1
      if index < args.len:
        case args[index]
        of "local": mode = cvmLocal
        of "aggregate": mode = cvmAggregate
        else:
          echo "CI GATE: FAIL"
          echo "  the validation mode must be 'local' or 'aggregate'"
          return 1
    of "--tested-head":
      # The commit that the receipt is EXPECTED to have tested. The gate
      # compares it with the commit that the receipt reports (B-R16).
      index += 1
      if index < args.len:
        expectedTestedHead = args[index]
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
  input.mode = mode
  input.expectedTestedHead = expectedTestedHead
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
  if input.receiptSubject.len > 0 and not isHexDigest(input.receiptSubject):
    # A subject identity of NON HEXADECIMAL characters is not an identity
    # (B-R17).
    input.mandatoryMissing.add("the receipt carries a malformed subject identity")
  input.receiptSchema = if receipt.hasKey("schema_version"):
    receipt["schema_version"].getStr else: ""
  input.registryIdentity = if receipt.hasKey("registry_sha256"):
    receipt["registry_sha256"].getStr else: ""
  input.expectedRegistry = if expectedRegistry.len > 0: expectedRegistry
                           else: registryDigest()

  # The TESTED COMMIT and the GIT SUBJECT AUTHORITY. Both are facts that
  # the receipt must carry, and both are compared with the expected
  # values (B-R16, B-R17).
  input.receiptTestedHead = if receipt.hasKey("tested_head"):
    receipt["tested_head"].getStr else: ""
  if receipt.hasKey("subject_authority"):
    let authority = receipt["subject_authority"].getStr
    if authority != "git":
      input.mandatoryMissing.add(
        "the receipt carries no Git subject authority")
  else:
    input.mandatoryMissing.add("the receipt carries no Git subject authority")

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
      if not suite.hasKey("exit_code"):
        # A missing exit code is NOT a passing suite. The predecessor
        # defaulted it to zero, so a suite that never reported its status
        # satisfied the gate (B-R17).
        input.suiteFailures.add(name & " (no exit status)")
      else:
        let code = suite["exit_code"].getInt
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
  #
  # The records are validated by the CANONICAL validator, and not by a
  # second, weaker rule. The predecessor counted the WITNESS IDENTITIES
  # of the records and never checked that the records actually PASSED, so
  # a record with a failed status, a removed assertion identity, a wrong
  # suite or a missing exit code still satisfied the gate (B-R17).
  var recordIdentities: seq[string] = @[]
  var records: seq[JsonNode] = @[]
  if receipt.hasKey("execution_records") and
     receipt["execution_records"].kind == JArray:
    for record in receipt["execution_records"].items:
      records.add record
      if record.kind != JObject or not record.hasKey("witness_id"):
        continue
      let id = record["witness_id"].getStr
      if id notin recordIdentities:
        recordIdentities.add id
  # The canonical validator decides whether the records are VALID.
  let recordValidation = validateRecords(records)
  if not recordValidation.ok:
    for problem in recordValidation.problems:
      input.mandatoryMissing.add("the execution records: " & problem)
  # The canonical placement validator decides whether every witness was
  # emitted by its registered suite.
  let placement = evaluateWitnessPlacement(records)
  if not placement.ok:
    for problem in placement.problems:
      input.mandatoryMissing.add("the execution records: " & problem)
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
      if digest.len != 64 or not isHexDigest(digest):
        # A digest of 64 NON HEXADECIMAL characters is not a digest. The
        # predecessor checked the LENGTH alone, so a forged digest
        # satisfied the gate (B-R17).
        input.missingExecutables.add executable["binary"].getStr
        continue
      executableNames.add executable["binary"].getStr
  for binary in ["eaw", "gates", "receipt", "ci_gate"]:
    if binary notin executableNames:
      input.missingExecutables.add binary

  # The PUBLISHED subject manifest. The coverage of the subject must be
  # verifiable, not merely a cardinality (M1-F16, W6A).
  #
  # The published manifest is compared with the CANONICAL manifest of the
  # checkout, entry by entry: the PATH, the MODE and the DIGEST of every
  # published entry must agree with the canonical one. The predecessor
  # reconciled the checkout with ITSELF, so a receipt that published an
  # unrelated path satisfied the manifest check (B-R16).
  if receipt.hasKey("subject_manifest") and
     receipt["subject_manifest"].kind == JArray:
    var published: seq[string] = @[]
    for entry in receipt["subject_manifest"].items:
      if entry.kind != JObject or not entry.hasKey("path"):
        continue
      published.add entry["path"].getStr
    input.subjectManifestEntries = published.len
    let manifest = subjectManifest(root)
    if manifest.authority == saGit:
      let uncovered = reconcileSubjectPaths(root, manifest)
      for path in uncovered:
        input.subjectManifestMissing.add path
      # The published entries are compared with the canonical entries.
      var canonical = initTable[string, SubjectEntry]()
      for entry in manifest.entries:
        canonical[entry.path] = entry
      var seenPaths: seq[string] = @[]
      for entry in receipt["subject_manifest"].items:
        if entry.kind != JObject or not entry.hasKey("path"):
          input.subjectManifestMissing.add(
            "a published manifest entry carries no path")
          continue
        let path = entry["path"].getStr
        if path in seenPaths:
          input.subjectManifestMissing.add(
            "the published manifest duplicates the path '" & path & "'")
          continue
        seenPaths.add(path)
        if path notin canonical:
          input.subjectManifestMissing.add(
            "the published manifest carries the untracked path '" & path & "'")
          continue
        let expected = canonical[path]
        if not entry.hasKey("mode") or entry["mode"].getStr != expected.mode:
          input.subjectManifestMissing.add(
            "the published manifest carries the wrong mode for '" & path & "'")
        if not entry.hasKey("digest") or
           entry["digest"].getStr != expected.digest:
          input.subjectManifestMissing.add(
            "the published manifest carries the wrong digest for '" & path & "'")
      # Every canonical entry must be published.
      for path in canonical.keys:
        if path notin seenPaths:
          input.subjectManifestMissing.add(
            "the published manifest omits the tracked input '" & path & "'")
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
