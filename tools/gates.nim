## Repository invariant gates for Elephant Ass Wiper.
##
## A small Nim implementation of the repository rules. It is deliberately
## minimal: it checks the invariants that are cheap to verify mechanically
## and that a human reviewer would otherwise have to repeat.

import std/[os, strutils]

import ../tests/support/registry
import ../src/eaw/adapters/digest

const
  MaxSourceLines* = 500
    ## ENG-03: maximum physical lines per handwritten source or test file.

  ScannedExtensions* = @[".nim"]
    ## Only Nim sources are subject to the source-length gate.

  ScannedRoots* = @["src", "tests", "tools"]
    ## The directories scanned by the source-length gate.

  LicenseFile* = "LICENSE"
    ## The upstream license file that must be preserved verbatim.

  LicenseDigest* = "307c6257a17d9d9c7f0a0d5d321fc1606fa53ef1e9da305b0d3012218f63393c"
    ## The expected SHA-256 digest of the preserved license. An empty digest
    ## disables the identity check, but the presence check still applies.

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

proc countLines(path: string): (int, bool) =
  ## Counts the physical lines of a file.
  ##
  ## The second result reports whether the file could be read. A mandatory
  ## input that cannot be read must fail the gate closed (F19, A15).
  try:
    var count = 0
    for _ in lines(path):
      inc count
    (count, true)
  except CatchableError:
    (-1, false)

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
  ##
  ## An unreadable file fails the gate closed (F19, A15).
  for path in collectSources(root):
    let (count, readable) = countLines(path)
    if not readable:
      failures.add(GateFailure(rule: "ENG-03",
        detail: path & " could not be read, so the source-length limit " &
          "cannot be verified"))
      inc result
    elif count > MaxSourceLines:
      failures.add(GateFailure(rule: "ENG-03",
        detail: path & " has " & $count & " lines (limit " &
          $MaxSourceLines & ")"))
      inc result
  result

proc checkRequiredWitnesses(failures: var seq[GateFailure],
                            source: string): int =
  ## ENG-08/ENG-04: every mandatory witness must be present.
  ##
  ## This is a supplementary source-presence lint. It is NOT execution
  ## evidence: the qualification gate compares the registry against the
  ## structured execution records (F08).
  var missing = 0
  for witness in allWitnesses():
    if witness.id notin source:
      failures.add(GateFailure(rule: "ENG-04",
        detail: "mandatory witness " & witness.id & " is not implemented"))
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
      failures.add(GateFailure(rule: "ENG-02",
        detail: path & " could not be read, so the forbidden runtime " &
          "patterns cannot be verified"))
      inc found
  found

proc checkLicense(failures: var seq[GateFailure]): int =
  ## The upstream LICENSE file must be preserved.
  if not fileExists(LicenseFile):
    failures.add(GateFailure(rule: "W1", detail: "LICENSE is missing"))
    return 1
  if LicenseDigest.len > 0:
    let actual = sha256File(LicenseFile)
    if actual != LicenseDigest:
      failures.add(GateFailure(rule: "W1",
        detail: "LICENSE was altered: expected " & LicenseDigest &
          ", got " & actual))
      return 1
  0

proc main(): int =
  var failures: seq[GateFailure] = @[]
  var witnessText = ""
  for path in collectSources("tests"):
    try:
      witnessText.add readFile(path)
    except CatchableError:
      failures.add(GateFailure(rule: "ENG-04",
        detail: path & " could not be read, so the mandatory witnesses " &
          "cannot be verified"))

  # A missing source root is a failure, not an empty scan (A16).
  for root in ScannedRoots:
    if not dirExists(root):
      failures.add(GateFailure(rule: "ENG-03",
        detail: "the mandatory source root '" & root & "' is missing"))

  for root in ScannedRoots:
    discard checkSourceLength(failures, root)
  discard checkRequiredWitnesses(failures, witnessText)
  for root in ScannedRoots:
    discard checkForbiddenRuntimes(failures, root)
  discard checkLicense(failures)

  if failures.len == 0:
    echo "GATES: PASS"
    echo "  source-length limit: ", MaxSourceLines, " lines"
    echo "  mandatory witnesses:  ", allWitnesses().len
    return 0
  echo "GATES: FAIL"
  for failure in failures:
    echo "  [", failure.rule, "] ", failure.detail
  quit(1)

when isMainModule:
  quit(main())
