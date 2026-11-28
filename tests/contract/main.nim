## Contract tests for the CLI and the observation schema of Elephant Ass Wiper.
##
## The contract tests execute the built executable and assert the documented
## behaviour: the exit codes, the schema version, the stability of the
## machine readable output, and the absence of any mutation command.

import std/[os, osproc, strutils, json, streams]

import ../../src/eaw/cli
import ../support/harness

proc repoRoot(): string =
  ## Resolves the repository root relative to this source file.
  currentSourcePath().parentDir().parentDir().parentDir()

proc executablePath(): string =
  ## Resolves the built executable.
  repoRoot() / "bin" / "eaw"

proc runEaw(args: seq[string]): (int, string, string) =
  ## Runs the executable and captures its exit code and streams.
  if not fileExists(executablePath()):
    return (-1, "", "the executable has not been built")
  let process = startProcess(executablePath(), args = args,
                             options = {poStdErrToStdOut})
  if process == nil:
    return (-1, "", "the executable could not be started")
  let output = process.outputStream.readAll()
  let code = process.waitForExit()
  (code, output, "")

proc runCliContracts*(): int =
  let harness = newHarness()

  if not fileExists(executablePath()):
    stderr.writeLine("the executable must be built before the contract tests run")
    return 1

  # T24 correct CLI exit codes
  let (versionCode, versionOut, _) = runEaw(@["version"])
  harness.checkEqual("T24", "version exits with 0", versionCode, 0)
  harness.check("T24", "version reports the build identity",
    versionOut.contains("0.1.0-dev"))

  let (helpCode, helpOut, _) = runEaw(@["--help"])
  harness.checkEqual("T24", "help exits with 0", helpCode, 0)
  harness.check("T24", "help documents the list command", helpOut.contains("eaw list"))
  harness.check("T24", "help documents the inspect command",
    helpOut.contains("eaw inspect"))

  let (badCode, _, _) = runEaw(@["not-a-command"])
  harness.checkEqual("T24", "an unknown command exits with 2", badCode, 2)

  let (badFlagCode, _, _) = runEaw(@["list", "--nonsense"])
  harness.checkEqual("T24", "an invalid flag exits with 2", badFlagCode, 2)

  let (missingArgCode, _, _) = runEaw(@["list", "--namespace"])
  harness.checkEqual("T24", "a missing option argument exits with 2", missingArgCode, 2)

  let (notFoundCode, _, _) = runEaw(
    @["inspect", "--fixture", repoRoot() / "tests" / "fixtures" / "healthy",
      "does-not-exist"])
  harness.checkEqual("T24", "a missing cluster exits with 3", notFoundCode, 3)

  let (badFixtureCode, _, _) = runEaw(
    @["inspect", "--fixture", repoRoot() / "tests" / "fixtures" / "nope"])
  harness.checkEqual("T24", "a missing fixture exits with 2", badFixtureCode, 2)

  # T23 stable machine-readable output
  let fixtureDir = repoRoot() / "tests" / "fixtures" / "healthy"
  let (jsonCode, jsonOut, _) = runEaw(
    @["inspect", "--fixture", fixtureDir, "--output", "json"])
  harness.check("T23", "the JSON output parses",
    parseJson(jsonOut).kind == JObject)
  let document = parseJson(jsonOut)
  harness.checkEqual("T23", "the JSON output carries a schema version",
    document["schema_version"].getStr, SchemaVersion)
  harness.check("T23", "the JSON output carries the tool version",
    document.hasKey("tool_version"))
  harness.check("T23", "the JSON output holds a clusters array",
    document["clusters"].kind == JArray)
  harness.checkEqual("T23", "the JSON output holds one cluster",
    document["clusters"].len, 1)
  let cluster = document["clusters"][0]
  harness.check("T23", "the JSON cluster carries the topology status",
    cluster.hasKey("topology_status"))
  harness.check("T23", "the JSON cluster carries the replication status",
    cluster.hasKey("replication_status"))
  harness.check("T23", "the JSON cluster carries the archive status",
    cluster.hasKey("archive_status"))
  harness.check("T23", "the JSON cluster carries the overall verdict",
    cluster.hasKey("verdict"))
  harness.check("T23", "the JSON cluster carries the evidence completeness",
    cluster.hasKey("evidence_complete"))

  # The output is byte-for-byte stable across runs.
  let (_, jsonOut2, _) = runEaw(
    @["inspect", "--fixture", fixtureDir, "--output", "json"])
  harness.check("T23", "the machine readable output is stable",
    jsonOut == jsonOut2)

  # No ANSI control sequences and no emoji in the machine readable output.
  harness.check("T30", "the JSON output carries no ANSI escape sequence",
    "\x1b" notin jsonOut)
  harness.check("T30", "the JSON output carries no emoji",
    "\u2764" notin jsonOut and "\U0001F418" notin jsonOut)

  # T30 sensitive diagnostic content is not emitted
  harness.check("T30", "the JSON output carries no bearer token",
    "Bearer " notin jsonOut)
  harness.check("T30", "the JSON output carries no password",
    "password" notin jsonOut.toLowerAscii)
  harness.check("T30", "the JSON output carries no kubeconfig reference",
    "client-certificate-data" notin jsonOut)
  harness.check("T30", "the JSON output carries no AWS access key",
    "AKIA" notin jsonOut)
  harness.check("T30", "the JSON output carries no private key block",
    "BEGIN RSA PRIVATE KEY" notin jsonOut and
      "BEGIN PRIVATE KEY" notin jsonOut)

  # T26 no mutation command is reachable
  for mutation in ["destroy", "rebuild", "delete", "wipe", "apply", "patch",
                   "annotate", "replace", "scale", "fence", "repair", "fix"]:
    let (mutationCode, _, _) = runEaw(@[mutation])
    harness.checkEqual("T26", "the '" & mutation & "' command is not reachable",
      mutationCode, 2)
  let (mutateFlagCode, _, _) = runEaw(
    @["inspect", "--fixture", fixtureDir, "--delete"])
  harness.checkEqual("T26", "a mutation flag is rejected", mutateFlagCode, 2)

  # The help text never advertises a mutation command.
  let (_, helpOut2, _) = runEaw(@["--help"])
  for mutation in ["destroy", "rebuild", "wipe", "annotate", "patch"]:
    harness.check("T26", "the help text never advertises '" & mutation & "'",
      ("eaw " & mutation) notin helpOut2)

  # The fixture path never requires Kubernetes.
  let (fixtureCode, fixtureOut, _) = runEaw(
    @["inspect", "--fixture", fixtureDir])
  harness.check("T24", "the fixture inspection produces a report",
    fixtureOut.contains("Cluster:"))
  harness.check("T24", "the fixture inspection reports the lifecycle",
    fixtureOut.contains("Lifecycle:"))
  harness.check("T24", "the fixture inspection never claims a healthy verdict",
    "Verdict:            HEALTHY" notin fixtureOut)
  harness.check("T24", "the fixture inspection exit code is 0 or 4",
    fixtureCode == 0 or fixtureCode == 4)

  let failures = harness.report()
  if failures > 0:
    return 1
  return 0
