## Test receipt generator for Elephant Ass Wiper.
##
## The receipt reports the witnesses that were actually executed, not a
## claimed count. The subject identity is the tree object of the tested
## source, recorded separately from the evidence files so that committing
## the receipt does not invalidate its own subject.

import std/[os, osproc, strutils, json, streams]

proc repoRoot(): string =
  ## Resolves the repository root.
  currentSourcePath().parentDir().parentDir()

proc runSuite(name: string, binary: string): (int, seq[string]) =
  ## Runs a test suite and collects its executed witness identifiers.
  var ids: seq[string] = @[]
  let path = repoRoot() / "bin" / binary
  if not fileExists(path):
    return (-1, ids)
  let process = startProcess(path, args = @[],
                             workingDir = repoRoot(),
                             options = {poStdErrToStdOut})
  if process == nil:
    return (-1, ids)
  let output = process.outputStream.readAll()
  let code = process.waitForExit()
  for line in output.splitLines():
    let trimmed = line.strip()
    if trimmed.startsWith("PASS  ") or trimmed.startsWith("FAIL  "):
      let parts = trimmed.splitWhitespace()
      if parts.len >= 2:
        ids.add(parts[1])
  (code, ids)

proc main(): int =
  let root = repoRoot()
  let subject = "UNSET"
  let subjectArg = commandLineParams()
  var subjectOid = ""
  for i, arg in subjectArg:
    if arg == "--subject" and i + 1 < subjectArg.len:
      subjectOid = subjectArg[i + 1]
  if subjectOid.len == 0:
    echo "usage: receipt --subject <tree-oid>"
    return 2

  let suites = [
    ("unit", "test_unit"),
    ("integration", "test_integration"),
    ("contract", "test_contract")
  ]

  var allIds: seq[string] = @[]
  var failed = 0
  var suiteResults: seq[JsonNode] = @[]
  for (suiteName, binary) in suites:
    let (code, ids) = runSuite(suiteName, binary)
    if code != 0:
      inc failed
    for id in ids:
      allIds.add id
    var entry = newJObject()
    entry["suite"] = %suiteName
    entry["exit_code"] = %code
    entry["witnesses_executed"] = %ids.len
    suiteResults.add entry

  var unique: seq[string] = @[]
  for id in allIds:
    if id notin unique:
      unique.add id

  var doc = newJObject()
  doc["act_id"] = %"ACT-EAW-M0-FOUNDATION-AND-CNPG-RECON-01"
  doc["subject_tree_oid"] = %subjectOid
  doc["witnesses_executed"] = %allIds.len
  doc["distinct_witnesses"] = %unique.len
  var suiteArray = newJArray()
  for entry in suiteResults:
    suiteArray.add entry
  doc["suites"] = suiteArray
  var witnessArray = newJArray()
  for id in unique:
    witnessArray.add %id
  doc["distinct_witness_ids"] = witnessArray
  doc["status"] = %(if failed == 0: "passed" else: "failed")

  let target = root / ".factory" / "evidence" /
    "ACT-EAW-M0-FOUNDATION-AND-CNPG-RECON-01" / "05-test-receipt.json"
  writeFile(target, $doc & "\n")
  echo "receipt written: ", target
  echo "witnesses executed: ", allIds.len, " (", unique.len, " distinct)"
  if failed > 0:
    return 1
  return 0

when isMainModule:
  quit(main())
