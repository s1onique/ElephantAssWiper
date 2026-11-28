## A dedicated scenario process for the Elephant Ass Wiper process
## qualification.
##
## The predecessor process suite ran the helper DIRECTLY and then ran it a
## second time under the independent supervisor. The measurement therefore
## observed an execution that no supervisor owned, and a supervisor timeout
## was turned into a synthetic, successful ``ProcessResult`` (B02).
##
## This program closes that gap. It:
##
##  1. invokes the PRODUCTION bounded process runner on the given command;
##  2. serialises the REAL result of that invocation as JSON;
##  3. writes it to the report file named by ``--report``.
##
## The independent supervisor launches THIS program. The supervisor therefore
## owns the lifetime of the process that invokes the runner, and the result
## that the witness inspects is the result the production runner actually
## produced, never a fabricated one.

import std/[json, os, strutils]

import ../../src/eaw/adapters/process_runner

const
  ReportArg* = "--result"
    ## The argument that names the report file of the SCENARIO PROCESS.
    ##
    ## It is deliberately NOT ``--report``: the independent supervisor uses
    ## ``--report`` for its own outcome file and strips that flag from the
    ## command it launches. A shared flag would therefore never reach this
    ## process (B02).

proc reportPath(args: seq[string]): string =
  ## The report path of the scenario process.
  for index in 0 ..< args.len:
    if args[index] == ReportArg and index + 1 < args.len:
      return args[index + 1]
  ""

proc resultNode(outcome: ProcessResult): JsonNode =
  ## Serialises the real outcome of one runner invocation.
  var node = newJObject()
  node["outcome"] = %($outcome.outcome)
  node["exit_code"] = %outcome.exitCode
  node["signalled"] = %outcome.signalled
  node["duration_ms"] = %outcome.durationMs
  node["child_exited"] = %outcome.childExited
  node["stdout_closed"] = %outcome.stdoutClosed
  node["stderr_closed"] = %outcome.stderrClosed
  node["deadline_expired"] = %outcome.deadlineExpired
  node["output_limit_exceeded"] = %outcome.outputLimitExceeded
  node["cleanup_completed"] = %outcome.cleanupCompleted
  node["descendants_survived"] = %outcome.descendantsSurvived
  node["stdout_len"] = %outcome.stdout.len
  node["stderr_len"] = %outcome.stderr.len
  node["stdout_prefix"] = %outcome.stdout[0 ..< min(outcome.stdout.len, 64)]
  node["stderr_prefix"] = %outcome.stderr[0 ..< min(outcome.stderr.len, 64)]
  node

proc main(): int =
  ## Invokes the production runner and records its real result.
  let args = commandLineParams()
  var index = 0
  var deadline = 2000
  var limit = 1024
  var command = ""
  var commandArgs: seq[string] = @[]
  var report = ""
  var workingDir = ""
  while index < args.len:
    let arg = args[index]
    case arg
    of "--deadline":
      index += 1
      if index < args.len:
        try:
          deadline = parseInt(args[index])
        except ValueError:
          deadline = 2000
    of "--limit":
      index += 1
      if index < args.len:
        try:
          limit = parseInt(args[index])
        except ValueError:
          limit = 1024
    of "--working-dir":
      index += 1
      if index < args.len:
        workingDir = args[index]
    of ReportArg:
      index += 1
      if index < args.len:
        report = args[index]
    else:
      if command.len == 0:
        command = arg
      else:
        commandArgs.add(arg)
    index += 1

  if command.len == 0:
    stderr.writeLine("the runner probe needs a command")
    return 2

  # The PRODUCTION runner performs the invocation. The result below is the
  # result that the runner really produced.
  let outcome = runBoundedProcess(command, commandArgs, deadline, limit,
    workingDir)
  let node = resultNode(outcome)
  if report.len > 0:
    try:
      writeFile(report, $node & "\n")
    except IOError:
      stderr.writeLine("the runner probe could not write its report")
      return 3
  # The serialised result is also written to stdout, so that a supervisor
  # that captured the output still carries the evidence.
  stdout.writeLine($node)
  stdout.flushFile()
  0

when isMainModule:
  quit(main())
