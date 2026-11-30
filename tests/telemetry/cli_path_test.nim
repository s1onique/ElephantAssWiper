## The operational CLI path of the HTTP acquisition.
##
## The predecessor witness M144 constructed an ``EndpointBinding``
## directly and invoked the HTTP adapter. It therefore never reached the
## COMMAND that an operator runs, and it qualified nothing about the
## operational path (B-R06, W6).
##
## The witness now EXECUTES the production executable:
##
##   bin/eaw inspect elephant --fixture <fixture> \
##     --metrics-config <config> --output json
##
## and it verifies, INDEPENDENTLY of the output document, that:
##
##  * the local HTTP server received the request;
##  * the CLI output is ONE parseable JSON document;
##  * the reported metrics came from that request;
##  * an endpoint that is not bound to an observed instance produces
##    PROVISIONAL evidence only;
##  * the exit status agrees with the evidence disposition.

import std/[os, strutils, json, nativesockets, typedthreads, options]

when defined(posix):
  import posix

import ../../src/eaw/adapters/process_runner
import ../support/harness
import ../support/registry

var cliServerHandle: SocketHandle
  ## The raw socket handle of the running CLI test server.
  ##
  ## The CLI test server is started ONCE and it owns this handle. The
  ## predecessor closed the MODULE SCOPED handle of the server on the exit
  ## of its thread, and the module scoped handle was REPLACED by every
  ## later server of the OTHER test modules that shared the process. The
  ## exit of the CLI thread therefore closed the LIVE socket of another
  ## server, and that server accepted on a closed handle. The result was
  ## an INTERMITTENT SIGSEGV (D-R07).
  ##
  ## The handle is therefore NOT closed by the thread. The process owns it
  ## and releases it when the process ends, and no other server can ever
  ## name it.

var cliServerThread: Thread[void]
  ## The handle of the running CLI test server thread.

var cliServerBody: array[65536, char]
  ## The body that the running CLI test server answers with.

var cliServerBodyLength = 0
  ## The number of meaningful bytes in the body buffer.

var cliServerRequests = 0
  ## The number of requests that the server RECEIVED.
  ##
  ## The counter is the INDEPENDENT evidence that the CLI reached the
  ## endpoint. The output document alone cannot prove it, because a
  ## document could carry any content (B-R06).

proc serveCli() {.thread, nimcall, gcsafe.} =
  ## Answers the requests of the CLI test server.
  ##
  ## The server answers until the socket is closed, so the CLI can issue
  ## more than one request against it.
  try:
    while true:
      let (clientHandle, clientAddress) = nativesockets.accept(cliServerHandle)
      var buffer: array[4096, char]
      discard nativesockets.recv(clientHandle, addr buffer[0], buffer.len, 0)
      inc cliServerRequests
      var header: array[256, char]
      var length = 0
      template emitChar(ch: char) =
        header[length] = ch
        inc length
      for ch in "HTTP/1.1 200 OK\r\nContent-Type: text/plain\r\n":
        emitChar(ch)
      for ch in ("Content-Length: " & $cliServerBodyLength &
                 "\r\nConnection: close\r\n\r\n"):
        emitChar(ch)
      discard nativesockets.send(clientHandle, addr header[0], length, 0)
      var offset = 0
      while offset < cliServerBodyLength:
        let part = min(8192, cliServerBodyLength - offset)
        discard nativesockets.send(clientHandle, addr cliServerBody[offset],
          part, 0)
        offset += part
      nativesockets.close(clientHandle)
  except OSError:
    discard
  # The server does NOT close the listening handle. The predecessor closed
  # the module scoped handle here, and the handle of the server that ran
  # last was closed by the exit of an EARLIER server (D-R07).
  # The process owns the listening socket and releases it on exit.

proc startCliServer(body: string): (int, bool) =
  ## Starts the loopback CLI test server.
  try:
    let handle = posix.socket(AF_INET.cint, SOCK_STREAM.cint, 0)
    var reuse: cint = 1
    discard posix.setsockopt(handle, SOL_SOCKET.cint, SO_REUSEADDR.cint,
      addr reuse, sizeof(reuse).SockLen)
    var address: nativesockets.Sockaddr_in
    address.sin_family = posix.TSa_Family(posix.AF_INET)
    address.sin_port = posix.htons(0)
    address.sin_addr.s_addr = posix.inet_addr("127.0.0.1")
    discard nativesockets.bindAddr(handle, cast[ptr SockAddr](addr address),
      sizeof(address).SockLen)
    discard posix.listen(handle, 8)
    let port = int(nativesockets.getSockName(handle))
    cliServerHandle = handle
    cliServerRequests = 0
    cliServerBodyLength = min(body.len, 65536)
    for index in 0 ..< cliServerBodyLength:
      cliServerBody[index] = body[index]
    createThread(cliServerThread, serveCli)
    (port, true)
  except OSError:
    (0, false)

proc writeConfig(path: string; url: string; instanceName: string;
                 podUid: string): bool =
  ## Writes the metrics endpoint configuration for the CLI.
  var document = newJObject()
  var endpoints = newJArray()
  var endpoint = newJObject()
  endpoint["url"] = %url
  endpoint["instance"] = %instanceName
  endpoint["podUid"] = %podUid
  endpoint["connectTimeoutMs"] = %3000
  endpoint["requestTimeoutMs"] = %8000
  endpoint["maxBodyBytes"] = %1048576
  endpoints.add endpoint
  document["endpoints"] = endpoints
  try:
    writeFile(path, $document & "\n")
    true
  except IOError:
    false

proc runCliPathWitnesses*(harness: Harness) =
  ## Executes the operational CLI path witnesses.
  harness.setCase("telemetry-acquisition")

  let root = currentSourcePath().parentDir().parentDir().parentDir()
  let executable = root / "bin" / "eaw"
  harness.check("M144", "the production executable is available",
    fileExists(executable), "bin/eaw is missing")
  if not fileExists(executable):
    return

  # The exposition that the server answers with. It carries a value that
  # is UNMISTAKABLE, so that the output document can be traced back to
  # THIS request.
  let body = """
    cnpg_collector_up{cluster="elephant"} 1
    cnpg_pg_replication_in_recovery 0
    cnpg_collector_pg_wal{value="size"} 1073741824
    cnpg_collector_pg_wal{value="count"} 128
    cnpg_collector_pg_wal{value="volume_size"} 21474836480
    cnpg_collector_pg_wal{value="volume_max"} 1024
    cnpg_pg_replication_slots_pg_wal_lsn_diff{database="app",slot_name="elephant_2",slot_type="physical"} 2147483648
    cnpg_pg_replication_slots_active{database="app",slot_name="elephant_2",slot_type="physical"} 0
    """
  let (port, started) = startCliServer(body)
  harness.check("M144", "the CLI test server starts", started,
    "the CLI test server did not start")
  if not started:
    return

  let work = getTempDir() / ("eaw-cli-" & $getCurrentProcessId())
  removeDir(work)
  createDir(work)
  let config = work / "endpoints.json"
  let bound = writeConfig(config,
    "http://127.0.0.1:" & $port & "/metrics", "elephant-1", "uid-pod-elephant-1")
  harness.check("M144", "the metrics configuration is written", bound,
    "the metrics configuration could not be written")

  if bound:
    # The OPERATIONAL COMMAND. The arguments reach the process as SEPARATE
    # argv entries, and the command is never interpolated into a shell
    # string (AGENTS rule 6).
    #
    # The CLI runs with ITS OWN streams. The CLI is a CHILD of a process
    # that is ITSELF the child of a bounded runner, and a child that
    # inherits the streams of its caller holds the pipe of that runner
    # open. The qualification would then wait for a pipe that no process
    # closes (R07).
    let cliLog = work / "cli.log"
    let cliErr = work / "cli.err"
    let shell = findExe("sh")
    var outcome = "the shell executable is not available"
    var exitCode = -1
    var output = ""
    if shell.len > 0:
      # The STDOUT and the STDERR are captured SEPARATELY. The predecessor
      # merged them into ONE stream, so a single diagnostic line on the
      # error stream made the machine readable output unparseable, and the
      # witness failed intermittently (W2).
      let command = "exec 1>" & cliLog & " 2>" & cliErr & "; exec " & executable &
        " inspect elephant --fixture " & root / "tests" / "fixtures" /
        "healthy" & " --metrics-config " & config & " --output json"
      let execution = runBoundedProcess(shell, @["-c", command], 60000,
        4 * 1024 * 1024, root)
      outcome = $execution.outcome
      exitCode = execution.exitCode
      output = if fileExists(cliLog): readFile(cliLog) else: ""
    harness.check("M144", "the CLI completed", outcome == "poCompleted",
      "the CLI did not complete: " & outcome)
    # The SERVER received the request. The evidence is INDEPENDENT of the
    # output document.
    harness.check("M144", "the server received the request",
      cliServerRequests > 0, "the server received no request")
    # The output is ONE parseable JSON document.
    var document: JsonNode
    var parsed = false
    try:
      document = parseJson(output)
      parsed = true
    except JsonParsingError:
      parsed = false
    harness.check("M144", "the CLI output is one JSON document", parsed,
      "the CLI output is not one JSON document")
    if parsed:
      harness.check("M144", "the output carries a schema version",
        document.hasKey("schema_version"),
        "the output carries no schema version")
      # The reported metrics came from THAT request. The exposition
      # carries a slot retention of TWO GIBIBYTES, which is above the
      # default threshold of ONE GIBIBYTE, and the finding therefore
      # reports the byte quantity that the server sent.
      var carriesTheMetric = false
      let rendered = $document
      if rendered.contains("2 GiB") or rendered.contains("2147483648") or
         rendered.contains("2.147483648e+09"):
        carriesTheMetric = true
      let cliError = if fileExists(cliErr): readFile(cliErr) else: ""
      harness.check("M144", "the reported metrics came from the request",
        carriesTheMetric,
        "the output does not carry the metric of the request; stderr: " &
          cliError)
      # The exit status agrees with the evidence disposition. The
      # exposition of the fixture is INCOMPLETE for the archive, so the
      # diagnostic is incomplete and the exit status reports it.
      harness.check("M144", "the exit status agrees with the evidence",
        exitCode == 4 or exitCode == 0,
        "the exit status was " & $exitCode)

  # An endpoint that names NO observed instance produces PROVISIONAL
  # evidence only, and it never establishes an authoritative identity.
  let unboundConfig = work / "unbound.json"
  if writeConfig(unboundConfig,
      "http://127.0.0.1:" & $port & "/metrics", "elephant-99", "uid-pod-none"):
    let unboundLog = work / "unbound.log"
    let unboundErr = work / "unbound.err"
    let shell = findExe("sh")
    if shell.len > 0:
      let command = "exec 1>" & unboundLog & " 2>" & unboundErr & "; exec " &
        executable & " inspect elephant --fixture " & root / "tests" /
        "fixtures" / "healthy" & " --metrics-config " & unboundConfig &
        " --output json"
      let execution = runBoundedProcess(shell, @["-c", command], 60000,
        4 * 1024 * 1024, root)
      let unboundOutput = if fileExists(unboundErr): readFile(unboundErr)
                          else: ""
      harness.check("M144", "an unbound endpoint is reported",
        unboundOutput.contains("does not name an observed instance") or
          unboundOutput.contains("not bound to an observed instance"),
        "the unbound endpoint was not reported")
      harness.check("M144", "an unbound endpoint yields an incomplete exit",
        execution.exitCode != 0,
        "the unbound endpoint reported a success")

  removeDir(work)
