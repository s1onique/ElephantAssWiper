# 03 — The acquisition and the parser

## The acquisition

`src/eaw/adapters/metrics_http.nim` retrieves the exposition of ONE
instance exporter. The adapter is deliberately small.

| Requirement | How it is met |
| ----------- | ------------- |
| The endpoint is associated with an observed instance identity | The configuration carries the instance name and the Pod UID, and the observation carries the same provenance. |
| An explicit connection deadline | The client carries a request deadline. |
| An explicit request deadline | The client carries the request timeout. |
| A bounded response body | The body is compared against the configured bound, and an oversized body is a distinct outcome. |
| No uncontrolled redirects | The client is created with zero permitted redirects. |
| No arbitrary target discovery | The URL is the one that the caller configured. |
| The TLS verification is enabled | An HTTPS endpoint with the verification disabled is REFUSED, not silently accepted. |
| Credentials never reach the output | The userinfo component of a URL is removed before the URL is used or reported. |
| Independent outcomes per instance | One unreachable exporter never invalidates the others. |
| HTTP 200 does not mean healthy | The status code only establishes that the exposition was retrieved. The PostgreSQL health comes from the metrics. |

### The distinct outcomes

| Outcome | Meaning |
| ------- | ------- |
| `hoRetrieved` | The exposition was retrieved and parsed. |
| `hoUnavailable` | The exporter could not be reached. |
| `hoTimeout` | The deadline expired before the response arrived. |
| `hoHttpError` | The exporter answered with a non-success status, or the protocol failed. |
| `hoMalformed` | The body was not a valid exposition. |
| `hoTooLarge` | The body exceeded the configured bound. |

An error is never an empty result, and an empty result is never a healthy
PostgreSQL.

### What EAW does NOT do

| Not done | Why |
| -------- | --- |
| `kubectl exec` | It is a mutation-capable path, and it is not required. |
| Kubernetes API proxying | It needs a different authorisation than a read-only collection. |
| Port forwarding | It requires `create` on `pods/portforward`, despite being observational. It is therefore NOT equivalent to a read-only API collection and it needs separate authorisation. |
| Custom SQL queries | A desirable observation is not a reason to add a query. The one observation that the default set does not expose is reported as `SUPPORTED_BUT_NOT_EXPOSED`. |
| Object storage access | EAW never requests S3 credentials, never lists a production bucket and never modifies object storage. |

The eventual deployment scrapes the Pod-local metrics from INSIDE the
cluster, subject to the NetworkPolicy and the identity verification. That
deployment is a later milestone.

## The parser

`src/eaw/adapters/metrics_parser.nim` implements the exposition format of
the verified exporter. It is not a Prometheus server.

### The supported constructs

| Construct | Supported |
| --------- | --------- |
| A comment line | Yes, it is skipped |
| A `# HELP` header | Yes, it is skipped |
| A `# TYPE` header | Yes, it is skipped |
| A metric name | Yes |
| A label set | Yes, with the documented escapes |
| A numeric value | Yes, including the scientific notation |
| An optional timestamp | Yes, it is accepted |
| An explicit non-finite value | Yes, it is reported as NON-AUTHORITATIVE |
| A duplicated label name | No, it is rejected |
| An unterminated label value | No, it is rejected |

### The distinctions that are preserved

| Input | The domain representation |
| ------ | ------------------------- |
| A metric that reports zero | An OBSERVED zero |
| An absent metric | MISSING |
| An exporter that cannot be reached | UNAVAILABLE |
| A value of `NaN` | NON-AUTHORITATIVE numeric evidence |
| A malformed value | INVALID |
| Conflicting duplicate series | CONFLICTING |
| A metric that the version does not expose | UNSUPPORTED |

The witnesses M129, M130 and M132 qualify those distinctions against the
PRODUCTION parser and the PRODUCTION collector.

### The bounds

| Bound | Value |
| ----- | ----- |
| The number of samples in one body | 20000 |
| The length of one line | 8192 bytes |
| The number of labels in one series | 64 |

A body that exceeds a bound is cut short and the truncation is REPORTED.
It is never silently accepted.

### The metric matching

A series is matched by its EXACT metric identity and by the REQUIRED label
set. A series that carries additional labels is accepted, because the
exporter adds labels of its own. A series that lacks a required label is
NOT the series that was asked for.

Two series that share a metric name but carry different label sets are
never combined. The slot distance of two different slots are two
different series, and the collector resolves them by the slot name.

### The sender dimensions

The `pg_stat_replication` query is executed on the PRIMARY only, and the
`application_name` label of a row names the STANDBY that the row describes.
EAW therefore attributes the sender dimensions to the named standby, and
never to the primary that reported them.

A primary legitimately has no sender dimensions of its own. Their absence
is therefore not a gap in the evidence.

## The identical production logic

The fixture path and the HTTP path call the SAME `collectInstance`, and
both feed the SAME `assessTelemetry`. The witness M139 proves it by
comparing the two results field by field.
