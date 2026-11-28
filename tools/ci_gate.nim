## The CI gate entry point for Elephant Ass Wiper.
##
## The tool reads the qualification receipt that the authoritative
## qualification produced and applies the PRODUCTION gate rules to it. The
## workflow therefore never interprets the qualification itself: it calls
## the same module that the negative controls qualify (R04, R05).
##
## The tool never modifies the receipt, and it never modifies the committed
## historical evidence. It only reads and reports.

import std/[os, strutils, json]

import ../src/eaw/qualification/ci_gate
import ../tests/support/registry

proc repoRoot(): string =
  currentSourcePath().parentDir().parentDir()

proc actualArchitecture(): string =
  ## The architecture of the running system.
  ##
  ## The reported name is normalised, so that the comparison with the
  ## expected architecture does not depend on the spelling of the platform.
  let machine = when defined(arm64): "arm64" else: "x86_64"
  machine

proc actualOperatingSystem(): string =
  ## The operating system of the running system.
  when defined(macosx):
    "Darwin"
  elif defined(linux):
    "Linux"
  else:
    ""

proc main(): int =
  let root = repoRoot()
  let args = commandLineParams()
  var receiptPath = root / "build" / "evidence" / "receipt.json"
  var expectedSubject = ""
  var expectedOs = ""
  var expectedArch = ""
  var index = 0
  while index < args.len:
    case args[index]
    of "--receipt":
      index += 1
      if index < args.len:
        receiptPath = args[index]
    of "--subject":
      index += 1
      if index < args.len:
        expectedSubject = args[index]
    of "--os":
      index += 1
      if index < args.len:
        expectedOs = args[index]
    of "--arch":
      index += 1
      if index < args.len:
        expectedArch = args[index]
    else:
      discard
    index += 1

  if not fileExists(receiptPath):
    echo "CI GATE: FAIL"
    echo "  the qualification receipt " & receiptPath & " is missing"
    return 1
  var receipt: JsonNode
  try:
    receipt = parseJson(readFile(receiptPath))
  except JsonParsingError as e:
    echo "CI GATE: FAIL"
    echo "  the qualification receipt is not valid JSON: " & e.msg
    return 1
  if receipt.kind != JObject:
    echo "CI GATE: FAIL"
    echo "  the qualification receipt is not an object"
    return 1

  var input: CiGateInput
  # The ACTUAL platform is the one of the running system. The EXPECTED
  # platform is the one that the caller declares. The gate compares them,
  # so a run on the wrong platform can never pass (CI01).
  let actualOs = actualOperatingSystem()
  let actualArch = actualArchitecture()
  input.platform = CiPlatform(expectedOs: expectedOs, expectedArch: expectedArch,
    actualOs: actualOs, actualArch: actualArch)
  input.receiptStatus = if receipt.hasKey("status"):
    receipt["status"].getStr else: ""
  input.mandatoryRequired = if receipt.hasKey("mandatory_witnesses_required"):
    receipt["mandatory_witnesses_required"].getInt else: 0
  input.mandatoryExecuted = if receipt.hasKey("mandatory_witnesses_executed"):
    receipt["mandatory_witnesses_executed"].getInt else: 0
  if receipt.hasKey("mandatory_witnesses_missing"):
    let missing = receipt["mandatory_witnesses_missing"]
    if missing.kind == JArray:
      for item in missing.items:
        input.mandatoryMissing.add(item.getStr)
    elif missing.kind == JInt and missing.getInt > 0:
      # The receipt reports the COUNT of the missing obligations. A count
      # above zero is a missing obligation, and the gate rejects it.
      input.mandatoryMissing.add("the receipt reports " & $missing.getInt &
        " missing mandatory obligations")
  input.assertionCount = if receipt.hasKey("assertions_executed"):
    receipt["assertions_executed"].getInt else: 0
  input.receiptSubject = if receipt.hasKey("subject_sha256"):
    receipt["subject_sha256"].getStr else: ""
  input.expectedSubject = expectedSubject
  if receipt.hasKey("suites"):
    for suite in receipt["suites"].items:
      let code = if suite.hasKey("exit_code"): suite["exit_code"].getInt else: 0
      if code != 0:
        input.suiteFailures.add(if suite.hasKey("suite"): suite["suite"].getStr
          else: "unknown")

  let result = evaluateCiGate(input)
  if result.ok:
    echo "CI GATE: PASS"
    echo "  mandatory obligations: " & $input.mandatoryExecuted
    echo "  assertions: " & $input.assertionCount
    return 0
  echo "CI GATE: FAIL"
  for problem in result.problems:
    echo "  - " & problem
  return 1

when isMainModule:
  quit(main())
