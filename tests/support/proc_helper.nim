## Deterministic process helper for the Elephant Ass Wiper qualification.
##
## The helper exists so that the bounded process runner can be qualified
## against reproducible child behaviour. It never depends on a shell command
## and never touches Kubernetes, PostgreSQL or the network.
##
## The supported modes are exactly the ones named in the correction ACT:
##
##   normal-output          bounded stdout and a clean exit
##   output-overflow        more stdout than the configured bound
##   stderr-overflow        more stderr than the configured bound
##   continuous-output      unbounded stdout until the deadline
##   silent-timeout         no output at all until the deadline
##   ignore-sigterm         ignores SIGTERM, forcing SIGKILL
##   descendant-holds-pipe  forks a descendant that keeps stdout open
##   parent-exits-first     exits immediately, leaving a descendant behind
##   nonzero-exit           bounded diagnostics and a nonzero exit
##
## The helper writes a machine readable summary of what it actually did to
## the file named by ``EAW_HELPER_REPORT``, so that the witness can assert
## on the observed child behaviour rather than on an assumption.

import std/[os, strutils]

when defined(posix):
  import posix

const
  ReportEnv* = "EAW_HELPER_REPORT"

proc writeReport(name: string, detail: string) =
  ## Records what the helper actually did.
  let path = getEnv(ReportEnv)
  if path.len == 0:
    return
  try:
    writeFile(path, name & "\n" & detail & "\n")
  except IOError:
    discard

proc emitBytes(count: int, toStderr: bool) =
  ## Writes a deterministic number of bytes to one stream.
  let chunk = "eaw-output-boundary-0123456789"
  var written = 0
  while written < count:
    var remaining = count - written
    if remaining > chunk.len:
      remaining = chunk.len
    let piece = chunk[0 ..< remaining]
    if toStderr:
      stderr.write(piece)
      stderr.flushFile()
    else:
      stdout.write(piece)
      stdout.flushFile()
    written += remaining

proc emitBothStreams(count: int) =
  ## Writes to BOTH streams, interleaved, so that both streams carry data at
  ## the same time.
  ##
  ## The interleaving matters: a helper that writes one stream completely
  ## first would let the runner observe the first overflow before the
  ## second stream carries anything (R07).
  let chunk = "eaw-dual-stream-boundary-0123456789"
  var written = 0
  while written < count:
    var remaining = count - written
    if remaining > chunk.len:
      remaining = chunk.len
    let piece = chunk[0 ..< remaining]
    stdout.write(piece)
    stdout.flushFile()
    stderr.write(piece)
    stderr.flushFile()
    written += remaining

proc sleepMillis(millis: int) =
  ## Sleeps for a bounded period.
  when defined(posix):
    discard posix.sleep(millis.cint)
  else:
    os.sleep(millis)

proc main(): int =
  let args = commandLineParams()
  let mode = if args.len > 0: args[0] else: "normal-output"
  # The byte count is only parsed for the modes that write a fixed number of
  # bytes. The echo mode accepts an arbitrary payload.
  var count = 16
  if args.len > 1 and mode != "echo":
    try:
      count = parseInt(args[1])
    except ValueError:
      count = 16
  case mode
  of "normal-output":
    emitBytes(count, false)
    writeReport(mode, "wrote " & $count & " bytes to stdout")
    0
  of "echo":
    # Writes the argument verbatim, so that a shell metacharacter can be
    # observed to arrive literally.
    let payload = if args.len > 1: args[1] else: ""
    stdout.write(payload)
    stdout.write("\n")
    stdout.flushFile()
    writeReport(mode, "echoed " & $payload.len & " bytes")
    0
  of "output-overflow":
    emitBytes(count, false)
    writeReport(mode, "wrote " & $count & " bytes to stdout")
    0
  of "dual-output":
    # Writes to BOTH streams at the same time, so that the simultaneous
    # stdout and stderr bound is exercised (R07).
    emitBothStreams(count)
    writeReport(mode, "wrote " & $count & " bytes to each stream")
    0
  of "stderr-overflow":
    emitBytes(count, true)
    writeReport(mode, "wrote " & $count & " bytes to stderr")
    0
  of "continuous-output":
    # Unbounded output until the parent stops the helper.
    var written = 0
    while true:
      emitBytes(1024, false)
      written += 1024
    0
  of "silent-timeout":
    sleepMillis(60000)
    writeReport(mode, "slept")
    0
  of "ignore-sigterm":
    when defined(posix):
      # SIG_IGN is the portable way to ignore a termination signal.
      var mask: posix.Sigset
      discard posix.sigemptyset(mask)
      var action = posix.Sigaction(sa_handler: posix.SIG_IGN, sa_flags: 0,
        sa_mask: mask)
      discard posix.sigaction(posix.SIGTERM, action, nil)
      discard posix.sigaction(posix.SIGINT, action, nil)
    sleepMillis(60000)
    writeReport(mode, "slept")
    0
  of "descendant-holds-pipe":
    when defined(posix):
      let pid = posix.fork()
      if pid == 0:
        # The descendant keeps stdout open and sleeps.
        sleepMillis(60000)
        quit(0)
    sleepMillis(60000)
    writeReport(mode, "forked a descendant")
    0
  of "parent-exits-first":
    when defined(posix):
      let pid = posix.fork()
      if pid == 0:
        # The descendant outlives the parent and keeps stdout open.
        sleepMillis(60000)
        quit(0)
    writeReport(mode, "exited with a live descendant")
    0
  of "nonzero-exit":
    stderr.write("eaw-helper-diagnostic: the requested operation failed\n")
    stderr.flushFile()
    writeReport(mode, "exited with 3")
    3
  of "exit-127":
    # A VALID executable that deliberately exits with 127.
    #
    # 127 is the conventional "command not found" status, so a runner that
    # infers a launch failure from the exit status alone would misreport
    # this ordinary completion (B01).
    writeReport(mode, "exited with 127")
    127
  else:
    stderr.write("eaw-helper: unknown mode '" & mode & "'\n")
    stderr.flushFile()
    writeReport(mode, "unknown mode")
    2

when isMainModule:
  quit(main())
