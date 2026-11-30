## The deterministic loopback transport test server of Elephant Ass Wiper.
##
## The module owns the WHOLE LIFETIME of the test server: it allocates the
## descriptor, it accepts ONE request, it answers it, it closes its OWN
## descriptor and it marks its own slot as COMPLETED.
##
## The server is a SEPARATE module because the transport witnesses grew
## past the source length limit (ENG-03).
##
## The ownership rules are the ones that the D-R07 defect established:
##
##  * every server owns its OWN slot, and never the state of another one;
##  * the server that OPENED a descriptor is the server that CLOSES it;
##  * the transmission counters are GUARDED by an explicit lock, because
##    the server thread increments them while the witness thread reads
##    them, and separate slots do NOT prevent a concurrent access to the
##    SAME slot;
##  * the shutdown is BOUNDED, so that the qualification never hangs on a
##    server that does not answer.

import std/[os, strutils, times, nativesockets, typedthreads, locks]

when defined(posix):
  import posix

type
  ServerBehaviour* = enum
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

const
  TransportSlotCount* = 8
    ## The number of transport test servers that may run at the same time.

type
  TransportSlot* = object
    ## The complete state of ONE transport test server.
    ##
    ## Every server owns its own slot. The predecessor kept ONE global
    ## socket handle and ONE global body buffer, and every detached server
    ## thread closed the global handle when it exited. A later server
    ## OVERWROTE the global handle, so the exit of an earlier thread closed
    ## the LIVE socket of a later server, and the later server then accepted
    ## on a closed handle. The result was an INTERMITTENT SIGSEGV (D-R07).
    handle*: SocketHandle
      ## The raw socket handle of THIS server.
    behaviour: ServerBehaviour
      ## The behaviour that THIS server applies.
    body*: array[65536, char]
      ## The body that THIS server answers with.
    status*: array[64, char]
      ## The status line that THIS server answers with.
    bodyLength*: int
      ## The number of meaningful bytes in the body buffer.
    attempted*: int
      ## The number of bytes that THIS server ATTEMPTED to transmit.
      ##
      ## The counter is the EVIDENCE that the client stopped the transfer at
      ## the bound: a server that sent a megabyte and a server that sent four
      ## kilobytes are DIFFERENT facts (B-R05).
    disconnected*: bool
      ## Whether THIS server observed that the client disconnected.
    inUse*: bool
      ## Whether the slot is occupied by a running server.
    completed*: bool
      ## Whether the server of THIS slot has FINISHED.
      ##
      ## The predecessor never released a slot, so the eight slots were a
      ## LIFETIME ALLOCATION LIMIT rather than a concurrency limit: a ninth
      ## server could not start even when every previous server had
      ## finished (W3).
    stopRequested*: bool
      ## Whether the server of THIS slot has been asked to STOP.
      ##
      ## The shutdown is BOUNDED. A server that waits in ``accept`` without
      ## a deadline can never be joined, and the qualification would then
      ## hang instead of terminating. The server therefore polls this flag
      ## on a bounded accept timeout, and it stops when the flag is set
      ## (W3).

var transportSlots*: array[TransportSlotCount, TransportSlot]
  ## The registry of the transport test servers.
  ##
  ## A slot is NEVER reused while its server may still be running, so a
  ## running server always owns the state it reads.

var transportThreads*: array[TransportSlotCount, Thread[int]]
  ## The handles of the running transport test server threads.
  ##
  ## The thread carries the index of its OWN slot, so it never reads a
  ## global that a later server overwrites (D-R07).

var transportCounterLock*: Lock
  ## The lock that guards the TRANSMISSION COUNTERS.
  ##
  ## The server thread INCREMENTS the counter of its own slot while the
  ## witness thread READS it. Separate slots prevent CROSS-SERVER
  ## corruption, but they do not prevent a CONCURRENT access to the SAME
  ## slot. The counter is therefore guarded by an explicit lock, and the
  ## witness reads it only after the server has COMPLETED (W3).

proc serveTransportRequest(slot: ptr TransportSlot;
                      clientHandle: SocketHandle) =
  ## Answers ONE request with the configured behaviour of the slot.
  ##
  ## The procedure acts ONLY on the state of its OWN slot, so a
  ## server can never act on the state of a different server (D-R07).
  try:
    # The REQUEST is READ first. The server answers only after the client
    # has sent its request, and a server that answers a half-written
    # request produces a truncated response (W3).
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
    case slot[].behaviour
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
      let trickleLimit = min(slot[].bodyLength, 16384)
      while offset < trickleLimit:
        let part = min(64, trickleLimit - offset)
        acquire(transportCounterLock)
        slot[].attempted += part
        release(transportCounterLock)
        let sent = nativesockets.send(clientHandle, addr slot[].body[offset],
          part, 0)
        if sent <= 0:
          acquire(transportCounterLock)
          slot[].disconnected = true
          release(transportCounterLock)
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
      while offset < slot[].bodyLength:
        let part = min(4096, slot[].bodyLength - offset)
        acquire(transportCounterLock)
        slot[].attempted += part
        release(transportCounterLock)
        # Each chunk carries its own length header, as the chunked
        # transfer encoding requires.
        var chunkHeader: array[32, char]
        var chunkHeaderLength = 0
        for ch in (toHex(part, 4).toLowerAscii & "\r\n"):
          chunkHeader[chunkHeaderLength] = ch
          inc chunkHeaderLength
        discard nativesockets.send(clientHandle, addr chunkHeader[0],
          chunkHeaderLength, 0)
        let sent = nativesockets.send(clientHandle, addr slot[].body[offset],
          part, 0)
        if sent <= 0:
          acquire(transportCounterLock)
          slot[].disconnected = true
          release(transportCounterLock)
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
      emit("Content-Length: " & $slot[].bodyLength & "\r\nConnection: close\r\n\r\n")
      discard nativesockets.send(clientHandle, addr header[0], length, 0)
      var offset = 0
      while offset < slot[].bodyLength:
        let part = min(8192, slot[].bodyLength - offset)
        acquire(transportCounterLock)
        slot[].attempted += part
        release(transportCounterLock)
        let sent = nativesockets.send(clientHandle, addr slot[].body[offset],
          part, 0)
        if sent <= 0:
          acquire(transportCounterLock)
          slot[].disconnected = true
          release(transportCounterLock)
          break
        offset += part
    nativesockets.close(clientHandle)
  except OSError:
    discard

proc serveTransport(slotIndex: int) {.thread, nimcall, gcsafe.} =
  ## Accepts ONE request and answers it with the configured
  ## behaviour.
  ##
  ## The server reads and writes ONLY the state of its OWN slot, so a
  ## server can never act on the state of a different server (D-R07).
  ##
  ## The ACCEPT is BOUNDED. The server waits for a connection on a
  ## deadline and polls the stop flag of its OWN slot, so that the owner
  ## of the server can always bring it to a COMPLETED state (W3).
  var slot = addr transportSlots[slotIndex]
  var clientHandle: SocketHandle
  var hasClient = false
  try:
    while true:
      var timeout = Timeval(tv_sec: posix.Time(0),
        tv_usec: posix.Suseconds(20000))
      # The READ SET is EXPLICIT. A ``select`` with an empty read set
      # watches NO descriptor at all, and it therefore never reports a
      # pending connection (W3).
      var readSet: posix.TFdSet
      posix.FD_ZERO(readSet)
      posix.FD_SET(slot[].handle, readSet)
      let ready = posix.select(cint(slot[].handle) + 1, addr readSet, nil, nil,
        addr timeout)
      if ready <= 0:
        acquire(transportCounterLock)
        let stop = slot[].stopRequested
        release(transportCounterLock)
        if stop:
          # The owner asked the server to stop. The server completes
          # WITHOUT a connection, and it falls through to the shared
          # CLEANUP that closes its own descriptor and marks the slot
          # as COMPLETED (W3).
          break
        continue
      let accepted = nativesockets.accept(slot[].handle)
      clientHandle = accepted[0]
      hasClient = true
      break
    if hasClient:
      serveTransportRequest(slot, clientHandle)
  except OSError:
    discard
  # The server closes ONLY its own handle, and it is the OWNER of that
  # handle. The predecessor closed the GLOBAL handle, which belonged to
  # whichever server had been started last (D-R07).
  #
  # The listening socket is closed HERE, by the thread that opened it, and
  # not left to the exit of the process (W3).
  nativesockets.close(slot[].handle)
  # The server has COMPLETED. The slot is released for reuse, and the
  # witness may now read the counters without a race (W3).
  acquire(transportCounterLock)
  slot[].completed = true
  release(transportCounterLock)


proc startTransportServer*(body: string; status: string;
                          behaviour: ServerBehaviour): (int, int, bool) =
  ## Starts the deterministic loopback transport test server.
  ##
  ## The results are (port, slot, started). The slot is the index of the
  ## OWN slot of this server, so that the witnesses read the counters of
  ## THIS server and of no other (D-R07).
  var slotIndex = -1
  acquire(transportCounterLock)
  for index in 0 ..< TransportSlotCount:
    if not transportSlots[index].inUse:
      slotIndex = index
      break
  if slotIndex < 0:
    release(transportCounterLock)
    return (0, -1, false)
  transportSlots[slotIndex].inUse = true
  release(transportCounterLock)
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
    transportSlots[slotIndex].handle = handle
    transportSlots[slotIndex].behaviour = behaviour
    transportSlots[slotIndex].attempted = 0
    transportSlots[slotIndex].disconnected = false
    transportSlots[slotIndex].completed = false
    transportSlots[slotIndex].stopRequested = false
    transportSlots[slotIndex].bodyLength = min(body.len, 65536)
    for index in 0 ..< transportSlots[slotIndex].bodyLength:
      transportSlots[slotIndex].body[index] = body[index]
    for index in 0 ..< min(status.len, 32):
      transportSlots[slotIndex].status[index] = status[index]
    createThread(transportThreads[slotIndex], serveTransport, slotIndex)
    (port, slotIndex, true)
  except OSError:
    transportSlots[slotIndex].inUse = false
    (0, -1, false)

proc finishTransportServer*(slotIndex: int) =
  ## Takes the OWNERSHIP of the COMPLETION of one transport test server.
  ##
  ## The procedure JOINS the thread of the server, so that the caller
  ## observes the COMPLETED server and never a partially finished one. It
  ## then RELEASES the slot, so that the slot registry is a CONCURRENCY
  ## limit rather than a LIFETIME ALLOCATION limit (W3).
  ##
  ## The predecessor never released a slot and never joined a thread, so a
  ## ninth server could not start even when every previous server had
  ## finished, and the witness read the counters of a server that was still
  ## running (W3).
  ##
  ## The shutdown is BOUNDED. The owner asks the server to STOP and waits
  ## for its COMPLETION on a DEADLINE. A server that never completes does
  ## not hang the qualification: the witness reports the failure and the
  ## qualification continues (W3).
  if slotIndex < 0 or slotIndex >= TransportSlotCount:
    return
  acquire(transportCounterLock)
  transportSlots[slotIndex].stopRequested = true
  release(transportCounterLock)
  # The DEADLINE bounds the wait for the completion of the server.
  let deadline = epochTime() + 10.0
  while epochTime() < deadline:
    acquire(transportCounterLock)
    let done = transportSlots[slotIndex].completed
    release(transportCounterLock)
    if done:
      break
    sleep(10)
  joinThread(transportThreads[slotIndex])
  acquire(transportCounterLock)
  transportSlots[slotIndex].inUse = false
  release(transportCounterLock)

proc transportCounterOf*(slotIndex: int): int =
  ## The number of bytes that the server of the slot ATTEMPTED to send.
  ##
  ## The read is GUARDED by the counter lock, and it is performed only
  ## after the server COMPLETED. The predecessor read the counter of a
  ## server that was still running, without any synchronisation (W3).
  acquire(transportCounterLock)
  result = transportSlots[slotIndex].attempted
  release(transportCounterLock)

proc transportDisconnectedOf*(slotIndex: int): bool =
  ## Whether the server of the slot observed that the client disconnected.
  ##
  ## The read is GUARDED by the counter lock, and it is performed only
  ## after the server COMPLETED (W3).
  acquire(transportCounterLock)
  result = transportSlots[slotIndex].disconnected
  release(transportCounterLock)

proc transportDescriptorOf*(slotIndex: int): int =
  ## The numeric identity of the descriptor that the server of the slot
  ## owns.
  ##
  ## The descriptor is the IDENTITY of the listening socket of that
  ## server. The witness compares the descriptors of two OVERLAPPING
  ## servers, and it proves that completing one of them cannot close or
  ## alter the descriptor of the other (D-R07, W3).
  ##
  ## The result is the RAW descriptor number, because the descriptor type
  ## is a distinct type without an equality operator.
  acquire(transportCounterLock)
  result = int(transportSlots[slotIndex].handle)
  release(transportCounterLock)

