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
##
## The server lives in the transport server module, which owns the WHOLE
## LIFETIME of the test server: the descriptor, the acceptance, the
## transmission counters and the shutdown (D-R07, W3).

import std/times

import ../../src/eaw/adapters/curl_transport
import ../../src/eaw/adapters/metrics_http
import ../support/harness
import ../support/registry
import ./transport_server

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
  let (validPort, validSlot, validStarted) = startTransportServer(validBody,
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

  # The OVERLAPPING LIFETIME witness (D-R07, W3).
  #
  # Two servers run at the SAME TIME, and their lifetimes OVERLAP. The
  # first server is completed while the second one is still listening.
  # The witness proves that completing the first server cannot close or
  # alter the descriptor of the second one.
  #
  # This is the DETERMINISTIC ownership witness. The predecessor kept ONE
  # global socket handle, so the exit of the first server closed the LIVE
  # socket of the second one, and the second server then accepted on a
  # closed handle. Thirty consecutive successful runs are statistical
  # evidence; this witness is a PROOF.
  let (firstPort, firstSlot, firstStarted) = startTransportServer(validBody,
    "HTTP/1.1 200 OK", sbSlowHeaders)
  harness.check("M131", "the first overlapping server starts", firstStarted,
    "the first overlapping server did not start")
  let (secondPort, secondSlot, secondStarted) = startTransportServer(validBody,
    "HTTP/1.1 200 OK", sbBody)
  harness.check("M131", "the second overlapping server starts", secondStarted,
    "the second overlapping server did not start")
  if firstStarted and secondStarted:
    # The two servers OWN DIFFERENT descriptors.
    let firstDescriptor = transportDescriptorOf(firstSlot)
    let secondDescriptor = transportDescriptorOf(secondSlot)
    harness.check("M131", "the overlapping servers own different descriptors",
      firstDescriptor != secondDescriptor,
      "the two servers shared one descriptor")
    # The first server is COMPLETED while the second one is still
    # listening. The second descriptor must survive.
    finishTransportServer(firstSlot)
    let secondDescriptorAfter = transportDescriptorOf(secondSlot)
    harness.check("M131", "completing one server never alters the descriptor " &
      "of the other", secondDescriptorAfter == secondDescriptor,
      "the descriptor of the second server was altered")
    # The second server still ANSWERS after the first one completed. The
    # predecessor closed the LIVE socket of the second server here, and the
    # second server then accepted on a closed handle.
    let (overlapCode, overlapBody, overlapStatus, _, _, _, _) = curlPerform(
      "http://127.0.0.1:" & $secondPort & "/metrics", 2000, 5000,
      1024 * 1024, "identity")
    harness.check("M131", "the surviving server still answers after the " &
      "other completed",
      overlapCode == CURLE_OK and overlapStatus == 200 and
        overlapBody == validBody,
      "code=" & $overlapCode & " status=" & $overlapStatus)
    finishTransportServer(secondSlot)

  # A SERVER that never answers is a TIMEOUT, and the deadline is
  # ENFORCED. The elapsed time is measured OUTSIDE the transport (B-R05).
  let (slowPort, slowSlot, slowStarted) = startTransportServer(validBody,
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
  let (tricklePort, trickleSlot, trickleStarted) = startTransportServer(trickleBody,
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
    # client disconnected before the whole body was sent. The counter
    # belongs to THIS server, so the witness reads the slot of the trickle
    # server and not the counter of whichever server ran last (D-R07).
    #
    # The server COMPLETED before the counter is read, and the read is
    # GUARDED by the counter lock. The predecessor read the counter of a
    # server that was still running, without any synchronisation (W3).
    finishTransportServer(trickleSlot)
    let trickleAttempted = transportCounterOf(trickleSlot)
    harness.check("M131", "the server attempted a partial transmission",
      trickleAttempted > 0, "the server transmitted nothing")
    harness.check("M131", "the client disconnected before the whole body",
      trickleAttempted < trickleBody.len,
      "the server transmitted " & $trickleAttempted & " of " &
        $trickleBody.len & " bytes")

  # An OVERSIZED FIXED body aborts the transfer AT the bound.
  var oversized = ""
  for _ in 0 ..< 4000:
    oversized.add "cnpg_collector_up 1\n"
  let (fixedPort, fixedSlot, fixedStarted) = startTransportServer(oversized,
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
  let (chunkedPort, chunkedSlot, chunkedStarted) = startTransportServer(oversized,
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
  let (redirectPort, redirectSlot, redirectStarted) = startTransportServer(validBody,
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
