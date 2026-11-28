## Authoritative qualification receipt for Elephant Ass Wiper.
##
## The receipt is generated from the structured execution records that the
## suites actually produced. Human readable PASS/FAIL lines are presentation
## only: they are never the authority (F08, F14, Addendum A2).
##
## The receipt binds the qualification to:
##  * the complete tracked qualification subject (F10);
##  * the SHA-256 digest of every executed executable (A10);
##  * the structured execution records of every mandatory suite.
##
## A caller supplied ``--subject`` is treated as an EXPECTED identity to
## verify, never as the authoritative subject (F15, A9).

import std/[os, strutils, json, algorithm]

import ../tests/support/registry
import ../src/eaw/adapters/digest
import ../src/eaw/adapters/process_runner

const
  SuiteNames* = ["unit", "integration", "contract", "process", "qualification"]
    ## Every mandatory suite.
  SuiteBinaries* = ["test_unit", "test_integration", "test_contract",
                     "test_process", "test_qualification"]
    ## The executable of every mandatory suite.
  SuiteDeadlineMs* = 120000
    ## The bounded lifetime of one suite execution.
  ReceiptSchemaVersion* = "eaw.receipt/v1"

proc repoRoot(): string =
  ## Resolves the repository root.
  currentSourcePath().parentDir().parentDir()

proc subjectFiles(root: string): seq[string] =
  ## The complete tracked qualification subject.
  ##
  ## Every tracked build and test input participates. Only the evidence
  ## files are excluded, because committing a receipt must not invalidate
  ## its own subject (F10).
  let excluded = @[
    repoRoot() / ".factory" / "evidence",
    repoRoot() / "bin",
    repoRoot() / ".nimcache"]
  for pattern in walkDirRec(root / "src"):
    result.add(pattern)
  for pattern in walkDirRec(root / "tests"):
    if pattern.splitFile().ext != ".json":
      result.add(pattern)
  for pattern in walkDirRec(root / "tools"):
    result.add(pattern)
  for name in ["Makefile", "eaw.nimble", "LICENSE", "AGENTS.md", "README.md"]:
    let candidate = root / name
    if fileExists(candidate):
      result.add(candidate)
  let workflow = root / ".github" / "workflows"
  if dirExists(workflow):
    for pattern in walkDirRec(workflow):
      result.add(pattern)
  result.sort()
  var kept: seq[string] = @[]
  for path in result:
    var excludedPath = false
    for skip in excluded:
      if path.startsWith(skip):
        excludedPath = true
        break
    if not excludedPath:
      kept.add(path)
  kept

proc subjectDigest(root: string): string =
  ## The content identity of the qualification subject.
  var accumulator = ""
  for path in subjectFiles(root):
    accumulator.add path & "\x00" & sha256File(path) & "\n"
  sha256(accumulator)

proc subjectFileCount(root: string): int =
  subjectFiles(root).len

proc runSuite(root: string, name: string, binary: string):
           (int, seq[JsonNode], string) =
  ## Runs one suite and collects its structured execution records.
  var records: seq[JsonNode] = @[]
  let path = root / "bin" / binary
  if not fileExists(path):
    return (-1, records, "the suite binary " & binary & " is missing")
  let execution = runBoundedProcess(path, @[], SuiteDeadlineMs, 16 * 1024 * 1024)
  let text = execution.stdout & execution.stderr
  for line in text.splitLines():
    let trimmed = line.strip()
    if not trimmed.startsWith("{"):
      continue
    try:
      let node = parseJson(trimmed)
      if node.kind == JObject and node.hasKey("witness_id"):
        records.add(node)
    except JsonParsingError:
      discard
  (execution.exitCode, records, "")

proc validateRecords(records: seq[JsonNode], problems: var seq[string]): bool =
  ## Validates the structured execution records.
  ##
  ## A malformed record, a failed record, a record without an assertion and
  ## a duplicate identity all prohibit the qualification (A2).
  var seen: seq[string] = @[]
  for record in records:
    for field in ["schema_version", "suite", "witness_id", "case_id", "status",
                  "assertions_executed", "assertions_failed"]:
      if not record.hasKey(field):
        problems.add "an execution record is missing the field '" & field & "'"
        return false
    let id = record["witness_id"].getStr
    let key = record["suite"].getStr & "/" & id & "/" &
      record["case_id"].getStr & "/" &
      (if record.hasKey("assertion_id"): record["assertion_id"].getStr else: "0")
    if key in seen:
      problems.add "the execution identity '" & key & "' is duplicated"
      return false
    seen.add(key)
    if record["assertions_executed"].getInt < 1:
      problems.add "the witness '" & id & "' executed no assertion"
      return false
    if record["status"].getStr != "passed":
      problems.add "the witness '" & id & "' did not pass"
      return false
  true

proc main(): int =
  let root = repoRoot()
  var expectedSubject = ""
  let args = commandLineParams()
  var i = 0
  while i < args.len:
    if args[i] == "--subject" and i + 1 < args.len:
      expectedSubject = args[i + 1]
      i += 2
    else:
      i += 1

  # Step 1: the subject identity is computed, never supplied.
  let subject = subjectDigest(root)
  if expectedSubject.len > 0 and expectedSubject != subject:
    echo "QUALIFICATION: FAIL"
    echo "  the supplied subject identity does not match the computed one"
    echo "  expected: ", expectedSubject
    echo "  computed: ", subject
    return 1

  var problems: seq[string] = @[]
  var allRecords: seq[JsonNode] = @[]
  var suiteResults: seq[JsonNode] = @[]
  var executables: seq[JsonNode] = @[]
  var assertions = 0

  for index in 0 ..< SuiteNames.len:
    let suiteName = SuiteNames[index]
    let binary = SuiteBinaries[index]
    let path = root / "bin" / binary
    var executable = newJObject()
    executable["suite"] = %suiteName
    executable["binary"] = %binary
    executable["sha256"] = %(if fileExists(path): sha256File(path) else: "")
    executables.add(executable)

    let (code, records, problem) = runSuite(root, suiteName, binary)
    if problem.len > 0:
      problems.add problem
    if code != 0:
      problems.add "the suite '" & suiteName & "' exited with " & $code
    var suiteRecords: seq[JsonNode] = @[]
    for record in records:
      if record["suite"].getStr != suiteName:
        problems.add "the suite '" & suiteName & "' produced a record for '" &
          record["suite"].getStr & "'"
      suiteRecords.add(record)
      allRecords.add(record)
      assertions += record["assertions_executed"].getInt
    if suiteRecords.len == 0:
      problems.add "the suite '" & suiteName & "' produced no execution record"
    discard validateRecords(suiteRecords, problems)

    var entry = newJObject()
    entry["suite"] = %suiteName
    entry["exit_code"] = %code
    entry["records"] = %suiteRecords.len
    suiteResults.add(entry)

  # Step 5: the executed identities are compared with the registry.
  var executedIds: seq[string] = @[]
  for record in allRecords:
    let id = record["witness_id"].getStr
    if id notin executedIds:
      executedIds.add(id)
  var missing: seq[string] = @[]
  for witness in allWitnesses():
    if witness.id notin executedIds:
      missing.add witness.id
  if missing.len > 0:
    problems.add "the mandatory witnesses were not executed: " &
      missing.join(", ")

  # Unknown identities cannot satisfy the coverage (A07).
  var known: seq[string] = @[]
  for witness in allWitnesses():
    known.add witness.id
  for id in executedIds:
    if id notin known:
      problems.add "an unknown witness identity was executed: " & id

  # Step 6: the subject is recomputed and the executables are re-digested.
  let subjectAfter = subjectDigest(root)
  if subjectAfter != subject:
    problems.add "the qualification subject changed during the qualification"
  for executable in executables:
    let binary = executable["binary"].getStr
    let path = root / "bin" / binary
    let digestNow = if fileExists(path): sha256File(path) else: ""
    if digestNow != executable["sha256"].getStr:
      problems.add "the suite executable '" & binary & "' changed during the " &
        "qualification"

  var doc = newJObject()
  doc["schema_version"] = %ReceiptSchemaVersion
  doc["witness_schema_version"] = %WitnessSchemaVersion
  doc["act_id"] = %"ACT-EAW-M0-FOUNDATION-CORRECTION-01"
  doc["subject_tree_oid"] = %subject
  doc["subject_files"] = %subjectFileCount(root)
  doc["witnesses_executed"] = %allRecords.len
  doc["distinct_witnesses"] = %executedIds.len
  doc["mandatory_witnesses_required"] = %allWitnesses().len
  doc["mandatory_witnesses_executed"] = %(allWitnesses().len - missing.len)
  doc["mandatory_witnesses_missing"] = %missing.len
  doc["assertions_executed"] = %assertions
  var suiteArray = newJArray()
  for entry in suiteResults:
    suiteArray.add(entry)
  doc["suites"] = suiteArray
  var executableArray = newJArray()
  for executable in executables:
    executableArray.add(executable)
  doc["executables"] = executableArray
  var recordArray = newJArray()
  for record in allRecords:
    recordArray.add(record)
  doc["execution_records"] = recordArray
  var missingArray = newJArray()
  for id in missing:
    missingArray.add(%id)
  doc["missing_witnesses"] = missingArray
  var problemArray = newJArray()
  for problem in problems:
    problemArray.add(%problem)
  doc["problems"] = problemArray
  doc["status"] = %(if problems.len == 0: "passed" else: "failed")

  let target = root / ".factory" / "evidence" /
    "ACT-EAW-M0-FOUNDATION-CORRECTION-01" / "09-test-receipt.json"
  createDir(target.parentDir())
  writeFile(target, $doc & "\n")
  echo "receipt written: ", target
  echo "subject: ", subject
  echo "witnesses executed: ", allRecords.len, " (", executedIds.len, " distinct)"
  if problems.len > 0:
    echo "QUALIFICATION: FAIL"
    for problem in problems:
      echo "  - ", problem
    return 1
  echo "QUALIFICATION: PASS"
  return 0

when isMainModule:
  quit(main())
