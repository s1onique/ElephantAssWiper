# Exit report

## Identity

| Parameter                        | Value                                            |
| -------------------------------- | ------------------------------------------------ |
| `ENTRY_HEAD`                     | `64f1f26e1368e4a4818ebaeff037cb32ef5035bc`       |
| `TESTED_HEAD`                    | `7a8e5636d5069e0ccc78981b3394ca0d9ed5f4ce`       |
| `FINAL_HEAD`                     | the commit that carries this report               |
| `SUBJECT_SHA256`                 | `4ff1f3c3537471c9ca70962934d878cf26f21ce3dbf4cf062f1301b5f49aecfa` |
| `REGISTRY_SHA256`                | `239512d7aa4702da8ecdb666d75a696edeaae3c540cf3d6c2273deff83655680` |
| `HISTORICAL_EVIDENCE_PRESERVED` | **true**                                          |

The registry identity is UNCHANGED from Amendment B and Amendment C, and
the number of distinct mandatory obligations is unchanged at **156**. The
qualification framework was therefore not expanded.

The qualification produced **226** subject manifest entries (Amendment C
produced 219), **156** of **156** mandatory obligations, **791** passing
assertions, and **14** recorded executable identities. Every suite exited
with zero.

The receipt tested the head that carries the source closure, and the
receipt carries the `git` subject authority. The historical evidence of
Amendment C was not modified: the ordinary receipt was written into the
ignored `build/evidence/` directory, and the promotion was not performed.

The historical evidence of Amendment C was NOT modified. The ordinary
receipt was written into the ignored `build/evidence/` directory, and the
promotion was not performed.

## The source corrections

| Finding | Correction                                                                 | Where |
| ------- | -------------------------------------------------------------------------- | ----- |
| C-R01    | The Nim distribution is DOWNLOADED, VERIFIED against the digest that the repository publishes, and THAT artifact is the compiler that the qualification executes. The placeholder digests are gone. | `.github/workflows/ci.yml`, `ci/toolchain-digests.txt` |
| C-R02    | The aggregate gate declares `needs: [workflow-validation, qualify]` and requires BOTH results to be `success`. | `.github/workflows/ci.yml` |
| C-R03    | The receipt mutation controls moved to a POST-QUALIFICATION target that consumes the GENUINE receipt and invokes the PRODUCTION CI executable. The synthetic receipt remains a unit test input and is marked `synthetic` in the document. | `tools/receipt_controls.nim`, `Makefile`, `src/eaw/qualification/receipt_input.nim` |
| C-R04    | The endpoint authority is a LADDER: `PROVISIONAL`, `TOPOLOGY_VERIFIED`, `ENDPOINT_VERIFIED`. The HTTP PEER is compared with the OBSERVED Pod address, and only a peer verified to be the Pod establishes the association. | `src/eaw/domain/endpoint_authority.nim`, `src/eaw/adapters/endpoint_binding.nim`, `src/eaw/adapters/metrics_http.nim` |
| C-R05    | The acquisition identity carries an EXPLICIT validity: `ESTABLISHED`, `CONFLICTING`, `UNAVAILABLE`, `UNOBSERVED`. The CLUSTER UID is compared, and a failed or absent second observation never fails open. | `src/eaw/domain/acquisition_identity.nim`, `src/eaw/domain/acquisition_findings.nim` |
| C-R06    | The CLI uses the SAME provider for the before and the after observation. A fixture backed invocation NEVER reaches Kubernetes. | `src/eaw/cli.nim` |
| C-R07    | The authoritative instances are reconciled by the SET of their POD UIDs. A repeated description of the same Pod is an explicit duplicate, never additional coverage. | `src/eaw/domain/telemetry_assessment.nim` |
| C-R08    | The shared finalization carries the REPORTING instance identity, so that the primary side evidence preserves the identity of the primary that reported it. | `src/eaw/adapters/telemetry_finalize.nim` |
| C-R09    | The proxy is explicitly DISABLED with `CURLOPT_PROXY ""`. | `src/eaw/adapters/curl_shim.c` |
| C-R10    | The resolver capability is READ from the linked library: the asynchronous DNS support and the resolver backend are reported, and the report states that a synchronous resolver is not interrupted by the deadline. | `src/eaw/adapters/curl_shim.c`, `src/eaw/adapters/curl_transport.nim` |
| C-R11    | The body bound is checked BEFORE the allocation and BEFORE the copy, the arithmetic cannot overflow, and the callback returns ZERO on an abort. The result of every security critical option is CHECKED. | `src/eaw/adapters/curl_shim.c` |
| C-R12    | The content decoding is disabled explicitly, and a response that announces a compressed encoding is REJECTED. | `src/eaw/adapters/curl_shim.c`, `src/eaw/adapters/metrics_http.nim` |
| C-R13    | The TLS qualification uses an EPHEMERAL TEST CA with an INDEPENDENTLY CONTROLLED trust configuration, and it exercises all three required cases against the SAME production transport. | `tests/support/tls_probe.nim`, `tests/telemetry/tls_test.nim` |

### The endpoint authority

| Evidence                                               | Authority                     |
| ------------------------------------------------------ | ----------------------------- |
| A configured instance name                             | `PROVISIONAL`                  |
| A matching Kubernetes Pod UID and a positive ownership | `TOPOLOGY_VERIFIED`           |
| An endpoint association derived from Pod-specific routing | `ENDPOINT_VERIFIED`         |
| An arbitrary URL supplied by the configuration        | `PROVISIONAL`                  |

The predecessor reported a single `verified` boolean, and the
configuration was consistent with the topology in every one of those
cases. The association is now verified ONLY when the peer answered on the
address that the OBSERVED Pod reports.

### The acquisition identity

| Before/after condition               | Acquisition authority       |
| ------------------------------------ | --------------------------- |
| Both observed, identities consistent | `ESTABLISHED`               |
| Pod replaced                         | `CONFLICTING`               |
| Primary changed                      | `CONFLICTING`               |
| Cluster UID changed                  | `CONFLICTING`               |
| Cluster disappeared                  | `UNAVAILABLE`                |
| Second acquisition failed            | `UNAVAILABLE`                |
| Second acquisition never performed   | `UNOBSERVED`                 |

### The transport qualification

| Property                        | How it is established                                            |
| ------------------------------- | ----------------------------------------------------------------- |
| The proxy is prohibited          | `CURLOPT_PROXY ""`, and the result of the option is checked        |
| The body bound is enforced DURING the transfer | The bound is checked before the allocation and before the copy |
| The compression is prohibited    | The content decoding is disabled, and a compressed response is rejected |
| The resolver capability is REAL  | The feature flags are read from the linked library                 |
| The TLS positive control exists  | A trusted certificate with a correct hostname is ACCEPTED          |

### The TLS positive control

| Certificate trusted | Hostname matches | Outcome    | Established by |
| ------------------- | ---------------- | ---------- | -------------- |
| No                  | Yes              | **Reject** | the untrusted request is `hoTlsRejected` and delivers no body |
| Yes                 | No               | **Reject** | the wrong hostname request is `hoTlsRejected` |
| Yes                 | Yes              | **Accept** | the trusted request is `hoRetrieved` |

The leaf that names a DIFFERENT host carries NO loopback address in its
`subjectAltName`, so the rejection is the HOSTNAME verification and not
the trust of the certificate.

## The continuous integration

| Parameter               | Value                                             |
| ----------------------- | ------------------------------------------------- |
| `CI_RUN_ID`             | **NOT EXECUTED**                                   |
| `CI_RUN_ATTEMPT`        | **NOT EXECUTED**                                   |
| `LINUX_AMD64`           | **NOT EXECUTED**                                   |
| `DARWIN_ARM64`          | **NOT EXECUTED**                                   |
| `AGGREGATE_GATE`        | **NOT EXECUTED**                                   |
| `RECEIPT_MUTATION_CONTROLS` | `RC01` to `RC16` PASS against the GENUINE receipt, through the PRODUCTION CI executable |

The remote qualification was NOT executed: the push was not authorized.
The workflow was repaired and the local qualification passes, but a local
simulation is NOT a remote qualification.

## The live reconnaissance

| Parameter                       | Value                                                    |
| ------------------------------- | -------------------------------------------------------- |
| `AUTHORIZED_KUBERNETES_CONTEXT` | the authorized context (name REDACTED)                                         |
| `OBSERVED_CNPG_VERSION`         | `1.28.1` (commit `1ecc48340`)                             |
| `LIVE_EXPORTER_CAPTURES`        | 4 observations of `NS-CONFLUENCE/confluence`, 1 of `NS-EVENTS/events` |
| `METRIC_CONTRACT_DISCREPANCIES` | 5, all recorded in the live reconnaissance evidence       |
| `KUBERNETES_MUTATIONS`          | **0**                                                     |
| `POSTGRESQL_MUTATIONS`          | **0**                                                     |
| `S3_MUTATIONS`                  | **0**                                                     |

## The verdicts

| Verdict                     | Value                        | Justification |
| --------------------------- | ---------------------------- | ------------- |
| `M1_VERDICT`                | `M1_SOURCE_QUALIFIED`        | `make check` passes, and `make check-receipt` exercises RC01 to RC16 against the genuine receipt through the production executable |
| `CI_VERDICT`                | `CI_NOT_REMOTE_QUALIFIED`    | The push was not authorized, so no remote run exists |
| `BLOCKERS`                  | the remote push authorization | Every other blocker of Amendment C is closed |
| `KNOWN_LIMITATIONS`         | see below                    |              |

### The permitted dispositions

| Milestone                  | Disposition                   |
| -------------------------- | ----------------------------- |
| Local source qualification | `M1_SOURCE_QUALIFIED`         |
| Remote CI                  | **NOT REACHED**               |
| Live telemetry             | `M1_LIVE_TELEMETRY_QUALIFIED`  |
| Readiness for M2           | **NOT REACHED**               |

### The known limitations

* The remote continuous integration was NOT executed. The workflow was
  repaired, but only a REAL GitHub Actions run on BOTH mandatory platforms
  can establish `CI_REMOTE_QUALIFIED`.
* The live reconnaissance covered ONE cluster with an incident and ONE
  healthy cluster. The incident is a DISK EXHAUSTION of a primary, and
  the retention that it produced. It is NOT the archive offloading
  failure that the original hypothesis named.
* The live evidence is a SNAPSHOT. Four observations over four hours
  established that the condition is STABLE, and not that it is
  permanent.
* The WAL OCCUPANCY could not be computed, because the exporter publishes
  `NaN` for `volume_max` and `volume_size` on CNPG 1.28. The M1
  assessment reports the WAL occupancy as UNOBSERVED on this operator
  version, and it must never report it as healthy.
* The M2 temporal diagnosis is NOT implemented. The reconnaissance
  samples are the evidence that it needs, and not its implementation.
* The `metric contract` of the offline fixtures disagrees with the live
  exporter in five places. The fixtures are not corrected here, because
  the correction belongs with the M2 work that consumes the live
  contract.
