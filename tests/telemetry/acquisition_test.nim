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
import ../../src/eaw/adapters/metrics_contract
import ../../src/eaw/adapters/metrics_http
import ../../src/eaw/adapters/metrics_endpoint_config
import ../../src/eaw/adapters/telemetry_finalize
import ../../src/eaw/domain/observation
import ../../src/eaw/domain/telemetry
import ../../src/eaw/domain/archive_backend
import ../../src/eaw/domain/observation
import ../../src/eaw/domain/telemetry_assessment
import ../../src/eaw/domain/endpoint_authority
import ../support/harness
import ../support/registry

const
  TestBody* = """
    # HELP cnpg_collector_up 1 if PostgreSQL is up, 0 otherwise.
    # TYPE cnpg_collector_up gauge
    cnpg_collector_up{cluster="elephant"} 1
    # HELP cnpg_pg_replication_in_recovery Whether the instance is in recovery
    # TYPE cnpg_pg_replication_in_recovery gauge
    cnpg_pg_replication_in_recovery 1
    # HELP cnpg_pg_replication_slots_pg_wal_lsn_diff Replication lag in bytes
    # TYPE cnpg_pg_replication_slots_pg_wal_lsn_diff gauge
    cnpg_pg_replication_slots_pg_wal_lsn_diff{database="app",slot_name="elephant_2",slot_type="physical"} 2147483648
    # HELP cnpg_pg_replication_slots_active Flag indicating whether the slot is active
    # TYPE cnpg_pg_replication_slots_active gauge
    cnpg_pg_replication_slots_active{database="app",slot_name="elephant_2",slot_type="physical"} 0
    """

const
  ServerBodyLimit* = 65536
    ## The maximum size of the body that the test server answers with.

  ServerSlotCount = 8
    ## The number of test servers that may run at the same time.
    ##
    ## Each server OWNS its own slot. The predecessor kept ONE global
    ## socket handle and ONE global body buffer, and every detached server
    ## thread closed the global handle when it exited. A later server
    ## OVERWROTE the global handle, so the exit of an earlier thread closed
    ## the LIVE socket of a later server, and the later server then accepted
    ## on a closed handle. The result was an INTERMITTENT SIGSEGV that no
    ## amount of repetition could pin down (D-R07).

type
  ServerSlot = object
    ## The complete state of ONE test server.
    ##
    ## The slot owns its socket handle, its body and its status. Nothing is
    ## SHARED between two servers, so a thread can never act on the state of
    ## a different server.
    handle: SocketHandle
      ## The raw socket handle of THIS server.
      ##
      ## A raw handle carries no GC managed memory, so the thread may use
      ## it.
    body: array[ServerBodyLimit, char]
      ## The body that THIS server answers with.
      ##
      ## The body is a fixed size ARRAY and not a string, so that the
      ## thread may use it without touching GC managed memory.
    bodyLength: int
      ## The number of meaningful bytes in the body buffer.
    status: array[64, char]
      ## The status that THIS server answers with.
    inUse: bool
      ## Whether the slot is occupied by a running server.

var serverSlots: array[ServerSlotCount, ServerSlot]
  ## The registry of the test servers.
  ##
  ## A slot is NEVER reused while its server may still be running, so a
  ## running server always owns the state it reads.

var serverThreads: array[ServerSlotCount, Thread[int]]
  ## The handles of the running test server threads.
  ##
  ## The handles are created at module scope, because a ``Thread`` is not
  ## copyable and therefore cannot be assigned from a local variable. The
  ## thread carries the index of its OWN slot, so it never reads a global
  ## that a later server overwrites.

proc fixturesRoot(): string =
  ## The root of the test fixtures.
  currentSourcePath().parentDir().parentDir().parentDir() / "tests" / "fixtures"

proc serveOnce(slotIndex: int) {.thread, nimcall, gcsafe.} =
  ## Answers ONE request with the configured status and body.
  ##
  ## The server reads and writes ONLY the state of its OWN slot. The
  ## predecessor read the module scoped globals, so a server that started
  ## later could replace the handle that this server was using, and the exit
  ## of this server could close the handle of that later server (D-R07).
  ##
  ## The slot index is the argument of the thread, so the slot is resolved
  ## ONCE and never re-resolved from shared state.
  ##
  ## The response is sent in parts, so that the thread stack stays small:
  ## a large body must not exhaust the stack of the server thread.
  var slot = addr serverSlots[slotIndex]
  try:
    let (clientHandle, clientAddress) = nativesockets.accept(slot[].handle)
    var buffer: array[4096, char]
    discard nativesockets.recv(clientHandle, addr buffer[0], buffer.len, 0)
    var header: array[256, char]
    var length = 0
    template emitChar(ch: char) =
      header[length] = ch
      inc length
    for index in 0 ..< 32:
      if slot[].status[index] == '\0':
        break
      emitChar(slot[].status[index])
    template emit(text: string) =
      for ch in text:
        emitChar(ch)
    emit("\r\nContent-Type: text/plain\r\n")
    emit("Content-Length: " & $slot[].bodyLength)
    emit("\r\nConnection: close\r\n\r\n")
    discard nativesockets.send(clientHandle, addr header[0], length, 0)
    # The body is sent in bounded parts.
    var offset = 0
    while offset < slot[].bodyLength:
      let part = min(8192, slot[].bodyLength - offset)
      discard nativesockets.send(clientHandle, addr slot[].body[offset], part, 0)
      offset += part
    nativesockets.close(clientHandle)
  except OSError:
    discard
  # The server closes ONLY its own handle. The predecessor closed the
  # GLOBAL handle, which belonged to whichever server had been started last
  # (D-R07).
  nativesockets.close(slot[].handle)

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
  ## The server takes a slot of its OWN, so that two servers never share a
  ## handle, a body or a status (D-R07).
  var slotIndex = -1
  for index in 0 ..< ServerSlotCount:
    if not serverSlots[index].inUse:
      slotIndex = index
      break
  if slotIndex < 0:
    return (0, false)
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
    serverSlots[slotIndex].handle = handle
    serverSlots[slotIndex].bodyLength = min(body.len, ServerBodyLimit)
    for index in 0 ..< serverSlots[slotIndex].bodyLength:
      serverSlots[slotIndex].body[index] = body[index]
    for index in 0 ..< min(status.len, 32):
      serverSlots[slotIndex].status[index] = status[index]
    serverSlots[slotIndex].inUse = true
    createThread(serverThreads[slotIndex], serveOnce, slotIndex)
    (port, true)
  except OSError:
    serverSlots[slotIndex].inUse = false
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

  # The ACQUISITION CONFIGURATION. The explicit configuration of the
  # endpoints is read, and a malformed configuration is a PROBLEM, never
  # an empty list of endpoints (W2, M1-F03).
  harness.setCase("telemetry-acquisition")
  let (config, configProblems) = metricsEndpointConfig(
    fixturesRoot() / "http-endpoints.json")
  harness.check("M131", "the endpoint configuration loads",
    configProblems.len == 0, "the configuration reported a problem")
  harness.check("M131", "the endpoint configuration names an endpoint",
    config.len == 1, "the configuration held " & $config.len & " endpoints")
  if config.len > 0:
    harness.check("M131", "the endpoint configuration keeps the TLS verification",
      config[0].verifyTls, "the TLS verification was disabled")
  let (missingConfig, missingProblems) = metricsEndpointConfig(
    fixturesRoot() / "no-such-endpoints.json")
  harness.check("M131", "a missing endpoint configuration is a problem",
    missingProblems.len > 0, "the missing configuration was accepted")
  harness.check("M131", "a missing endpoint configuration yields no endpoint",
    missingConfig.len == 0, "the missing configuration yielded endpoints")

  # M131 a MALFORMED configuration entry cannot shift the identity of
  # another endpoint.
  #
  # The predecessor parsed the file into a compacted collection of valid
  # configurations, read the SAME file AGAIN, and associated the entries of
  # the original array with the compacted collection by NUMERIC INDEX. A
  # malformed first entry therefore shifted the identity of every following
  # endpoint (D-R06).
  harness.setCase("telemetry-acquisition")
  let shiftedConfig = getTempDir() / ("eaw-shifted-config-" &
    $getCurrentProcessId() & ".json")
  writeFile(shiftedConfig, """
    {"endpoints": [
      {"url": "http://elephant-1:9187/metrics"},
      {"url": "http://elephant-2:9187/metrics", "instance": "elephant-2",
       "podUid": "uid-pod-elephant-2"}]}
    """)
  let (shiftedDeclarations, shiftedProblems) =
    metricsEndpointDeclarations(shiftedConfig)
  harness.check("M131", "a malformed configuration entry is reported",
    shiftedProblems.len > 0, "the malformed entry was not reported")
  harness.check("M131", "a malformed entry does not shift the identity of " &
    "the following endpoint",
    shiftedDeclarations.len == 1 and
      shiftedDeclarations[0].instanceName == "elephant-2",
    "the declarations held " & $shiftedDeclarations.len & " entries")
  if shiftedDeclarations.len > 0:
    harness.check("M131", "the shifted endpoint keeps its own pod identity",
      shiftedDeclarations[0].podUid == "uid-pod-elephant-2",
      "got " & shiftedDeclarations[0].podUid)
  removeFile(shiftedConfig)

  # M144 a PROVISIONAL exporter cannot contaminate the authoritative sender
  # measurements of a standby.
  #
  # The predecessor selected the primary side samples from the exposition
  # ALONE, so a provisional exporter could contribute the sender dimensions
  # to an otherwise authoritative standby (D-R03).
  harness.setCase("telemetry-acquisition")
  let (provisionalPort, provisionalStarted) = startTestServer(TestBody,
    "HTTP/1.1 200 OK")
  harness.check("M144", "the provisional test server starts", provisionalStarted,
    "the provisional test server did not start")
  var provisionalBinding: EndpointBinding
  provisionalBinding.config = HttpConfig(
    url: "http://127.0.0.1:" & $provisionalPort & "/metrics",
    connectTimeoutMs: 2000, requestTimeoutMs: 5000,
    maxBodyBytes: 1024 * 1024, maxDecompressedBytes: 1024 * 1024,
    verifyTls: true)
  provisionalBinding.instanceName = "elephant-2"
  provisionalBinding.podUid = "uid-pod-elephant-2"
  # The BINDING did not establish the association with the observed
  # topology, so the declared authority is PROVISIONAL.
  provisionalBinding.authority = eaProvisional
  var provisionalConfiguration: ClusterConfiguration
  provisionalConfiguration.observed = true
  provisionalConfiguration.archiveBackendName = "NATIVE_BARMAN"
  provisionalConfiguration.managedSlotPrefix = ManagedSlotPrefix
  provisionalConfiguration.detail = "the archive backend was observed"
  let (provisionalCollection, provisionalProblems) = acquireTelemetryOverHttp(
    @[provisionalBinding], "uid-cluster-elephant", "2026-01-01T00:00:00Z",
    "c-provisional", provisionalConfiguration,
    @[("elephant-2", "127.0.0.1")])
  harness.check("M144", "a provisional exporter is reported",
    provisionalProblems.len > 0, "the provisional exporter was not reported")
  harness.check("M144", "a provisional exporter does not establish the peer",
    provisionalCollection.instances.len > 0 and
      not establishesAuthoritativeInstance(
        provisionalCollection.instances[0].endpointAuthority),
    "the provisional exporter established the peer")
  # The PROVENANCE of the sender dimensions names the reporter. A
  # provisional reporter never becomes the authoritative source of the
  # primary side measurements.
  var provisionalSenderFound = false
  for inst in provisionalCollection.instances:
    for slot in inst.slots:
      if slot.consumerPodUid.state == esObserved:
        provisionalSenderFound = true
  harness.check("M144", "a provisional exporter contributes no authoritative " &
    "sender measurement",
    not provisionalSenderFound,
    "the provisional exporter contributed a sender measurement")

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
    # The EVIDENCE STATE is compared as well: two paths that agree on a
    # value but disagree on its authority did NOT feed identical logic.
    harness.check("M139", "both paths observe the same recovery role state",
      httpInstance.inRecovery.state == fixtureInstance.inRecovery.state,
      "http " & $httpInstance.inRecovery.state & ", fixture " &
        $fixtureInstance.inRecovery.state)
    harness.check("M139", "both paths observe the same slot count",
      httpInstance.slots.len == fixtureInstance.slots.len,
      "http " & $httpInstance.slots.len & ", fixture " &
        $fixtureInstance.slots.len)
    if httpInstance.slots.len > 0 and fixtureInstance.slots.len > 0:
      harness.check("M139", "both paths observe the same retention distance",
        httpInstance.slots[0].retentionDistance.value ==
          fixtureInstance.slots[0].retentionDistance.value,
        "http " & $httpInstance.slots[0].retentionDistance.value &
          ", fixture " & $fixtureInstance.slots[0].retentionDistance.value)
      harness.check("M139", "both paths observe the same retention state",
        httpInstance.slots[0].retentionDistance.state ==
          fixtureInstance.slots[0].retentionDistance.state,
        "http " & $httpInstance.slots[0].retentionDistance.state &
          ", fixture " & $fixtureInstance.slots[0].retentionDistance.state)
      harness.check("M139", "both paths observe the same slot activity",
        httpInstance.slots[0].active.value ==
          fixtureInstance.slots[0].active.value)
      harness.check("M139", "both paths observe the same slot activity state",
        httpInstance.slots[0].active.state ==
          fixtureInstance.slots[0].active.state,
        "http " & $httpInstance.slots[0].active.state & ", fixture " &
          $fixtureInstance.slots[0].active.state)

  # M144 the HTTP acquisition path reaches the PRODUCTION collector.
  #
  # The predecessor implementation had an HTTP adapter that NO command
  # ever reached: the only operational option was the offline fixture
  # (M1-F03).
  harness.setCase("telemetry-acquisition")
  let (httpPort2, httpStarted2) = startTestServer(TestBody, "HTTP/1.1 200 OK")
  harness.check("M144", "the loopback test server starts", httpStarted2,
    "the loopback test server did not start")
  if httpStarted2:
    var binding: EndpointBinding
    binding.config = HttpConfig(
      url: "http://127.0.0.1:" & $httpPort2 & "/metrics",
      connectTimeoutMs: 2000, requestTimeoutMs: 5000,
      maxBodyBytes: 1024 * 1024, maxDecompressedBytes: 1024 * 1024,
      verifyTls: true)
    binding.instanceName = "elephant-2"
    binding.podUid = "uid-pod-elephant-2"
    # The BINDING authority. The binding established the declared
    # association with the OBSERVED topology, so the declared authority is
    # TOPOLOGY VERIFIED, and the HTTP PEER completes it (B-R04, D-R04).
    binding.authority = eaTopologyVerified
    # The observed cluster configuration. The HTTP path consumes the SAME
    # configuration as the fixture path, so the archive backend and the
    # managed slot prefix are derived from the OBSERVED specification
    # (B-R08, B-R11).
    var configuration: ClusterConfiguration
    configuration.observed = true
    configuration.archiveBackendName = "NATIVE_BARMAN"
    configuration.managedSlotPrefix = ManagedSlotPrefix
    configuration.detail = "the archive backend was observed"
    let (collection, problems) = acquireTelemetryOverHttp(@[binding],
      "uid-cluster-elephant", "2026-01-01T00:00:00Z", "c-http", configuration,
      # The OBSERVED Pod address of the declared instance. The peer that
      # answered on the loopback interface is therefore established to be
      # the Pod, and the endpoint reaches the peer verified authority
      # (B-R04).
      @[("elephant-2", "127.0.0.1")])
    harness.check("M144", "the HTTP acquisition reports no problem",
      problems.len == 0, "the acquisition reported a problem")
    harness.check("M144", "the HTTP acquisition produces an instance",
      collection.instances.len == 1,
      "the acquisition produced " & $collection.instances.len & " instances")
    if collection.instances.len > 0:
      let acquired = collection.instances[0]
      harness.check("M144", "the acquired instance is bound to its endpoint",
        acquired.instanceName == "elephant-2" and
          acquired.podUid == "uid-pod-elephant-2",
        "the acquired instance carries another identity")
      harness.check("M144", "the endpoint association is verified",
        acquired.endpointAuthority == eaEndpointVerified,
        "got " & $acquired.endpointAuthority)
      harness.check("M144", "the acquired instance is available",
        acquired.available.state == esObserved and acquired.available.value,
        "the acquired instance was not available")
      # The HTTP path feeds the SAME production collector: the recovery
      # role of the exposition is recognised.
      harness.check("M144", "the acquired instance carries the recovery role",
        acquired.inRecovery.state == esObserved,
        "got " & $acquired.inRecovery.state)
      harness.check("M144", "the acquired instance carries the slot",
        acquired.slots.len == 1, "the acquired instance carried " &
          $acquired.slots.len & " slots")
    # The acquisition of an UNREACHABLE endpoint is a distinct failure,
    # and it never becomes an empty exposition.
    var deadBinding: EndpointBinding
    deadBinding.config = HttpConfig(
      url: "http://127.0.0.1:1/metrics", connectTimeoutMs: 500,
      requestTimeoutMs: 1000, maxBodyBytes: 4096, verifyTls: true)
    deadBinding.instanceName = "elephant-1"
    deadBinding.podUid = "uid-pod-elephant-1"
    let (deadCollection, deadProblems) = acquireTelemetryOverHttp(
      @[deadBinding], "uid-cluster-elephant", "2026-01-01T00:00:00Z", "c-dead",
      configuration)
    harness.check("M144", "an unreachable endpoint is reported",
      deadProblems.len > 0, "the unreachable endpoint was not reported")
    harness.check("M144", "an unreachable endpoint is not an empty exposition",
      deadCollection.instances.len == 1 and
        deadCollection.instances[0].available.state != esObserved,
      "the unreachable endpoint produced an empty instance")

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
  # The TLS refusal is a DISTINCT outcome: an unverified HTTPS endpoint
  # is not merely unavailable, it is REJECTED by the verification (B-R05).
  harness.check("M139", "an unverified HTTPS endpoint is refused",
    insecure.outcome == hoTlsRejected,
    "got " & $insecure.outcome)
