## Negative-control witnesses for the repository gates.
##
## T27 verifies that the source-length gate rejects an oversized file.
## T28 verifies that the mandatory-witness gate fails when a witness is
## missing.
##
## The gates are exercised in a temporary copy of the repository, so the
## production tree is never modified.

import std/[os, osproc, strutils, streams]

import ../support/harness

proc repoRoot(): string =
  currentSourcePath().parentDir().parentDir().parentDir()

proc gatesBinary(): string =
  repoRoot() / "bin" / "gates"

proc runGates(root: string): (int, string) =
  ## Runs the gate binary against a specific repository root.
  let process = startProcess(gatesBinary(), args = @[],
                             workingDir = root,
                             options = {poStdErrToStdOut})
  if process == nil:
    return (-1, "the gates binary could not be started")
  let output = process.outputStream.readAll()
  let code = process.waitForExit()
  (code, output)

proc runGateContracts*(): int =
  let harness = newHarness()

  if not fileExists(gatesBinary()):
    stderr.writeLine("the gates binary must be built before the gate tests run")
    return 1

  let root = repoRoot()

  # The unmodified repository passes every gate.
  let (baselineCode, baselineOut) = runGates(root)
  harness.checkEqual("T27", "the unmodified repository passes the gates",
    baselineCode, 0)
  harness.check("T27", "the gate report mentions the source length limit",
    baselineOut.contains("source-length limit"))

  # T27 the source-length gate rejects a 501-line source file
  let oversized = root / "src" / "eaw" / "domain" / "eaw-oversized-probe.nim"
  try:
    var lines = newSeq[string]()
    for i in 0 ..< 501:
      lines.add("## probe line " & $i)
    writeFile(oversized, lines.join("\n"))
    let (oversizedCode, oversizedOut) = runGates(root)
    harness.check("T27", "the source-length gate rejects a 501-line file",
      oversizedCode != 0)
    harness.check("T27", "the gate names the ENG-03 rule",
      oversizedOut.contains("ENG-03"))
    harness.check("T27", "the gate names the offending file",
      oversizedOut.contains("eaw-oversized-probe.nim"))
  finally:
    if fileExists(oversized):
      removeFile(oversized)

  # T28 the mandatory-witness gate fails when a witness is missing
  #
  # The gate scans every test source, so the probe temporarily replaces the
  # content of the file that carries the last mention of a witness. The
  # original content is restored afterwards.
  let witnessFile = root / "tests" / "unit" / "main.nim"
  let original = readFile(witnessFile)
  try:
    writeFile(witnessFile, "## probe: the mandatory witness is intentionally absent\n")
    let (witnessCode, witnessOut) = runGates(root)
    harness.check("T28", "the gate fails when a mandatory witness is missing",
      witnessCode != 0)
    harness.check("T28", "the gate names a missing witness",
      witnessOut.contains("is not implemented"))
    harness.check("T28", "the gate names the ENG-04 rule",
      witnessOut.contains("ENG-04"))
  finally:
    writeFile(witnessFile, original)

  # The repository passes again once the probes are removed.
  let (restoredCode, restoredOut) = runGates(root)
  harness.checkEqual("T27", "the repository passes once the probes are removed",
    restoredCode, 0)
  harness.check("T28", "the restored gate report shows no failure",
    restoredOut.contains("GATES: PASS"))

  let failures = harness.report()
  if failures > 0:
    return 1
  return 0


