## Authoritative qualification receipt for Elephant Ass Wiper.
##
## The receipt is generated from the structured execution records that the
## suites actually produced. Human readable PASS/FAIL lines are presentation
## only: they are never the authority (F08, F14, Addendum A2).
##
## The receipt owns the COMPLETE qualification sequence (R03):
##
##  1. freeze and identify the qualification inputs;
##  2. build the executables from those inputs;
##  3. record the executable identities;
##  4. execute every mandatory suite;
##  5. validate the actual execution records;
##  6. recheck the subject and the executable identities;
##  7. publish the qualification receipt.
##
## The receipt binds the qualification to:
##  * the complete tracked qualification subject (F10, R01, R02);
##  * the SHA-256 digest of every executed executable (A10, R03);
##  * the structured execution records of every mandatory suite.
##
## A caller supplied ``--subject`` is treated as an EXPECTED identity to
## verify, never as the authoritative subject (F15, A9).

import std/[os, strutils, json]

import ../tests/support/registry
import ../src/eaw/adapters/digest
import ../src/eaw/adapters/process_runner
import ../src/eaw/qualification/subject
import ../src/eaw/qualification/platform
import ../src/eaw/qualification/validation

proc distinctCasePairs(records: seq[JsonNode]): int =
  ## The number of DISTINCT witness and case pairs in the records.
  ##
  ## A witness that is executed once per scenario produces one record per
  ## scenario. The pair count is therefore larger than the witness count,
  ## and it is the pair that identifies an execution (F17, W0C).
  var pairs: seq[string] = @[]
  for record in records:
    let witness = record["witness_id"].getStr
    let caseId = record["case_id"].getStr
    let pair = witness & "/" & caseId
    if pair notin pairs:
      pairs.add pair
  pairs.len

const
  SuiteNames* = ["unit", "integration", "contract", "process", "telemetry",
                  "qualification"]
    ## Every mandatory suite.
  SuiteBinaries* = ["test_unit", "test_integration", "test_contract",
                     "test_process", "test_telemetry", "test_qualification"]
    ## The executable of every mandatory suite.
  SuiteDeadlineMs* = 300000
    ## The bounded lifetime of one suite execution.
    ##
    ## The deadline accommodates the TLS qualification, which generates an
    ## EPHEMERAL certificate authority with the local OpenSSL. The
    ## deadline is a BOUND and not an absence of one: a suite that hangs
    ## is still terminated (R03).
  ReceiptSchemaVersion* = "eaw.receipt/v2"
    ## The schema version of the receipt document.
  GateBinaries* = ["gates", "receipt", "eaw", "proc_helper", "watchdog",
                    "runner_probe", "ci_gate", "tls_probe"]
    ## The gate executables, which are part of the executable provenance.
    ## The independent supervisor is included: it supervises the process
    ## qualification from outside the runner under test (R06). The scenario
    ## process is included: it invokes the production runner and serialises
    ## its real result (B02). The TLS probe is included: it is the
    ## executable that exercises the TLS contract against a local server,
    ## and the telemetry suite executes it (B-R13).
  EvidenceDirName* = "build/evidence"
    ## The ignored directory that holds the ordinary qualification output.
  HistoricalReceipt* = ".factory/evidence/ACT-EAW-M0-FOUNDATION-CORRECTION-01/09-test-receipt.json"
    ## The immutable historical receipt of the predecessor ACT.

proc repoRoot(): string =
  ## Resolves the repository root.
  currentSourcePath().parentDir().parentDir()

proc buildCommand(root: string, target: string, entry: string,
                  cache: string): seq[string] =
  ## The argument vector that builds one executable.
  ##
  ## The vector holds the ARGUMENTS only. The executable itself is the
  ## first parameter of ``runBoundedProcess``: putting it into the vector
  ## as well would pass it to the child as an argument (PROC-01).
  result = @["c", "--hints:off", "--nimcache:" & (root / cache),
             "--out:" & target, entry]

proc buildExecutable(root: string, target: string, entry: string,
                     cache: string): (bool, string) =
  ## Builds one executable from the frozen qualification inputs.
  ##
  ## The result is (ok, detail). A build failure is a failure of the
  ## qualification: the receipt never executes a stale binary (R03).
  let command = buildCommand(root, target, entry, cache)
  let execution = runBoundedProcess("nim", command, 600000, 16 * 1024 * 1024,
    root)
  if execution.outcome != poCompleted:
    return (false, "the build of " & target & " did not complete (" &
      $execution.outcome & ")")
  if execution.exitCode != 0:
    # The compiler writes hints before the error. The error is the LAST
    # non-empty line of the output, not the first one.
    var detail = ""
    for line in execution.stderr.strip().splitLines():
      let trimmed = line.strip()
      if trimmed.len > 0:
        detail = trimmed
    if detail.len == 0:
      detail = "the build exited with " & $execution.exitCode
    return (false, "the build of " & target & " failed: " & detail)
  (true, "")

proc suiteEntryPoint(entry: string): string =
  ## The entry point of one suite.
  case entry
  of "test_unit": "tests/unit/main.nim"
  of "test_integration": "tests/integration/all.nim"
  of "test_contract": "tests/contract/all.nim"
  of "test_process": "tests/process/main.nim"
  of "test_telemetry": "tests/telemetry/main.nim"
  of "test_qualification": "tests/qualification/main.nim"
  else: ""

proc runSuite(root: string, name: string, binary: string):
           (int, seq[JsonNode], string) =
  ## Runs one suite and collects its structured execution records.
  ##
  ## A malformed line is a failure of the suite, never a silently discarded
  ## line (R04). An unexpected process-runner outcome rejects the suite,
  ## whatever its exit code says (R04).
  var records: seq[JsonNode] = @[]
  let path = root / "bin" / binary
  if not fileExists(path):
    return (-1, records, "the suite binary " & binary & " is missing")
  let execution = runBoundedProcess(path, @[], SuiteDeadlineMs, 16 * 1024 * 1024)
  if execution.outcome != poCompleted:
    return (-1, records, "the suite '" & name & "' ended with the unexpected " &
      "outcome " & $execution.outcome)
  let text = execution.stdout & execution.stderr
  for line in text.splitLines():
    let trimmed = line.strip()
    if not trimmed.startsWith("{"):
      continue
    try:
      let node = parseJson(trimmed)
      if node.kind == JObject and node.hasKey("witness_id"):
        records.add(node)
      else:
        return (-1, records, "the suite '" & name &
          "' emitted a malformed execution record")
    except JsonParsingError:
      return (-1, records, "the suite '" & name &
        "' emitted a malformed execution record")
  (execution.exitCode, records, "")

proc buildAll(root: string; problems: var seq[string]): seq[string] =
  ## Builds every executable of the qualification from the frozen inputs.
  ##
  ## The executables are built BEFORE they are executed and before their
  ## identities are recorded. A build failure prohibits the qualification:
  ## the receipt never executes a binary whose provenance it cannot
  ## establish (R03).
  ##
  ## The receipt binary itself is NOT rebuilt here: it is the process that
  ## is running. Rebuilding it in place would replace the running image.
  ## Its provenance is established by the Makefile, which builds it from
  ## the frozen subject before the receipt runs.
  result = @[]
  createDir(root / "bin")
  for binary in GateBinaries:
    if binary == "receipt":
      continue
    let entry = case binary
      of "gates": "tools/gates.nim"
      of "eaw": "src/eaw.nim"
      of "proc_helper": "tests/support/proc_helper.nim"
      of "watchdog": "tests/support/watchdog.nim"
      of "runner_probe": "tests/support/runner_probe.nim"
      of "ci_gate": "tools/ci_gate.nim"
      of "tls_probe": "tests/support/tls_probe.nim"
      else: ""
    let (ok, detail) = buildExecutable(root, root / "bin" / binary, entry,
      ".nimcache/qualification/" & binary)
    if not ok:
      problems.add detail
      continue
    result.add(binary)
  for index in 0 ..< SuiteBinaries.len:
    let binary = SuiteBinaries[index]
    let entry = suiteEntryPoint(binary)
    let (ok, detail) = buildExecutable(root, root / "bin" / binary, entry,
      ".nimcache/qualification/" & binary)
    if not ok:
      problems.add detail
      continue
    result.add(binary)

proc main(): int =
  let root = repoRoot()
  var expectedSubject = ""
  var promote = false
  var actId = ""
  var amendment = ""
  let args = commandLineParams()
  var i = 0
  while i < args.len:
    if args[i] == "--subject" and i + 1 < args.len:
      expectedSubject = args[i + 1]
      i += 2
    elif args[i] == "--act" and i + 1 < args.len:
      actId = args[i + 1]
      i += 2
    elif args[i] == "--amendment" and i + 1 < args.len:
      amendment = args[i + 1]
      i += 2
    elif args[i] == "--promote":
      promote = true
      i += 1
    else:
      i += 1

  var problems: seq[string] = @[]

  # Step 1: freeze and identify the qualification inputs.
  let manifest = subjectManifest(root)
  let subject = subjectDigestOf(manifest)
  let unreadable = unreadableSubjectInputs(manifest)
  for path in unreadable:
    problems.add "the mandatory input '" & path & "' could not be read"
  # The authority of the subject is NEVER silently downgraded (B04).
  #
  # A tree that carries a Git repository, but whose manifest could not be
  # acquired, has NO authoritative subject. The qualification fails closed:
  # it never continues with a weaker, filesystem-derived subject.
  if manifest.authority == saUnavailable:
    problems.add "the qualification subject authority could not be " &
      "established: " & manifest.detail
  if manifest.authority == saGit and manifest.entries.len == 0:
    problems.add "the Git manifest of the qualification subject is empty"
  # The CONSERVATION invariant of the subject: every eligible tracked path
  # must appear in the published manifest exactly once. A subject that
  # shrank is a failure of the qualification, never a smaller digest
  # (F16, W0B).
  let uncovered = reconcileSubjectPaths(root, manifest)
  for path in uncovered:
    problems.add "the tracked qualification input '" & path &
      "' is not covered by the published subject manifest"
  # The WORKING TREE must not carry an eligible UNTRACKED input.
  #
  # The subject covers the TRACKED inputs. An untracked source file may be
  # consumed by the compilation, and an untracked fixture may be consumed
  # by the qualification, and neither participates in the published
  # subject. The execution subject would then DIFFER from the recorded
  # qualification subject (W0).
  #
  # The inputs must therefore be COMMITTED before the subject is
  # qualified. An untracked input invalidates the subject qualification,
  # and it is never a smaller digest.
  let untracked = untrackedSubjectInputs(root)
  for path in untracked:
    problems.add "the qualification input '" & path &
      "' is not tracked by Git and does not participate in the " &
      "qualification subject"
  # The RECONCILIATION COUNTS of the subject. They are acquired, never
  # hardcoded, so that the conservation invariant is VERIFIABLE from the
  # published receipt alone (W0).
  let trackedInputCount = trackedSubjectInputCount(root)
  let untrackedInputCount = untracked.len
  let uncoveredInputCount = uncovered.len
  if trackedInputCount != manifest.entries.len:
    problems.add "the qualification subject hashed " & $manifest.entries.len &
      " inputs, but the Git index tracks " & $trackedInputCount &
      " eligible inputs"
  if expectedSubject.len > 0 and expectedSubject != subject:
    echo "QUALIFICATION: FAIL"
    echo "  the supplied subject identity does not match the computed one"
    echo "  expected: ", expectedSubject
    echo "  computed: ", subject
    return 1

  # The mandatory registry must be well formed. A duplicated mandatory
  # identity is an invalid registry, not additional coverage (F17, W0C).
  let registryCheck = evaluateRegistry()
  for detail in registryCheck.problems:
    problems.add "the mandatory registry: " & detail

  # Step 2: build the executables from the frozen inputs.
  let built = buildAll(root, problems)

  # Step 3: record the executable identities.
  var executables: seq[JsonNode] = @[]
  for binary in built:
    let path = root / "bin" / binary
    var executable = newJObject()
    executable["binary"] = %binary
    executable["sha256"] = %sha256File(path)
    executables.add(executable)
  # The receipt binary itself is part of the executable provenance, even
  # though it is the running process and therefore not rebuilt here.
  let receiptPath = root / "bin" / "receipt"
  if fileExists(receiptPath):
    var self = newJObject()
    self["binary"] = %"receipt"
    self["sha256"] = %sha256File(receiptPath)
    executables.add(self)

  # Step 4: execute every mandatory suite.
  var allRecords: seq[JsonNode] = @[]
  var suiteResults: seq[JsonNode] = @[]
  var assertions = 0
  var executedSuites: seq[string] = @[]
  for index in 0 ..< SuiteNames.len:
    let suiteName = SuiteNames[index]
    let binary = SuiteBinaries[index]
    let (code, records, problem) = runSuite(root, suiteName, binary)
    if problem.len > 0:
      problems.add problem
    if code != 0:
      problems.add "the suite '" & suiteName & "' exited with " & $code
    var suiteRecords: seq[JsonNode] = @[]
    for record in records:
      suiteRecords.add(record)
      allRecords.add(record)
      assertions += record["assertions_executed"].getInt
    if suiteRecords.len == 0:
      problems.add "the suite '" & suiteName & "' produced no execution record"
    else:
      executedSuites.add suiteName

    # Step 5: validate the actual execution records with the SHARED
    # production validator (R04).
    let validation = validateRecords(suiteRecords)
    for detail in validation.problems:
      problems.add "the suite '" & suiteName & "': " & detail
    let placement = evaluateWitnessPlacement(suiteRecords)
    for detail in placement.problems:
      problems.add "the suite '" & suiteName & "': " & detail

    var entry = newJObject()
    entry["suite"] = %suiteName
    entry["exit_code"] = %code
    entry["records"] = %suiteRecords.len
    suiteResults.add(entry)

  # The mandatory suites must all have run.
  var requiredSuites: seq[string] = @[]
  for name in SuiteNames:
    requiredSuites.add name
  let suiteCoverage = evaluateSuites(requiredSuites, executedSuites)
  for detail in suiteCoverage.problems:
    problems.add detail

  # The mandatory obligations must all have been executed.
  var executedIds: seq[string] = @[]
  for record in allRecords:
    let id = record["witness_id"].getStr
    if id notin executedIds:
      executedIds.add(id)
  let coverage = evaluateCoverage(executedIds)
  for detail in coverage.problems:
    problems.add detail

  # Step 6: recheck the subject and the executable identities.
  let subjectAfter = subjectDigest(root)
  if subjectAfter != subject:
    problems.add "the qualification subject changed during the qualification"
  for executable in executables:
    let binary = executable["binary"].getStr
    let path = root / "bin" / binary
    let digestNow = if fileExists(path): sha256File(path) else: ""
    if digestNow != executable["sha256"].getStr:
      problems.add "the executable '" & binary & "' changed during the " &
        "qualification"

  var doc = newJObject()
  doc["schema_version"] = %ReceiptSchemaVersion
  doc["witness_schema_version"] = %WitnessSchemaVersion
  # The ACT identity is EXPLICITLY supplied or absent. A permanent
  # qualification receipt never silently inherits the metadata of a
  # historical ACT (F18, W0D).
  if actId.len > 0:
    doc["act_id"] = %actId
  if amendment.len > 0:
    doc["amendment"] = %amendment
  doc["subject_sha256"] = %subject
  doc["subject_files"] = %manifest.entries.len
  doc["subject_exclusions"] = %manifest.excluded
  doc["subject_authority"] = %($manifest.authority)
  # The SUBJECT RECONCILIATION is published, so that the conservation
  # invariant of the subject is VERIFIABLE from the receipt alone and not
  # merely asserted by the generator (W0).
  #
  # The three counts are equal for an EXACT subject:
  #
  #   subject_tracked_inputs   the eligible inputs of the Git index
  #   subject_hashed_inputs    the inputs that the subject actually hashed
  #   subject_published_inputs the inputs of the published manifest
  #
  # and the untracked count is ZERO. An untracked input that the
  # compilation or the qualification consumed does not participate in the
  # subject, and the qualification FAILS when it exists.
  doc["subject_tracked_inputs"] = %trackedInputCount
  doc["subject_hashed_inputs"] = %manifest.entries.len
  doc["subject_published_inputs"] = %manifest.entries.len
  doc["subject_untracked_inputs"] = %untrackedInputCount
  doc["subject_uncovered_inputs"] = %uncoveredInputCount
  # The subject manifest is published in full, so that the coverage of the
  # subject is verifiable and not merely a cardinality (F16, W0B).
  var manifestArray = newJArray()
  for entry in manifest.entries:
    var node = newJObject()
    node["path"] = %entry.path
    node["mode"] = %entry.mode
    node["digest"] = %entry.digest
    manifestArray.add(node)
  doc["subject_manifest"] = manifestArray
  # The tested commit is DISTINCT from the evidence-only commit that
  # publishes the receipt. The receipt never requires a self-referential
  # commit identity (F18, W0D).
  let testedHead = observedGitHead(root)
  if testedHead.len > 0:
    doc["tested_head"] = %testedHead
  # The registry identity is the digest of the DISTINCT mandatory
  # obligations. It binds the receipt to the registry that was qualified
  # (F17, F19, W0D).
  doc["registry_sha256"] = %registryDigest()
  doc["registry_entries"] = %allWitnesses().len
  doc["unique_mandatory_obligations"] = %uniqueWitnessIds().len
  doc["duplicate_registry_ids"] = %duplicateWitnessIds()
  doc["witnesses_executed"] = %allRecords.len
  doc["distinct_witnesses"] = %executedIds.len
  doc["distinct_witness_case_pairs"] = %distinctCasePairs(allRecords)
  doc["mandatory_witnesses_required"] = %uniqueWitnessIds().len
  doc["mandatory_witnesses_executed"] = %(uniqueWitnessIds().len - coverage.missing.len)
  doc["mandatory_witnesses_missing"] = %coverage.missing.len
  doc["assertion_records"] = %assertions
  doc["assertions_executed"] = %assertions
  # The platform and the run identity are OBSERVED, not declared. The
  # qualification run has its own identity, which is distinct from the
  # tested commit (F18, W0D).
  var platform = newJObject()
  platform["os"] = %observedOperatingSystem()
  platform["architecture"] = %observedArchitecture()
  platform["nim_version"] = %observedNimVersion()
  doc["platform"] = platform
  doc["qualification_run_id"] = %qualificationRunId(subject)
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
  for id in coverage.missing:
    missingArray.add(%id)
  doc["missing_witnesses"] = missingArray
  var problemArray = newJArray()
  for problem in problems:
    problemArray.add(%problem)
  doc["problems"] = problemArray
  doc["status"] = %(if problems.len == 0: "passed" else: "failed")

  # Receipt custody: an ordinary run never overwrites the committed
  # historical evidence (R11, W1). The ordinary output lives in an ignored
  # build directory; an exact receipt is promoted explicitly.
  let ordinary = root / EvidenceDirName / "receipt.json"
  createDir(ordinary.parentDir)
  writeFile(ordinary, $doc & "\n")
  echo "receipt written: ", ordinary
  if promote:
    let promoted = root / HistoricalReceipt
    createDir(promoted.parentDir)
    writeFile(promoted, $doc & "\n")
    echo "receipt promoted: ", promoted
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
