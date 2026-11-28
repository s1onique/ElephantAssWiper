## Negative-control witnesses for the repository gates.
##
## T27 verifies that the source-length gate rejects an oversized file.
## T28 verifies that the mandatory-witness gate fails when a witness is
## missing.
##
## The gates are exercised in an isolated temporary copy of the repository,
## so the production tree is never modified (F09, A20). A negative control
## that overwrote a tracked source file would be a defect in the
## qualification itself, not a proof of anything.

import std/[os, strutils]

import ../../src/eaw/adapters/process_runner
import ../support/harness
import ../support/qualification

proc repoRoot(): string =
  currentSourcePath().parentDir().parentDir().parentDir()

proc gatesBinary(): string =
  repoRoot() / "bin" / "gates"

proc runGates(root: string): (int, string) =
  ## Runs the gate binary against a specific repository root.
  ##
  ## The gate execution is bounded, so a gate regression cannot hang the
  ## contract suite (F16).
  let execution = runBoundedProcess(gatesBinary(), @[], 60000,
    4 * 1024 * 1024, root)
  (execution.exitCode, execution.stdout & execution.stderr)

proc isolatedCopy(): string =
  ## Creates an isolated copy of the qualification subject.
  ##
  ## The copy carries the sources, the tests, the tools and the license, so
  ## that the gate sees a complete subject without touching the production
  ## tree (F09).
  let source = repoRoot()
  let target = getTempDir() / ("eaw-gate-control-" & $getCurrentProcessId())
  removeDir(target)
  createDir(target)
  for dirName in ["src", "tests", "tools"]:
    copyDir(source / dirName, target / dirName)
  for name in ["Makefile", "eaw.nimble", "LICENSE", "AGENTS.md"]:
    if fileExists(source / name):
      copyFile(source / name, target / name)
  target

proc runGateContracts*(): int =
  let harness = newHarness("contract")

  if not fileExists(gatesBinary()):
    stderr.writeLine("the gates binary must be built before the gate tests run")
    return 1

  # The production tree must never change during the negative controls.
  let witnessFile = repoRoot() / "tests" / "unit" / "main.nim"
  let originalWitness = readFile(witnessFile)
  let gatesFile = repoRoot() / "tools" / "gates.nim"
  let originalGates = readFile(gatesFile)

  harness.setCase("source-length-gate")
  # The unmodified repository passes every gate.
  let (baselineCode, baselineOut) = runGates(repoRoot())
  harness.checkEqual("T27", "the unmodified repository passes the gates",
    baselineCode, 0)
  harness.check("T27", "the gate report mentions the source length limit",
    baselineOut.contains("source-length limit"))

  # T27 the source-length gate rejects a 501-line source file, in isolation.
  let oversizedRoot = isolatedCopy()
  let oversized = oversizedRoot / "src" / "eaw" / "domain" /
    "eaw-oversized-probe.nim"
  var lines = newSeq[string]()
  for i in 0 .. 501:
    lines.add("## probe line " & $i)
  writeFile(oversized, lines.join("\n"))
  let (oversizedCode, oversizedOut) = runGates(oversizedRoot)
  harness.check("T27", "the source-length gate rejects a 501-line file",
    oversizedCode != 0)
  harness.check("T27", "the gate names the ENG-03 rule",
    oversizedOut.contains("ENG-03"))
  harness.check("T27", "the gate names the offending file",
    oversizedOut.contains("eaw-oversized-probe.nim"))
  removeDir(oversizedRoot)

  harness.setCase("witness-gate")
  # T28 the mandatory-witness gate fails when a witness is missing, in
  # isolation.
  let witnessRoot = isolatedCopy()
  # Every test source is replaced, because the mandatory witness identifiers
  # are spread across the whole test tree.
  for path in walkDirRec(witnessRoot / "tests"):
    if path.splitFile().ext == ".nim":
      writeFile(path, "## probe: the mandatory witness is intentionally absent\n")
  let (witnessCode, witnessOut) = runGates(witnessRoot)
  harness.check("T28", "the gate fails when a mandatory witness is missing",
    witnessCode != 0)
  harness.check("T28", "the gate names a missing witness",
    witnessOut.contains("is not implemented"))
  harness.check("T28", "the gate names the ENG-04 rule",
    witnessOut.contains("ENG-04"))
  removeDir(witnessRoot)

  # The production tree is unchanged: the negative controls are isolated.
  harness.check("T28", "the negative controls did not modify the test source",
    readFile(witnessFile) == originalWitness)
  harness.check("T28", "the negative controls did not modify the gate source",
    readFile(gatesFile) == originalGates)

  # The repository passes again once the isolated probes are removed.
  let (restoredCode, restoredOut) = runGates(repoRoot())
  harness.setCase("source-length-gate")
  harness.checkEqual("T27", "the repository passes once the probes are removed",
    restoredCode, 0)
  harness.setCase("witness-gate")
  harness.check("T28", "the restored gate report shows no failure",
    restoredOut.contains("GATES: PASS"))

  let failures = harness.report()
  if failures > 0:
    return 1
  return 0
