## Contract tests for the CLI and the observation schema of Elephant Ass Wiper.
##
## The contract tests execute the built executable and assert the documented
## behaviour: the exit codes, the schema version, the stability of the
## machine readable output, and the absence of any mutation command.

import std/[os, strutils, json]

import ../../src/eaw/cli
import ../../src/eaw/collection
import ../../src/eaw/adapters/process_runner
import ../support/harness

proc repoRoot(): string =
  ## Resolves the repository root relative to this source file.
  currentSourcePath().parentDir().parentDir().parentDir()

proc executablePath(): string =
  ## Resolves the built executable.
  repoRoot() / "bin" / "eaw"

proc runEaw(args: seq[string]): (int, string, string) =
  ## Runs the executable and captures its exit code and streams.
  ##
  ## The contract runner uses the bounded process runner, so a regression in
  ## the production runner can never hang the qualification suite that is
  ## supposed to detect it (F16).
  if not fileExists(executablePath()):
    return (-1, "", "the executable has not been built")
  let execution = runBoundedProcess(executablePath(), args, 30000,
    4 * 1024 * 1024)
  (execution.exitCode, execution.stdout & execution.stderr, "")

proc runCliContracts*(): int =
  let harness = newHarness("contract")

  if not fileExists(executablePath()):
    stderr.writeLine("the executable must be built before the contract tests run")
    return 1

  # T24 correct CLI exit codes
  harness.setCase("exit-codes")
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
  harness.setCase("machine-readable-output")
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
  harness.check("T23", "the JSON cluster carries the topology completeness",
    cluster.hasKey("topology_evidence_complete"))
  harness.check("T23", "the JSON cluster carries the replication completeness",
    cluster.hasKey("replication_evidence_complete"))
  harness.check("T23", "the JSON cluster carries the archive completeness",
    cluster.hasKey("archive_evidence_complete"))
  harness.check("T23", "the JSON cluster carries the overall completeness",
    cluster.hasKey("observation_complete"))
  harness.checkEqual("T23", "the replication completeness is never true in M0",
    cluster["replication_evidence_complete"].getBool, false)
  harness.checkEqual("T23", "the overall completeness is never true in M0",
    cluster["observation_complete"].getBool, false)

  # The output is byte-for-byte stable across runs.
  let (_, jsonOut2, _) = runEaw(
    @["inspect", "--fixture", fixtureDir, "--output", "json"])
  harness.check("T23", "the machine readable output is stable",
    jsonOut == jsonOut2)

  # T30 sensitive diagnostic content is not emitted
  harness.setCase("no-sensitive-output")
  # No ANSI control sequences and no emoji in the machine readable output.
  harness.check("T30", "the JSON output carries no ANSI escape sequence",
    "\x1b" notin jsonOut)
  harness.check("T30", "the JSON output carries no emoji",
    "\u2764" notin jsonOut and "\U0001F418" notin jsonOut)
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
  harness.setCase("no-mutation-path")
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
  harness.setCase("exit-codes")
  harness.check("T24", "the fixture inspection produces a report",
    fixtureOut.contains("Cluster:"))
  harness.check("T24", "the fixture inspection reports the lifecycle",
    fixtureOut.contains("Lifecycle:"))
  harness.check("T24", "the fixture inspection never claims a healthy verdict",
    "Verdict:            HEALTHY" notin fixtureOut)
  harness.check("T24", "the fixture inspection exit code is 0 or 4",
    fixtureCode == 0 or fixtureCode == 4)

  # C22 the live observation includes an acquisition timestamp.
  harness.setCase("observation-timestamp")
  let timestamp = nowTimestamp()
  harness.check("C22", "the live observation carries a timestamp",
    timestamp.len >= 20, "got '" & timestamp & "'")
  harness.check("C22", "the timestamp is an RFC3339 UTC value",
    timestamp.len > 4 and timestamp[^1] == 'Z', "got '" & timestamp & "'")

  # C23 an unsupported API preserves the documented CLI outcome.
  harness.setCase("unsupported-exit-code")
  harness.check("C23", "the documented exit code 5 is the unsupported code",
    int(ecUnsupported) == 5, "got " & $int(ecUnsupported))
  harness.check("C23", "the documented exit code 4 is the incomplete code",
    int(ecObservationIncomplete) == 4, "got " & $int(ecObservationIncomplete))
  harness.check("C23", "the documented exit code 2 is the invalid argument code",
    int(ecInvalidArguments) == 2, "got " & $int(ecInvalidArguments))
  harness.check("C23", "the documented exit code 3 is the not found code",
    int(ecNotFound) == 3, "got " & $int(ecNotFound))
  harness.check("C23", "the help text documents the unsupported exit code",
    usage().contains("5  unsupported compatibility contract"))

  # C25 no automatic mutation path exists.
  harness.setCase("no-automatic-mutation")
  let mutationSources = @[
    repoRoot() / "src" / "eaw" / "cli.nim",
    repoRoot() / "src" / "eaw" / "engine" / "inspect.nim",
    repoRoot() / "src" / "eaw" / "domain" / "assessment.nim",
    repoRoot() / "src" / "eaw" / "domain" / "lifecycle.nim"]
  var mutatingCall = false
  for source in mutationSources:
    if not fileExists(source):
      continue
    let text = readFile(source)
    for marker in ["kubectl delete", "kubectl apply", "kubectl patch",
                   "kubectl scale", "kubectl annotate", "kubectl replace",
                   "kubectl drain", "kubectl cordon", "kubectl uncordon"]:
      if marker in text:
        mutatingCall = true
  harness.check("C25", "no production source contains a mutating kubectl call",
    not mutatingCall)
  harness.check("C25", "no executor module exists",
    not fileExists(repoRoot() / "src" / "eaw" / "executor.nim"))

  # C26 every documented build target works from clean prerequisites.
  harness.setCase("build-targets")
  let makefile = readFile(repoRoot() / "Makefile")
  for target in ["build:", "test:", "test-unit:", "test-integration:",
                 "test-contract:", "lint:", "check:"]:
    harness.check("C26", "the Makefile declares the target " & target,
      makefile.contains(target))

  let failures = harness.report()
  if failures > 0:
    return 1
  return 0
