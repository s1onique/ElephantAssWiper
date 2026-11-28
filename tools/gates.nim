## Repository invariant gates for Elephant Ass Wiper.
##
## A small Nim implementation of the repository rules. It is deliberately
## minimal: it checks the invariants that are cheap to verify mechanically
## and that a human reviewer would otherwise have to repeat.

import std/[os, strutils]

const
  MaxSourceLines* = 500
    ## ENG-03: maximum physical lines per handwritten source or test file.

  ScannedExtensions* = @[".nim"]
    ## Only Nim sources are subject to the source-length gate.

  RequiredWitnesses* = [
    "T01", "T02", "T03", "T04", "T05", "T06", "T07", "T08", "T09",
    "T10", "T11", "T12", "T13", "T14", "T15", "T16", "T17", "T18",
    "T19", "T20", "T21", "T22", "T23", "T24", "T25", "T26", "T27",
    "T28", "T29", "T30"
  ]
    ## Every mandatory witness must be present in the test sources.

  ScannedRoots* = @["src", "tests", "tools"]
    ## The directories scanned by the source-length gate.

  ForbiddenRuntimePatterns* = @["python3 ", "python ", "node --", "node -",
                               "cargo build", "cargo run", "go run",
                               "require(\"", "import subprocess",
                               "from subprocess"]
    ## ENG-02: no Python, Go, Rust or Node.js runtime dependencies.
    ##
    ## The patterns target actual runtime invocations, so that ordinary
    ## identifiers such as ``node`` in a loop do not trigger a false
    ## positive.

  GateImplementation* = "tools/gates.nim"
    ## The gate implementation necessarily mentions the forbidden runtimes in
    ## its own pattern list, so it is exempt from the ENG-02 check.

type
  GateFailure* = object
    ## A single failed gate.
    rule*: string
    detail*: string

proc countLines(path: string): int =
  ## Counts the physical lines of a file.
  try:
    for _ in lines(path):
      inc result
  except CatchableError:
    return -1

proc collectSources(root: string): seq[string] =
  ## Collects the Nim sources under a directory.
  if not dirExists(root):
    return @[]
  for path in walkDirRec(root):
    if path.splitFile().ext in ScannedExtensions:
      result.add(path)

proc checkSourceLength(failures: var seq[GateFailure],
                       root: string): int =
  ## ENG-03: rejects any handwritten source or test file that is too long.
  for path in collectSources(root):
    let count = countLines(path)
    if count > MaxSourceLines:
      failures.add(GateFailure(rule: "ENG-03",
        detail: path & " has " & $count & " lines (limit " &
          $MaxSourceLines & ")"))
      inc result
  result

proc checkRequiredWitnesses(failures: var seq[GateFailure],
                            source: string): int =
  ## ENG-08/ENG-04: every mandatory witness must be present.
  var missing = 0
  for witness in RequiredWitnesses:
    if witness notin source:
      failures.add(GateFailure(rule: "ENG-04",
        detail: "mandatory witness " & witness & " is not implemented"))
      inc missing
  missing

proc checkForbiddenRuntimes(failures: var seq[GateFailure],
                             root: string): int =
  ## ENG-02: no Python, Go, Rust or Node.js runtime dependency.
  var found = 0
  for path in collectSources(root):
    if path.endsWith(GateImplementation):
      continue
    try:
      let content = readFile(path)
      for pattern in ForbiddenRuntimePatterns:
        if pattern in content:
          failures.add(GateFailure(rule: "ENG-02",
            detail: path & " references the forbidden runtime '" & pattern & "'"))
          inc found
    except CatchableError:
      discard
  found

proc checkLicense(failures: var seq[GateFailure]): int =
  ## The upstream LICENSE file must be preserved.
  if not fileExists("LICENSE"):
    failures.add(GateFailure(rule: "W1", detail: "LICENSE is missing"))
    return 1
  0

proc main(): int =
  var failures: seq[GateFailure] = @[]
  var witnessText = ""
  for path in collectSources("tests"):
    try:
      witnessText.add readFile(path)
    except CatchableError:
      discard

  for root in ScannedRoots:
    discard checkSourceLength(failures, root)
  discard checkRequiredWitnesses(failures, witnessText)
  for root in ScannedRoots:
    discard checkForbiddenRuntimes(failures, root)
  discard checkLicense(failures)

  if failures.len == 0:
    echo "GATES: PASS"
    echo "  source-length limit: ", MaxSourceLines, " lines"
    echo "  mandatory witnesses:  ", RequiredWitnesses.len
    return 0
  echo "GATES: FAIL"
  for failure in failures:
    echo "  [", failure.rule, "] ", failure.detail
  quit(1)

when isMainModule:
  quit(main())
