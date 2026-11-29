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

import std/[os, json]

import ../src/eaw/qualification/ci_gate
import ../src/eaw/qualification/subject
import ../src/eaw/qualification/platform
import ../src/eaw/qualification/receipt_input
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

  # The gate input is built by the PRODUCTION translation. The predecessor
  # implemented the translation INSIDE the executable and a SECOND copy in
  # the qualification controls, so the controls never qualified the
  # translation that the continuous integration applies (B-R03).
  var expectation: ReceiptInputExpectation
  expectation.mode = mode
  expectation.expectedSubject = expectedSubject
  expectation.expectedRegistry = if expectedRegistry.len > 0: expectedRegistry
                                 else: registryDigest()
  expectation.expectedTestedHead = expectedTestedHead
  expectation.expectedOs = expectedOs
  expectation.expectedArch = expectedArch
  expectation.actualOs = observedOperatingSystem()
  expectation.actualArch = observedArchitecture()
  # The CANONICAL manifest of the checkout. The published manifest is
  # compared with it, entry by entry, and never with the receipt itself
  # (B-R16).
  let manifest = subjectManifest(root)
  if manifest.authority == saGit:
    let uncovered = reconcileSubjectPaths(root, manifest)
    for path in uncovered:
      expectation.subjectManifestMissing.add path
    for entry in manifest.entries:
      expectation.canonicalManifest.add(PublishedManifestEntry(path: entry.path,
        mode: entry.mode, digest: entry.digest))
  else:
    expectation.subjectManifestMissing.add(
      "the checkout carries no Git authority")
  # The DUPLICATED mandatory identities of the registry. The registry is
  # the authority on the obligations, and a duplicated registration is an
  # invalid registry (M1-F17).
  for id in duplicateWitnessIds():
    expectation.subjectManifestMissing.add id
  let input = gateInputFromReceipt(receipt, expectation)

  let gate = evaluateCiGate(input)
  if gate.ok:
    echo "CI GATE: PASS"
    echo "  mandatory obligations: " & $input.mandatoryExecuted
    echo "  assertions: " & $input.assertionCount
    return 0
  echo "CI GATE: FAIL"
  for problem in gate.problems:
    echo "  - " & problem
  return 1

when isMainModule:
  quit(main())
