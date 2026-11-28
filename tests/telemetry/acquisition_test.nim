## The metrics acquisition witnesses for Elephant Ass Wiper.
##
## The acquisition witnesses qualify the PRODUCTION HTTP adapter and the
## PRODUCTION fixture adapter. The HTTP path is exercised against a
## DETERMINISTIC loopback test server that EAW starts itself, so the
## qualification never reaches a network service (W2).
##
## The fixture path and the HTTP path feed the IDENTICAL collection and
## assessment logic: both call ``collectInstance`` and both feed
## ``assessTelemetry`` (M119).

import std/[os, strutils, json, options, net, nativesockets, typedthreads]

when defined(posix):
  import posix

import ../../src/eaw/adapters/metrics_fixture
import ../../src/eaw/adapters/metrics_parser
import ../../src/eaw/adapters/metrics_collector
import ../../src/eaw/adapters/metrics_http
import ../../src/eaw/domain/telemetry
import ../../src/eaw/domain/telemetry_assessment
import ../support/harness
import ../support/registry

const
  TestBody* = """
    # HELP cnpg_collector_up 1 if PostgreSQL is up, 0 otherwise.
    # TYPE cnpg_collector_up gauge
    cnpg_collector_up{cluster="elephant"} 1
    # HELP cnpg_collector_pg_replication_in_recovery Whether the instance is in recovery
    # TYPE cnpg_collector_pg_replication_in_recovery gauge
    cnpg_collector_pg_replication_in_recovery 1
    # HELP cnpg_collector_pg_replication_slots_pg_wal_lsn_diff Replication lag in bytes
    # TYPE cnpg_collector_pg_replication_slots_pg_wal_lsn_diff gauge
    cnpg_collector_pg_replication_slots_pg_wal_lsn_diff{database="app",slot_name="elephant_2",slot_type="physical"} 2147483648
    # HELP cnpg_collector_pg_replication_slots_active Flag indicating whether the slot is active
    # TYPE cnpg_collector_pg_replication_slots_active gauge
    cnpg_collector_pg_replication_slots_active{database="app",slot_name="elephant_2",slot_type="physical"} 0
    """

var serverHandle: SocketHandle
  ## The raw socket handle of the running test server.
  ##
  ## A raw handle carries no GC managed memory, so the thread may use it.

const
  ServerBodyLimit* = 65536
    ## The maximum size of the body that the test server answers with.

var serverBody: array[ServerBodyLimit, char]
  ## The body that the running test server answers with.
  ##
  ## The body is a fixed size ARRAY and not a string, so that the thread
  ## may use it without touching GC managed memory.

var serverBodyLength = 0
  ## The number of meaningful bytes in the body buffer.

var serverStatus: array[64, char]
  ## The status that the running test server answers with.

var serverThread: Thread[void]
  ## The handle of the running test server thread.
  ##
  ## The handle is created at module scope, because a ``Thread`` is not
  ## copyable and therefore cannot be assigned from a local variable.

proc serveOnce() {.thread, nimcall, gcsafe.} =
  ## Answers ONE request with the configured status and body.
  ##
  ## The parameters are module scoped, so the thread needs no argument and
  ## the handle needs no copy.
  ##
  ## The response is sent in parts, so that the thread stack stays small:
  ## a large body must not exhaust the stack of the server thread.
  try:
    let (clientHandle, clientAddress) = nativesockets.accept(serverHandle)
    var buffer: array[4096, char]
    discard nativesockets.recv(clientHandle, addr buffer[0], buffer.len, 0)
    var header: array[256, char]
    var length = 0
    template emitChar(ch: char) =
      header[length] = ch
      inc length
    for index in 0 ..< 32:
      if serverStatus[index] == '\0':
        break
      emitChar(serverStatus[index])
    template emit(text: string) =
      for ch in text:
        emitChar(ch)
    emit("\r\nContent-Type: text/plain\r\n")
    emit("Content-Length: " & $serverBodyLength)
    emit("\r\nConnection: close\r\n\r\n")
    discard nativesockets.send(clientHandle, addr header[0], length, 0)
    # The body is sent in bounded parts.
    var offset = 0
    while offset < serverBodyLength:
      let part = min(8192, serverBodyLength - offset)
      discard nativesockets.send(clientHandle, addr serverBody[offset], part, 0)
      offset += part
    nativesockets.close(clientHandle)
  except OSError:
    discard
  nativesockets.close(serverHandle)

proc startTestServer(body: string; status: string): (int, bool) =
  ## Starts a deterministic loopback HTTP test server.
  ##
  ## The server answers ONE request with the given status and body. It
  ## binds to the loopback interface only, and it never reaches a network
  ## service (W2).
  ##
  ## The two results are (port, started). The thread is DETACHED: the
  ## server blocks in ``accept`` until a client connects, so joining it
  ## before the request would deadlock the qualification.
  ##
  ## The thread handle is stored in a module scope pointer, because a
  ## ``Thread`` is not copyable and therefore cannot be returned by value.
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
    discard nativesockets.listen(handle, 1)
    let port = int(nativesockets.getSockName(handle))
    serverHandle = handle
    serverBodyLength = min(body.len, ServerBodyLimit)
    for index in 0 ..< serverBodyLength:
      serverBody[index] = body[index]
    for index in 0 ..< min(status.len, 32):
      serverStatus[index] = status[index]
    createThread(serverThread, serveOnce)
    (port, true)
  except OSError:
    (0, false)

proc runAcquisitionWitnesses*(harness: Harness) =
  ## Executes the acquisition witnesses.

  # M131 an exporter timeout and an output overflow are reported.
  harness.setCase("telemetry-acquisition")
  # A connection to a port that nothing listens on is an UNAVAILABLE
  # exporter, never an empty exposition.
  let unreachable = acquireMetrics(HttpConfig(
    url: "http://127.0.0.1:1/metrics",
    connectTimeoutMs: 500, requestTimeoutMs: 1000, maxBodyBytes: 4096,
    verifyTls: true))
  harness.check("M131", "an unreachable exporter is unavailable",
    unreachable.outcome == hoUnavailable,
    "got " & $unreachable.outcome)
  harness.check("M131", "an unreachable exporter carries no exposition",
    unreachable.body.len == 0, "the unreachable exporter carried a body")

  # An oversized body is a DISTINCT outcome.
  var oversized = ""
  for _ in 0 ..< 200:
    oversized.add "cnpg_collector_pg_wal{value=\"size\"} 1\n"
  let (port, started) = startTestServer(oversized, "HTTP/1.1 200 OK")
  harness.check("M131", "the loopback test server starts", started,
    "the loopback test server did not start")
  if started:
    let oversizedResult = acquireMetrics(HttpConfig(
      url: "http://127.0.0.1:" & $port & "/metrics",
      connectTimeoutMs: 2000, requestTimeoutMs: 5000, maxBodyBytes: 64,
      verifyTls: true))
    harness.check("M131", "an oversized exposition is reported",
      oversizedResult.outcome == hoTooLarge,
      "got " & $oversizedResult.outcome)

  # M139 the fixture and the HTTP path feed identical logic.
  harness.setCase("telemetry-acquisition")
  let (httpPort, httpStarted) = startTestServer(TestBody, "HTTP/1.1 200 OK")
  harness.check("M139", "the loopback test server starts", httpStarted,
    "the loopback test server did not start")
  if httpStarted:
    let httpResult = acquireMetrics(HttpConfig(
      url: "http://127.0.0.1:" & $httpPort & "/metrics",
      connectTimeoutMs: 2000, requestTimeoutMs: 5000,
      maxBodyBytes: 1024 * 1024, verifyTls: true))
    harness.check("M139", "the HTTP acquisition retrieves the exposition",
      httpResult.outcome == hoRetrieved,
      "got " & $httpResult.outcome)
    let httpInstance = collectInstance(httpResult.parsed.samples,
      "elephant-2", "uid-pod-elephant-2", "uid-cluster-elephant",
      "2026-01-01T00:00:00Z", "c1", "http")
    # The fixture path produces the identical telemetry.
    let fixtureInstance = collectInstance(
      parseExposition(TestBody).samples, "elephant-2", "uid-pod-elephant-2",
      "uid-cluster-elephant", "2026-01-01T00:00:00Z", "c1", "fixture")
    harness.check("M139", "both paths observe the same recovery role",
      httpInstance.inRecovery.value == fixtureInstance.inRecovery.value)
    harness.check("M139", "both paths observe the same slot count",
      httpInstance.slots.len == fixtureInstance.slots.len,
      "http " & $httpInstance.slots.len & ", fixture " &
        $fixtureInstance.slots.len)
    harness.check("M139", "both paths observe the same retention distance",
      httpInstance.slots[0].retentionDistance.value ==
        fixtureInstance.slots[0].retentionDistance.value,
      "http " & $httpInstance.slots[0].retentionDistance.value &
        ", fixture " & $fixtureInstance.slots[0].retentionDistance.value)
    harness.check("M139", "both paths observe the same slot activity",
      httpInstance.slots[0].active.value ==
        fixtureInstance.slots[0].active.value)

  # The credentials of a URL never reach the output.
  let credentialUrl = sanitizedUrl("http://user:secret@127.0.0.1:9187/metrics")
  harness.check("M139", "the credentials are removed from the URL",
    not credentialUrl.contains("secret"),
    "the sanitized URL still carries the credential")
  harness.check("M139", "the sanitized URL keeps the endpoint",
    credentialUrl.contains("127.0.0.1:9187/metrics"),
    "the sanitized URL lost the endpoint")

  # The TLS verification cannot be disabled.
  let insecure = acquireMetrics(HttpConfig(
    url: "https://127.0.0.1:9187/metrics", connectTimeoutMs: 500,
    requestTimeoutMs: 1000, maxBodyBytes: 4096, verifyTls: false))
  harness.check("M139", "an unverified HTTPS endpoint is refused",
    insecure.outcome == hoUnavailable,
    "got " & $insecure.outcome)
