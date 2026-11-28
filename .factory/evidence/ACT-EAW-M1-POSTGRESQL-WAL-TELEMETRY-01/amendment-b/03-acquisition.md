# 03 — The acquisition

## The operational path

The entry implementation had an HTTP adapter that no command reached. The
production path now exists:

```
eaw inspect elephant \
  --fixture tests/fixtures/healthy \
  --metrics-config tests/fixtures/http-endpoints.json \
  --output json
```

The configuration file names the endpoints explicitly:

```json
{ "endpoints": [ { "url": "http://elephant-1:9187/metrics", … } ] }
```

The endpoint is bound to an OBSERVED instance of the topology. An
endpoint that cannot be bound is not acquired: an unbound endpoint cannot
establish which instance its exposition describes.

The fixture path and the HTTP path feed the SAME production collector
(`collectInstance`) and the SAME production assessment
(`assessTelemetry`).

## The bounds

The bounds are enforced WHILE the acquisition runs, not afterwards.

| Property | Enforcement |
| -------- | ----------- |
| `CONNECT_DEADLINE` | the client timeout, and the explicit connect budget |
| `TOTAL_MONOTONIC_DEADLINE` | `CLOCK_MONOTONIC`, checked between the reads |
| `RESPONSE_BODY_BOUND` | the bound is applied to the STREAM, chunk by chunk |
| `DECOMPRESSED_BODY_BOUND` | a separate configured bound |
| `TLS_CERTIFICATE_VERIFICATION` | never disabled; an unverified HTTPS endpoint is refused |
| `TLS_HOSTNAME_VERIFICATION` | the platform verifier, with the verification enabled |
| `REDIRECT_POLICY` | `maxRedirects = 0` |
| `SANITIZED_DIAGNOSTICS` | the credentials are removed from every reported URL |

The clock is `CLOCK_MONOTONIC`, through
`src/eaw/adapters/monotonic_clock.nim`. A wall clock can jump, and a
deadline that jumps is not a deadline. The module uses the POSIX clock
directly, so the repository gains no runtime dependency.

The body is read from the response STREAM in bounded chunks:

```nim
let read = response.bodyStream.readData(addr chunk[0], chunk.len)
if read <= 0:
  break
total += read
if total > bodyLimit:
  result.outcome = hoTooLarge
  return result
```

An exporter that sends an excessive body is stopped AT the bound. It is
never buffered in full and rejected afterwards.

## The outcome taxonomy

Every failure mode remains a DISTINCT fact:

| Outcome | Meaning |
| ------- | ------- |
| `hoRetrieved` | the exposition was retrieved and parsed |
| `hoUnavailable` | the exporter could not be reached |
| `hoTimeout` | the deadline expired |
| `hoHttpError` | the exporter answered with a non-success status |
| `hoMalformed` | the body was not a valid exposition |
| `hoTooLarge` | the body exceeded the configured bound |

A failed acquisition produces an UNAVAILABLE instance and a collection
error. It is never an empty exposition.

## The local servers

The ACT permits a local HTTP and a local TLS test server. The
qualification uses the deterministic loopback server of
`tests/telemetry/acquisition_test.nim`, which binds to the loopback
interface only and never reaches a network service.

The TLS case is exercised by the refusal of an unverified HTTPS endpoint,
which is the behaviour the ACT requires: the verification cannot be
turned off.
