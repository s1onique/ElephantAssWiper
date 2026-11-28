## An independent supervisor for the Elephant Ass Wiper process qualification.
##
## The predecessor watchdog was ``/bin/sleep 30``: it signalled nothing, so a
## hung runner simply kept hanging (R06). A supervisor that does not
## intervene is not a supervisor.
##
## This supervisor is a separate process. It:
##
##  1. starts the command under test in its OWN process group;
##  2. waits for the command with a bounded deadline;
##  3. terminates the whole group when the deadline expires;
##  4. reports the outcome through its exit status and a report file.
##
## The supervisor shares no code with the runner under test, so a defect in
## the runner cannot disable the supervision (R06).

import std/[os, strutils]

when defined(posix):
  import posix

const
  ReportEnv* = "EAW_WATCHDOG_REPORT"
    ## The environment variable that names the supervisor report file. It is
    ## used when the report path is not given as an argument.
  ReportArg* = "--report"
    ## The argument that names the supervisor report file.

proc reportPath(args: seq[string]): string =
  ## The report path of the supervisor.
  for index in 0 ..< args.len:
    if args[index] == ReportArg and index + 1 < args.len:
      return args[index + 1]
  getEnv(ReportEnv)

proc writeReport(args: seq[string], name: string, detail: string) =
  ## Records what the supervisor actually did.
  let path = reportPath(args)
  if path.len == 0:
    return
  try:
    writeFile(path, name & "\n" & detail & "\n")
  except IOError:
    discard

proc sleepMillis(millis: int) =
  ## Sleeps for a bounded period, in MILLISECONDS.
  ##
  ## ``posix.sleep`` takes SECONDS. Using it for a millisecond delay turned
  ## every bounded pause into a multi-second pause (R06).
  os.sleep(millis)

proc main(): int =
  ## Supervises one command with a bounded deadline.
  ##
  ## The arguments are ``<deadline-ms> <command> [args...]``.
  let args = commandLineParams()
  if args.len < 2:
    stderr.writeLine("the watchdog needs a deadline and a command")
    writeReport(args, "usage-error", "the watchdog needs a deadline and a command")
    return 2
  var deadlineMs = 2000
  try:
    deadlineMs = parseInt(args[0])
  except ValueError:
    deadlineMs = 2000
  # The command is always the first argument after the deadline. The
  # report flag and its value are removed from the command arguments.
  let command = args[1]
  var commandArgs: seq[string] = @[]
  var index = 2
  while index < args.len:
    let arg = args[index]
    if arg == ReportArg and index + 1 < args.len:
      inc index, 2
      continue
    commandArgs.add arg
    inc index

  when defined(posix):
    let pid = posix.fork()
    if pid < 0:
      stderr.writeLine("the watchdog could not fork")
      writeReport(args, "fork-failed", "the supervisor could not fork")
      return 3
    if pid == 0:
      # The supervised command runs in its own group, so the supervisor can
      # terminate it and its descendants together.
      discard posix.setpgid(0, 0)
      # The supervised command must NOT inherit the supervisor's output
      # descriptors. A descendant of the supervised command would
      # otherwise hold those descriptors open and the supervisor could
      # never observe the end of its own output (R06).
      let devNull = posix.open("/dev/null", O_RDWR, 0)
      if devNull >= 0:
        discard posix.dup2(devNull, 0)
        discard posix.dup2(devNull, 1)
        discard posix.dup2(devNull, 2)
        if devNull > 2:
          discard posix.close(devNull)
      # The argument vector is built in C-allocated memory.
      #
      # A ``cstring`` is a raw pointer: it does not keep the Nim string
      # alive. If the garbage collector runs between the construction and
      # the ``exec``, the argument data is freed and the child receives
      # garbage. The C-allocated array cannot be collected (R06).
      var cargs = newSeq[string](commandArgs.len + 1)
      cargs[0] = command
      for index, arg in commandArgs:
        cargs[index + 1] = arg
      let argv = allocCStringArray(cargs)
      discard execv(command.cstring, argv)
      quit(127)
    # The supervisor owns the group of the supervised command.
    discard posix.setpgid(pid, pid)

    var waited = 0
    var status: cint = 0
    var finished = false
    while waited < deadlineMs:
      let result = posix.waitpid(pid, status, WNOHANG.cint)
      if result == pid:
        finished = true
        break
      sleepMillis(10)
      inc waited, 10

    if not finished:
      # The deadline expired: the supervisor terminates the whole group.
      # This is the intervention the predecessor never performed (R06).
      discard posix.kill(-pid, SIGTERM.cint)
      sleepMillis(120)
      discard posix.kill(-pid, SIGKILL.cint)
      var grace = 0
      while grace < 2000:
        if posix.waitpid(pid, status, WNOHANG.cint) == pid:
          finished = true
          break
        sleepMillis(10)
        inc grace, 10
      writeReport(args, "deadline-exceeded",
        "the supervisor terminated the group after " & $deadlineMs & "ms")
      if not finished:
        return 4
      return 3

    if posix.WIFEXITED(status):
      let code = posix.WEXITSTATUS(status)
      writeReport(args, "completed", "the supervised command exited with " & $code)
      return code
    if posix.WIFSIGNALED(status):
      writeReport(args, "signalled", "the supervised command was terminated by a signal")
      return 128 + posix.WTERMSIG(status)
    writeReport(args, "unknown", "the supervised command ended in an unknown way")
    return 5
  else:
    stderr.writeLine("the watchdog requires a POSIX platform")
    writeReport(args, "unsupported", "the watchdog requires a POSIX platform")
    return 6

when isMainModule:
  quit(main())
