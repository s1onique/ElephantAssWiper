## Shared qualification validation logic for Elephant Ass Wiper.
##
## The receipt generator and the qualification negative controls apply the
## identical rules, so the controls really qualify the gate.
##
## The module is pure: it performs no I/O beyond the explicit subject
## digest computation.

import std/[json, os, strutils, algorithm]

import ../../src/eaw/adapters/digest

import ./registry

type
  CoverageResult* = object
    ## The result of a coverage evaluation.
    ok*: bool
    missing*: seq[string]
      ## The mandatory witnesses that were not executed.
    unknown*: seq[string]
      ## The executed identities that are not in the registry.
    problems*: seq[string]
      ## The human readable reasons of the rejection.

  RecordResult* = object
    ## The result of a structured record validation.
    ok*: bool
    problems*: seq[string]

  SuiteResult* = object
    ## The result of a suite coverage evaluation.
    ok*: bool
    missingSuites*: seq[string]
    problems*: seq[string]

proc evaluateRecords*(records: seq[JsonNode]): RecordResult =
  ## Validates a set of structured execution records.
  ##
  ## A malformed record, a failed record, a skipped record, a record without
  ## an assertion and a duplicated identity all prohibit the qualification
  ## (Addendum A2, Q03, Q04, Q05, A08).
  var seen: seq[string] = @[]
  for record in records:
    if record.kind != JObject:
      result.problems.add "an execution record is not an object"
      result.ok = false
      return
    for field in ["schema_version", "suite", "witness_id", "case_id", "status",
                  "assertions_executed", "assertions_failed"]:
      if not record.hasKey(field):
        result.problems.add "an execution record is missing the field '" &
          field & "'"
        result.ok = false
        return
    if record["schema_version"].getStr != WitnessSchemaVersion:
      result.problems.add "an execution record carries an unknown schema version"
      result.ok = false
      return
    let key = record["suite"].getStr & "/" & record["witness_id"].getStr &
      "/" & record["case_id"].getStr & "/" &
      (if record.hasKey("assertion_id"): record["assertion_id"].getStr else: "0")
    if key in seen:
      result.problems.add "the execution identity '" & key & "' is duplicated"
      result.ok = false
      return
    seen.add(key)
    if record["assertions_executed"].getInt < 1:
      result.problems.add "the witness '" & record["witness_id"].getStr &
        "' executed no assertion"
      result.ok = false
      return
    if record["status"].getStr != "passed":
      result.problems.add "the witness '" & record["witness_id"].getStr &
        "' did not pass"
      result.ok = false
      return
  if records.len == 0:
    result.problems.add "no execution record was produced"
    result.ok = false
    return
  result.ok = true

proc evaluateCoverage*(sourceText: string,
                       executedIds: seq[string]): CoverageResult =
  ## Compares the executed identities with the mandatory registry.
  ##
  ## Source-code presence is NOT execution evidence: the ``sourceText``
  ## argument only documents that the source mentions a witness. The
  ## coverage decision rests exclusively on the executed identities (F08,
  ## Q01).
  var known: seq[string] = @[]
  for witness in allWitnesses():
    known.add(witness.id)
  for id in executedIds:
    if id notin known:
      result.unknown.add id
  for witness in allWitnesses():
    if witness.id notin executedIds:
      result.missing.add witness.id
  if result.missing.len > 0:
    result.problems.add "the mandatory witnesses were not executed: " &
      result.missing.join(", ")
  if result.unknown.len > 0:
    result.problems.add "unknown witness identities were executed: " &
      result.unknown.join(", ")
  result.ok = result.missing.len == 0 and result.unknown.len == 0

proc evaluateSuites*(required: seq[string],
                     executed: seq[string]): SuiteResult =
  ## Compares the executed suites with the mandatory suites.
  for name in required:
    if name notin executed:
      result.missingSuites.add name
  if result.missingSuites.len > 0:
    result.problems.add "the mandatory suites were not executed: " &
      result.missingSuites.join(", ")
  result.ok = result.missingSuites.len == 0

proc subjectFiles*(root: string): seq[string] =
  ## The complete tracked qualification subject of a repository root.
  ##
  ## Every tracked build and test input participates. Only the evidence
  ## files are excluded, because committing a receipt must not invalidate its
  ## own subject (F10).
  result = @[]
  for rootDir in ["src", "tools"]:
    let candidate = root / rootDir
    if dirExists(candidate):
      for path in walkDirRec(candidate):
        result.add(path)
  let testsDir = root / "tests"
  if dirExists(testsDir):
    for path in walkDirRec(testsDir):
      if path.splitFile().ext != ".json":
        result.add(path)
  for name in ["Makefile", "eaw.nimble", "LICENSE", "AGENTS.md", "README.md"]:
    let candidate = root / name
    if fileExists(candidate):
      result.add(candidate)
  let workflow = root / ".github" / "workflows"
  if dirExists(workflow):
    for path in walkDirRec(workflow):
      result.add(path)
  result.sort()

proc subjectDigest*(root: string): string =
  ## The content identity of the qualification subject.
  var accumulator = ""
  for path in subjectFiles(root):
    accumulator.add path & "\x00" & sha256File(path) & "\n"
  sha256(accumulator)

proc checkSourceLength*(root: string, limit: int): RecordResult =
  ## Checks the source-length rule of a subject root.
  ##
  ## A file that cannot be read fails the check closed (F19, A15).
  for dirName in ["src", "tests", "tools"]:
    let candidate = root / dirName
    if not dirExists(candidate):
      result.problems.add "the mandatory source root '" & dirName &
        "' is missing"
      result.ok = false
      continue
    for path in walkDirRec(candidate):
      if path.splitFile().ext != ".nim":
        continue
      if not fileExists(path):
        result.problems.add path & " is a tracked source that cannot be read, " &
          "so the source-length limit cannot be verified"
        result.ok = false
        continue
      try:
        var count = 0
        for _ in lines(path):
          inc count
        if count > limit:
          result.problems.add path & " has " & $count & " lines (limit " &
            $limit & ")"
          result.ok = false
      except CatchableError:
        result.problems.add path & " could not be read, so the source-length " &
          "limit cannot be verified"
        result.ok = false
  result.ok = result.problems.len == 0
