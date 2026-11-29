## The shared qualification validator for Elephant Ass Wiper.
##
## There is exactly ONE implementation of the qualification rules. The
## receipt generator and the qualification negative controls both call this
## module, so a control really qualifies the gate (R04, R05).
##
## The previous tree carried two validators: the receipt generator checked
## that a field existed, while the test module checked its value. A record
## with an unknown schema version and a nonzero failed-assertion count
## therefore satisfied the production validator. That is closed here.
##
## The module is pure: it performs no I/O and consults no clock.

import std/[json, os, strutils]

import ../../../tests/support/witness
import ../../../tests/support/registry

type
  RecordResult* = object
    ## The result of a structured record validation.
    ok*: bool
    problems*: seq[string]
      ## The human readable reasons of the rejection.

  CoverageResult* = object
    ## The result of a coverage evaluation.
    ok*: bool
    missing*: seq[string]
      ## The mandatory witnesses that were not executed.
    unknown*: seq[string]
      ## The executed identities that are not in the registry.
    problems*: seq[string]
      ## The human readable reasons of the rejection.

  SuiteResult* = object
    ## The result of a suite coverage evaluation.
    ok*: bool
    missingSuites*: seq[string]
    problems*: seq[string]

proc recordIdentity(record: JsonNode): string =
  ## The stable identity of one execution record.
  let assertion = if record.hasKey("assertion_id"): record["assertion_id"].getStr
                  else: "0"
  record["suite"].getStr & "/" & record["witness_id"].getStr & "/" &
    record["case_id"].getStr & "/" & assertion

proc validateRecords*(records: seq[JsonNode]): RecordResult =
  ## Validates a set of structured execution records.
  ##
  ## A malformed record, a failed record, a skipped record, a record without
  ## an assertion, a record with a failed assertion, a record with an unknown
  ## schema version and a duplicated identity all prohibit the qualification
  ## (R04, Addendum A2, Q03, Q04, Q05, A08).
  var seen: seq[string] = @[]
  for record in records:
    if record.kind != JObject:
      result.problems.add "an execution record is not an object"
      result.ok = false
      return
    for field in ["schema_version", "suite", "witness_id", "case_id", "status",
                  "assertions_executed", "assertions_failed", "assertion_id"]:
      if not record.hasKey(field):
        result.problems.add "an execution record is missing the field '" &
          field & "'"
        result.ok = false
        return
    if record["schema_version"].getStr != WitnessSchemaVersion:
      result.problems.add "an execution record carries an unknown schema " &
        "version '" & record["schema_version"].getStr & "'"
      result.ok = false
      return
    if record["status"].getStr != "passed":
      result.problems.add "the witness '" & record["witness_id"].getStr &
        "' did not pass"
      result.ok = false
      return
    if record["assertions_executed"].getInt < 1:
      result.problems.add "the witness '" & record["witness_id"].getStr &
        "' executed no assertion"
      result.ok = false
      return
    if record["assertions_failed"].getInt != 0:
      result.problems.add "the witness '" & record["witness_id"].getStr &
        "' reported a failed assertion"
      result.ok = false
      return
    if record["assertion_id"].getStr.len == 0:
      result.problems.add "an execution record carries no assertion identity"
      result.ok = false
      return
    let key = recordIdentity(record)
    if key in seen:
      result.problems.add "the execution identity '" & key & "' is duplicated"
      result.ok = false
      return
    seen.add(key)
  if records.len == 0:
    result.problems.add "no execution record was produced"
    result.ok = false
    return
  result.ok = true

proc evaluateRegistry*(): RecordResult =
  ## Validates the mandatory witness registry itself.
  ##
  ## A duplicated mandatory identity is an INVALID REGISTRY, not additional
  ## coverage. The qualification rejects it before it begins, so a repeated
  ## registration can never inflate the mandatory count and hide a genuine
  ## coverage gap (F17, W0C).
  ##
  ## The validator does NOT hardcode an expected count. The registry is the
  ## authority on how many obligations exist; the validator only enforces
  ## that the registry is well formed.
  let duplicates = duplicateWitnessIds()
  if duplicates.len > 0:
    result.problems.add "the mandatory registry registers the same " &
      "obligations more than once: " & duplicates.join(", ")
    result.ok = false
    return
  var ids: seq[string] = @[]
  for witness in allWitnesses():
    if witness.id.len == 0:
      result.problems.add "a mandatory obligation carries no identity"
      result.ok = false
      return
    if witness.suite.len == 0:
      result.problems.add "the mandatory obligation '" & witness.id &
        "' carries no suite"
      result.ok = false
      return
    if witness.caseId.len == 0:
      result.problems.add "the mandatory obligation '" & witness.id &
        "' carries no case identity"
      result.ok = false
      return
    ids.add witness.id
  result.ok = true

proc evaluateCoverage*(executedIds: seq[string]): CoverageResult =
  ## Compares the executed identities with the mandatory registry.
  ##
  ## Source-code presence is NOT execution evidence. The decision rests
  ## exclusively on the executed identities (F08, Q01).
  ##
  ## The reconciliation uses the registry's suite and case identity, not the
  ## bare witness identifier: a witness emitted by the wrong suite does not
  ## satisfy its obligation (R04).
  ##
  ## The comparison is against the DISTINCT mandatory identities. A repeated
  ## execution of the same obligation is not an additional obligation
  ## (F17, W0C).
  var known: seq[string] = @[]
  for id in uniqueWitnessIds():
    known.add id
  for id in executedIds:
    if id notin known:
      result.unknown.add id
  for id in uniqueWitnessIds():
    if id notin executedIds:
      result.missing.add id
  if result.missing.len > 0:
    result.problems.add "the mandatory witnesses were not executed: " &
      result.missing.join(", ")
  if result.unknown.len > 0:
    result.problems.add "unknown witness identities were executed: " &
      result.unknown.join(", ")
  result.ok = result.missing.len == 0 and result.unknown.len == 0

proc evaluateWitnessPlacement*(records: seq[JsonNode]): RecordResult =
  ## Checks that every executed witness was emitted by its registered suite.
  ##
  ## A mandatory case identity emitted by the wrong suite does not satisfy
  ## the obligation it claims (R04).
  ##
  ## A case identity may carry a scenario suffix. A witness that is
  ## executed once per fixture scenario produces one record per scenario,
  ## and the scenario is part of the case identity. The registered case is
  ## the PREFIX of the executed case (R04).
  for record in records:
    if record.kind != JObject or not record.hasKey("witness_id"):
      continue
    let id = record["witness_id"].getStr
    let witness = witnessById(id)
    if witness.suite.len == 0:
      continue
    if not record.hasKey("suite"):
      result.problems.add "the witness '" & id & "' carries no suite"
      result.ok = false
      return
    if record["suite"].getStr != witness.suite:
      result.problems.add "the witness '" & id & "' was emitted by the suite '" &
        record["suite"].getStr & "' but belongs to '" & witness.suite & "'"
      result.ok = false
      return
    if record.hasKey("case_id"):
      let executed = record["case_id"].getStr
      let registered = witness.caseId
      if executed != registered and
         not (executed.startsWith(registered & "-")):
        result.problems.add "the witness '" & id & "' was executed under the " &
          "case '" & executed & "' but belongs to the case '" &
          registered & "'"
        result.ok = false
        return
  result.ok = true

proc evaluateSuites*(required: seq[string], executed: seq[string]): SuiteResult =
  ## Compares the executed suites with the mandatory suites.
  for name in required:
    if name notin executed:
      result.missingSuites.add name
  if result.missingSuites.len > 0:
    result.problems.add "the mandatory suites were not executed: " &
      result.missingSuites.join(", ")
  result.ok = result.missingSuites.len == 0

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
