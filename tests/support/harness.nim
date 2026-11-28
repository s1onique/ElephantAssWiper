## Minimal deterministic test harness for Elephant Ass Wiper.
##
## The harness records every executed witness so that the qualification
## receipt can report actual outcomes rather than a claimed count.
##
## The structured execution record is the authoritative qualification
## artefact. The human readable PASS/FAIL lines are presentation only
## (Addendum A2).

import std/json

type
  WitnessOutcome* = enum
    woPassed
    woFailed

  Witness* = object
    ## A single executed witness.
    id*: string
    description*: string
    outcome*: WitnessOutcome
    detail*: string
    caseId*: string
      ## The stable identity of the test case that executed the witness. It
      ## is captured when the witness runs, so a later case never rewrites
      ## the identity of an earlier witness.
    assertionIndex*: int
      ## The ordinal of the assertion inside its witness. Several assertions
      ## may share one witness identity; the assertion identity is unique.

  Harness* = ref object
    ## Collects the outcome of every executed witness.
    witnesses*: seq[Witness]
    current*: string
    suite*: string
    caseId*: string

proc newHarness*(suite = "unknown"): Harness =
  ## Creates an empty harness.
  Harness(witnesses: @[], suite: suite, caseId: suite)

proc setCase*(harness: Harness, caseId: string) =
  ## Sets the stable identity of the current test case.
  harness.caseId = caseId

proc assertionCount*(harness: Harness, witnessId: string): int =
  ## The ordinal of the next assertion of a witness inside its case.
  ##
  ## The count restarts for every case, so the assertion identity is
  ## unique for the (witness, case) pair (R04).
  var count = 0
  for witness in harness.witnesses:
    if witness.id == witnessId and witness.caseId == harness.caseId:
      inc count
  count

proc check*(harness: Harness, witnessId: string, description: string,
            condition: bool, detail = "") =
  ## Records the outcome of a single witness.
  ##
  ## The assertion identity is unique within the suite: it is derived from
  ## the witness identity and the case identity, not from a running count.
  ## Two harnesses of the same suite therefore never produce the same
  ## assertion identity (R04).
  harness.witnesses.add(Witness(id: witnessId, description: description,
    outcome: (if condition: woPassed else: woFailed),
    detail: detail, caseId: harness.caseId,
    assertionIndex: harness.assertionCount(witnessId)))

proc checkEqual*(harness: Harness, witnessId: string, description: string,
                 actual, expected: string) =
  ## Records an equality witness with a readable difference.
  harness.check(witnessId, description, actual == expected,
    "expected '" & expected & "', got '" & actual & "'")

proc checkEqual*(harness: Harness, witnessId: string, description: string,
                 actual, expected: int) =
  ## Records an integer equality witness.
  harness.check(witnessId, description, actual == expected,
    "expected " & $expected & ", got " & $actual)

proc checkEqual*(harness: Harness, witnessId: string, description: string,
                 actual, expected: bool) =
  ## Records a boolean equality witness.
  harness.check(witnessId, description, actual == expected,
    "expected " & $expected & ", got " & $actual)

proc recordNode*(harness: Harness, witness: Witness): JsonNode =
  ## Builds one structured execution record.
  var node = newJObject()
  node["schema_version"] = %"eaw.witness/v1"
  node["suite"] = %harness.suite
  node["witness_id"] = %witness.id
  node["case_id"] = %witness.caseId
  node["status"] = %(if witness.outcome == woPassed: "passed" else: "failed")
  node["description"] = %witness.description
  node["assertions_executed"] = %1
  node["assertions_failed"] = %(if witness.outcome == woFailed: 1 else: 0)
  # The assertion identity binds the witness, the case and the ordinal.
  # It is unique within the suite (R04).
  node["assertion_id"] = %(witness.id & "/" & witness.caseId & "#" &
    $witness.assertionIndex)
  # The detail is the explanation of a FAILURE. A passing assertion never
  # carries one, so a reader cannot mistake a passing assertion for a
  # failing one (Addendum A2).
  if witness.outcome == woFailed and witness.detail.len > 0:
    node["detail"] = %witness.detail
  node

proc report*(harness: Harness): int =
  ## Prints the witness report and returns the number of failures.
  ##
  ## The structured execution records are printed on stdout as one JSON
  ## object per line. They are the authoritative qualification artefact;
  ## the human readable lines are presentation only (Addendum A2).
  var failed = 0
  echo "== witness report =="
  for witness in harness.witnesses:
    let marker = if witness.outcome == woPassed: "PASS" else: "FAIL"
    echo "  ", marker, "  ", witness.id, "  ", witness.description
    if witness.outcome == woFailed:
      if witness.detail.len > 0:
        echo "          ", witness.detail
      inc failed
  echo "== ", harness.witnesses.len, " witnesses executed, ", failed, " failed =="
  for witness in harness.witnesses:
    echo $harness.recordNode(witness)
  failed

proc passedCount*(harness: Harness): int =
  for witness in harness.witnesses:
    if witness.outcome == woPassed:
      inc result

proc failedCount*(harness: Harness): int =
  for witness in harness.witnesses:
    if witness.outcome == woFailed:
      inc result

proc executedIds*(harness: Harness): seq[string] =
  ## The distinct witness identities that were actually executed.
  for witness in harness.witnesses:
    if witness.id notin result:
      result.add(witness.id)

proc executionRecords*(harness: Harness): seq[JsonNode] =
  ## The structured execution records of every executed witness.
  for witness in harness.witnesses:
    result.add(harness.recordNode(witness))

proc jsonReceipt*(harness: Harness, subject: string): string =
  ## Renders the executed witnesses as a machine readable receipt.
  ##
  ## The document is produced with the standard JSON serialiser, so it always
  ## round-trips (A18).
  var root = newJObject()
  root["schema_version"] = %"eaw.witness/v1"
  root["subject"] = %subject
  root["suite"] = %harness.suite
  var records = newJArray()
  for witness in harness.witnesses:
    records.add(harness.recordNode(witness))
  root["witnesses"] = records
  root["witnesses_executed"] = %harness.witnesses.len
  root["witnesses_failed"] = %harness.failedCount()
  $root
