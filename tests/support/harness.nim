## Minimal deterministic test harness for Elephant Ass Wiper.
##
## The harness records every executed witness so that the qualification
## receipt can report actual outcomes rather than a claimed count.

import std/[strutils, times, json]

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

  Harness* = ref object
    ## Collects the outcome of every executed witness.
    witnesses*: seq[Witness]
    current*: string

proc newHarness*(): Harness =
  ## Creates an empty harness.
  Harness(witnesses: @[])

proc check*(harness: Harness, witnessId: string, description: string,
            condition: bool, detail = "") =
  ## Records the outcome of a single witness.
  harness.witnesses.add(Witness(id: witnessId, description: description,
    outcome: (if condition: woPassed else: woFailed),
    detail: detail))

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

proc report*(harness: Harness): int =
  ## Prints the witness report and returns the number of failures.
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
  failed

proc passedCount*(harness: Harness): int =
  for witness in harness.witnesses:
    if witness.outcome == woPassed:
      inc result

proc failedCount*(harness: Harness): int =
  for witness in harness.witnesses:
    if witness.outcome == woFailed:
      inc result

proc jsonReceipt*(harness: Harness, subject: string): string =
  ## Renders the executed witnesses as a machine readable receipt.
  var parts: seq[string] = @[]
  for witness in harness.witnesses:
    let outcome = if witness.outcome == woPassed: "passed" else: "failed"
    parts.add("    {\"id\": \"" & witness.id & "\", \"description\": \"" &
      witness.description.escapeJson & "\", \"outcome\": \"" & outcome & "\"}")
  "{\n  \"subject\": \"" & subject & "\",\n  \"witnesses\": [\n" &
    parts.join(",\n") & "\n  ]\n}"
