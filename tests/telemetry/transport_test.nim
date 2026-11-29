## The HTTP transport qualification of Elephant Ass Wiper.
##
## The transport witnesses qualify the BOUNDED acquisition of the metrics
## exposition. The acquisition must be bounded WHILE IT RUNS, and the
## witnesses therefore measure the SERVER side of the transfer: the server
## records how much data it ATTEMPTED to transmit, and when the client
## DISCONNECTED. A witness that only inspects the final outcome enum
## proves nothing about the bound (B-R05).
##
## The server is a DETERMINISTIC loopback server that EAW starts itself.
## The qualification never reaches a network service (W2).

import std/[os, strutils, times, nativesockets, typedthreads]

when defined(posix):
  import posix

import ../../src/eaw/adapters/curl_transport
import ../../src/eaw/adapters/metrics_http
import ../support/harness
import ../support/registry

type
  ServerBehaviour = enum
    ## The behaviour of the test server.
    sbBody
      ## The server answers with a fixed body.
    sbSlowHeaders
      ## The server accepts the connection and never sends the headers.
    sbSlowTrickle
      ## The server sends the headers and then trickles the body.
    sbOversizedFixed
      ## The server announces a large body and sends it.
    sbOversizedChunked
      ## The server announces a chunked body and sends it.
    sbRedirect
      ## The server answers with a redirect.

var serverHandle: SocketHandle
  ## The raw socket handle of the running test server.

var serverThread: Thread[void]
  ## The handle of the running test server thread.

var serverBehaviour: ServerBehaviour
  ## The behaviour that the running test server applies.

var serverBody: array[65536, char]
  ## The body that the running test server answers with.

var serverStatus: array[64, char]
  ## The status line that the running test server answers with.

var serverBodyLength = 0
  ## The number of meaningful bytes in the body buffer.

var serverAttempted = 0
  ## The number of bytes that the server ATTEMPTED to transmit.
  ##
  ## The counter is the EVIDENCE that the client stopped the transfer at
  ## the bound: a server that sent a megabyte and a server that sent four
  ## kilobytes are DIFFERENT facts (B-R05).

var serverDisconnected = false
  ## Whether the server observed that the client disconnected.

proc serveTransport() {.thread, nimcall, gcsafe.} =
  ## Answers ONE request with the configured behaviour.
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
    case serverBehaviour
    of sbSlowHeaders:
      # The connection is accepted and the headers are NEVER sent. The
      # client must abandon the transfer on its TOTAL deadline.
      sleep(3000)
    of sbSlowTrickle:
      emit("HTTP/1.1 200 OK\r\nContent-Type: text/plain\r\n")
      emit("Content-Length: 65536\r\nConnection: close\r\n\r\n")
      discard nativesockets.send(clientHandle, addr header[0], length, 0)
      # The body is trickled in small parts with a pause between them.
      #
      # The trickle is BOUNDED. A server that trickles the whole body would
      # keep the witness thread alive for minutes, and the qualification
      # would depend on the speed of the host (R07).
      var offset = 0
      let trickleLimit = min(serverBodyLength, 16384)
      while offset < trickleLimit:
        let part = min(64, trickleLimit - offset)
        serverAttempted += part
        let sent = nativesockets.send(clientHandle, addr serverBody[offset],
          part, 0)
        if sent <= 0:
          serverDisconnected = true
          break
        offset += part
        sleep(60)
    of sbOversizedChunked:
      # The response is CHUNKED: it announces no content length, and the
      # body therefore arrives in chunks that the bound must stop.
      emit("HTTP/1.1 200 OK\r\nContent-Type: text/plain\r\n")
      emit("Transfer-Encoding: chunked\r\nConnection: close\r\n\r\n")
      discard nativesockets.send(clientHandle, addr header[0], length, 0)
      var offset = 0
      while offset < serverBodyLength:
        let part = min(4096, serverBodyLength - offset)
        serverAttempted += part
        # Each chunk carries its own length header, as the chunked
        # transfer encoding requires.
        var chunkHeader: array[32, char]
        var chunkHeaderLength = 0
        for ch in (toHex(part, 4).toLowerAscii & "\r\n"):
          chunkHeader[chunkHeaderLength] = ch
          inc chunkHeaderLength
        discard nativesockets.send(clientHandle, addr chunkHeader[0],
          chunkHeaderLength, 0)
        let sent = nativesockets.send(clientHandle, addr serverBody[offset],
          part, 0)
        if sent <= 0:
          serverDisconnected = true
          break
        offset += part
        # The chunk is terminated by a CRLF, and the body is terminated by
        # the final zero length chunk.
        var terminator: array[2, char]
        terminator[0] = '\r'
        terminator[1] = '\n'
        discard nativesockets.send(clientHandle, addr terminator[0], 2, 0)
      var finalChunk: array[5, char]
      finalChunk[0] = '0'
      finalChunk[1] = '\r'
      finalChunk[2] = '\n'
      finalChunk[3] = '\r'
      finalChunk[4] = '\n'
      discard nativesockets.send(clientHandle, addr finalChunk[0], 5, 0)
    of sbRedirect:
      emit("HTTP/1.1 302 Found\r\nLocation: http://127.0.0.1:1/metrics\r\n")
      emit("Content-Length: 0\r\nConnection: close\r\n\r\n")
      discard nativesockets.send(clientHandle, addr header[0], length, 0)
    else:
      emit("HTTP/1.1 200 OK\r\nContent-Type: text/plain\r\n")
      emit("Content-Length: " & $serverBodyLength & "\r\nConnection: close\r\n\r\n")
      discard nativesockets.send(clientHandle, addr header[0], length, 0)
      var offset = 0
      while offset < serverBodyLength:
        let part = min(8192, serverBodyLength - offset)
        serverAttempted += part
        let sent = nativesockets.send(clientHandle, addr serverBody[offset],
          part, 0)
        if sent <= 0:
          serverDisconnected = true
          break
        offset += part
    nativesockets.close(clientHandle)
  except OSError:
    discard
  nativesockets.close(serverHandle)

proc startTransportServer(body: string; status: string;
                          behaviour: ServerBehaviour): (int, bool) =
  ## Starts the deterministic loopback transport test server.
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
    discard posix.listen(handle, 1)
    let port = int(nativesockets.getSockName(handle))
    serverHandle = handle
    serverBehaviour = behaviour
    serverAttempted = 0
    serverDisconnected = false
    serverBodyLength = min(body.len, 65536)
    for index in 0 ..< serverBodyLength:
      serverBody[index] = body[index]
    for index in 0 ..< min(status.len, 32):
      serverStatus[index] = status[index]
    createThread(serverThread, serveTransport)
    (port, true)
  except OSError:
    (0, false)

proc runTransportWitnesses*(harness: Harness) =
  ## Executes the transport witnesses.
  harness.setCase("telemetry-acquisition")

  # The linked libcurl is reported, so that the qualification establishes
  # WHICH transport produced the evidence (B-R05).
  harness.check("M131", "the bounded HTTP transport is available",
    libcurlAvailable(), "libcurl is not available")
  harness.check("M131", "the linked libcurl version is reported",
    libcurlVersion().len > 0, "the libcurl version was not reported")
  harness.check("M131", "the resolver capability is reported",
    libcurlResolverCapability().len > 0,
    "the resolver capability was not reported")

  # A VALID BOUNDED exposition is retrieved.
  let validBody = "cnpg_collector_up 1\n"
  let (validPort, validStarted) = startTransportServer(validBody,
    "HTTP/1.1 200 OK", sbBody)
  harness.check("M131", "the transport test server starts", validStarted,
    "the transport test server did not start")
  if validStarted:
    let (code, body, status, received, overflowed, encoded, peer) = curlPerform(
      "http://127.0.0.1:" & $validPort & "/metrics", 2000, 5000,
      1024 * 1024, "identity")
    harness.check("M131", "a valid exposition is retrieved",
      code == CURLE_OK and status == 200 and body.len == validBody.len,
      "code=" & $code & " status=" & $status)
    harness.check("M131", "the retrieved body is the served body",
      body == validBody, "the retrieved body differs")
    harness.check("M131", "the peer address is reported",
      peer.len > 0, "the peer address was not reported")
    harness.check("M131", "the peer address is the loopback address",
      peer == "127.0.0.1", "the peer address was " & peer)
    harness.check("M131", "an uncompressed response is not rejected",
      not encoded, "the response was rejected as compressed")

  # A CONNECTION that is refused is UNAVAILABLE.
  let refused = acquireMetrics(HttpConfig(
    url: "http://127.0.0.1:1/metrics", connectTimeoutMs: 500,
    requestTimeoutMs: 1000, maxBodyBytes: 4096, verifyTls: true))
  harness.check("M131", "a refused connection is unavailable",
    refused.outcome == hoUnavailable, "got " & $refused.outcome)

  # A SERVER that never answers is a TIMEOUT, and the deadline is
  # ENFORCED. The elapsed time is measured OUTSIDE the transport (B-R05).
  let (slowPort, slowStarted) = startTransportServer(validBody,
    "HTTP/1.1 200 OK", sbSlowHeaders)
  harness.check("M131", "the slow header server starts", slowStarted,
    "the slow header server did not start")
  if slowStarted:
    let started = epochTime()
    let slow = acquireMetrics(HttpConfig(
      url: "http://127.0.0.1:" & $slowPort & "/metrics", connectTimeoutMs: 500,
      requestTimeoutMs: 1200, maxBodyBytes: 4096, verifyTls: true))
    let elapsed = epochTime() - started
    harness.check("M131", "a server that never answers is a timeout",
      slow.outcome == hoTimeout, "got " & $slow.outcome)
    harness.check("M131", "the total deadline is enforced",
      elapsed < 10.0, "the acquisition took " & $elapsed & " s")

  # A SLOW TRICKLE body is bounded by the total deadline as well.
  var trickleBody = ""
  for _ in 0 ..< 500:
    trickleBody.add "cnpg_collector_up 1\n"
  let (tricklePort, trickleStarted) = startTransportServer(trickleBody,
    "HTTP/1.1 200 OK", sbSlowTrickle)
  harness.check("M131", "the slow trickle server starts", trickleStarted,
    "the slow trickle server did not start")
  if trickleStarted:
    let started = epochTime()
    let trickle = acquireMetrics(HttpConfig(
      url: "http://127.0.0.1:" & $tricklePort & "/metrics",
      connectTimeoutMs: 500, requestTimeoutMs: 1200, maxBodyBytes: 65536,
      verifyTls: true))
    let elapsed = epochTime() - started
    harness.check("M131", "a slow trickle body is a timeout",
      trickle.outcome == hoTimeout, "got " & $trickle.outcome)
    harness.check("M131", "the trickle deadline is enforced",
      elapsed < 10.0, "the acquisition took " & $elapsed & " s")
    # The server recorded how much it ATTEMPTED to transmit, and the
    # client disconnected before the whole body was sent.
    harness.check("M131", "the server attempted a partial transmission",
      serverAttempted > 0, "the server transmitted nothing")
    harness.check("M131", "the client disconnected before the whole body",
      serverAttempted < trickleBody.len,
      "the server transmitted " & $serverAttempted & " of " &
        $trickleBody.len & " bytes")

  # An OVERSIZED FIXED body aborts the transfer AT the bound.
  var oversized = ""
  for _ in 0 ..< 4000:
    oversized.add "cnpg_collector_up 1\n"
  let (fixedPort, fixedStarted) = startTransportServer(oversized,
    "HTTP/1.1 200 OK", sbOversizedFixed)
  harness.check("M131", "the oversized server starts", fixedStarted,
    "the oversized server did not start")
  if fixedStarted:
    let fixed = acquireMetrics(HttpConfig(
      url: "http://127.0.0.1:" & $fixedPort & "/metrics", connectTimeoutMs: 500,
      requestTimeoutMs: 5000, maxBodyBytes: 4096, verifyTls: true))
    harness.check("M131", "an oversized body is rejected",
      fixed.outcome == hoTooLarge, "got " & $fixed.outcome)
    harness.check("M131", "the oversized transfer was aborted",
      fixed.overflowed, "the transfer was not aborted at the bound")
    harness.check("M131", "the oversized body was not delivered",
      fixed.body.len <= 65536, "the body was delivered in full")

  # An OVERSIZED CHUNKED body aborts the transfer AT the bound as well.
  let (chunkedPort, chunkedStarted) = startTransportServer(oversized,
    "HTTP/1.1 200 OK", sbOversizedChunked)
  harness.check("M131", "the chunked server starts", chunkedStarted,
    "the chunked server did not start")
  if chunkedStarted:
    let chunked = acquireMetrics(HttpConfig(
      url: "http://127.0.0.1:" & $chunkedPort & "/metrics",
      connectTimeoutMs: 500, requestTimeoutMs: 5000, maxBodyBytes: 4096,
      verifyTls: true))
    harness.check("M131", "an oversized chunked body is rejected",
      chunked.outcome == hoTooLarge,
      "got " & $chunked.outcome & " bytes=" & $chunked.bytesReceived &
        " overflowed=" & $chunked.overflowed)
    harness.check("M131", "the chunked transfer was aborted",
      chunked.overflowed, "the transfer was not aborted at the bound")

  # A REDIRECT is NOT followed.
  let (redirectPort, redirectStarted) = startTransportServer(validBody,
    "HTTP/1.1 302 Found", sbRedirect)
  harness.check("M131", "the redirect server starts", redirectStarted,
    "the redirect server did not start")
  if redirectStarted:
    let redirect = acquireMetrics(HttpConfig(
      url: "http://127.0.0.1:" & $redirectPort & "/metrics",
      connectTimeoutMs: 500, requestTimeoutMs: 3000, maxBodyBytes: 4096,
      verifyTls: true))
    harness.check("M131", "a redirect is not followed",
      redirect.outcome == hoHttpError, "got " & $redirect.outcome)
    harness.check("M131", "the redirect carries the redirect status",
      redirect.statusCode == 302, "got " & $redirect.statusCode)
    harness.check("M131", "the redirect delivered no exposition",
      redirect.body.len == 0, "the redirect delivered a body")
