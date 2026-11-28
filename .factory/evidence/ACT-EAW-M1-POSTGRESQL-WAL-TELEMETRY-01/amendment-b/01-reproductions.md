# 01 — Reproductions

Every finding was reproduced against the UNCHANGED entry HEAD
`1a03bc4e118f60a1360d6d96c5c142140083a874`, before any production change.
The reproductions are recorded here with the evidence that produced them.

## W0A — The qualification regressions

### F16 — The subject manifest collapsed to one file

**Reproduced.** The entry receipt recorded `subject_files: 1` while the
repository tracked 226 files.

The defect was in `src/eaw/qualification/subject.nim`. The producer
emitted a NUL delimited listing:

```nim
let (output, ok) = gitLines(root, @["ls-files", "--stage", "-z"])
```

and the consumer split it on a NEWLINE:

```nim
for line in execution.stdout.splitLines():
  if line.len > 0:
    lines.add(line)
```

The two delimiters disagree, so the whole listing became ONE record.

**Executable evidence.** A program that called the production
`subjectManifest` on the entry tree produced:

```
authority: git
entries: 1
  .factory/epic-board.md 100644 9e922d47... 0 .factory/evidence/.../00-entry-state.md
  100644 3d0c67ed... 0 .factory/evidence/.../01-toolchain.md ...
```

One entry whose "path" was the entire NUL delimited listing.

**After the correction.** The same program now produces `entries: 193`
and `uncovered tracked paths: 0`.

### F17 — Every M1 obligation was registered twice

**Reproduced.** `tests/support/registry.nim` contained:

```nim
for witness in M1Witnesses:
  result.add(witness)
for witness in M1Witnesses:
  result.add(witness)
```

`tests/support/registry_m1.nim` holds 40 entries. The registry therefore
held 150 distinct identities in 190 registration entries, and the receipt
reported 190 mandatory obligations against 150 distinct witnesses.

### F18 — The M1 receipt identified the wrong ACT

**Reproduced.** The entry receipt carried:

```json
{ "act_id": "ACT-EAW-M0-FOUNDATION-CORRECTION-01", "amendment": "B" }
```

Neither the M1 ACT nor its CI Amendment A. The identity was hardcoded in
`tools/receipt.nim`.

### F19 — The CI gate accepted almost empty receipts

**Reproduced by source inspection and confirmed.** The entry
`src/eaw/qualification/ci_gate.nim` skipped every identity check whose
input was empty:

```nim
if input.receiptSubject.len > 0 and input.expectedSubject.len > 0 and
   input.receiptSubject != input.expectedSubject:
```

and `tools/ci_gate.nim` supplied zero or empty defaults for every
missing field. The document

```json
{ "status": "passed", "assertions_executed": 1 }
```

therefore satisfied the entry gate.

**After the correction**, the same document is rejected with eight
distinct reasons:

```
CI GATE: FAIL
  - the mandatory witnesses are not all covered: T01 ... CI06
  - the qualification receipt carries no schema version
  - the qualification receipt carries no platform identity
  - the qualification receipt carries no subject identity
  - the qualification receipt carries no registry identity
  - the mandatory suites are not all covered: unit, integration, contract, process, telemetry, qualification
  - the qualification receipt carries no identity for the executables: eaw, gates, receipt, ci_gate
  - the qualification receipt publishes no subject manifest
```

### F20 — The witnesses did not match their obligations

**Reproduced.** The entry test implementations established weaker
properties than their registered obligations. The clearest case was
**M132**, whose registered obligation is

> a conflicting duplicate metric series is rejected

and whose assertion was

```nim
harness.check("M132", "the duplicate series are not combined",
  duplicateInstance.walOccupancy.value == 100, ...)
```

It required the production collector to ACCEPT the first of two
conflicting series. Implementing the correct behaviour would have broken
the test.

**M109** created a directory that was not a Git repository and never
deleted a tracked input, so it repeated M108 and established nothing
about the property it claimed.

**CI02**, **CI03**, **CI04** and **CI06** passed artificial summary
fields to the evaluator instead of invoking the production entry point.

## The telemetry findings

### F01 — The SQL derived metric names carried the collector prefix

**Reproduced.** The entry implementation used
`cnpg_collector_pg_replication_in_recovery`,
`cnpg_collector_pg_replication_is_wal_receiver_up`,
`cnpg_collector_pg_replication_slots_pg_wal_lsn_diff`,
`cnpg_collector_pg_replication_slots_active`,
`cnpg_collector_pg_stat_archiver_*` and
`cnpg_collector_pg_stat_replication_*`.

The upstream project publishes a user defined metric as
`cnpg_<query>_<column>`, so the correct names carry NO collector prefix.
The entry fixtures repeated the same error, so the collector and the
fixture agreed with each other and with nothing else.

### F02 — The WAL occupancy mixed bytes and segment counts

**Reproduced.** The entry collector read `volume_max` as a BYTE
quantity:

```nim
let walVolume = sampleValueByLabel(samples, MetricWal, "value", "volume_max")
inst.walCapacity = bytesFrom(walVolume, provenance, ...)
```

The upstream exporter publishes `volume_max` as a SEGMENT count, derived
by dividing `volume_size` by the WAL segment size:

```go
exporter.Metrics.PgWALDirectory.
  WithLabelValues("volume_max").
  Set(walVolumeSize / cachedWalPgSettings.walSegmentSize)
```

The entry fixture concealed the error by putting a byte quantity into
`volume_max`.

**The upstream example, applied to the entry implementation:**

```
WAL share = 150994944 / 128 = 117964800 %
```

**The correct ratio:**

```
WAL share = 150994944 / 2147483648 = 7.03125 %
```

### F03 — The HTTP adapter was not reachable through the CLI

**Reproduced.** The entry CLI accepted only `--telemetry PATH` and
always called `loadTelemetryFixture`. The `TelemetryRequest` type
declared the HTTP configuration fields, but no command path consumed
them.

### F04 — The HTTP bounds were postconditions

**Reproduced.** The entry adapter read the whole body and rejected it
afterwards:

```nim
let response = client.get(config.url)
...
result.body = response.body
...
if result.body.len > config.maxBodyBytes:
  result.outcome = hoTooLarge
```

`connectTimeoutMs` was declared and never consumed, and `sanitizedUrl()`
existed but was not used by the acquisition.

### F05 — The identity binding accepted unidentified telemetry

**Reproduced.** The entry assessment started at `var bound = true` and
only cleared the flag on a mismatch. An unknown instance name, a missing
telemetry Pod UID and a missing topology Pod UID were all accepted.

### F06 — The slot location was confused with the slot consumer

**Reproduced.** The entry fixture placed the inactive slot
`elephant_3` (48 GiB) inside the exposition of `elephant-3` itself, and
the assessment reported the retention against `elephant-3`.

### F07 — Empty observations produced healthy assessments

**Reproduced.** The entry assessment used a single `incomplete` flag for
every dimension, and derived the health from the ABSENCE of a finding.
An empty collection reached:

```json
{ "telemetry_complete": true, "replication_status": "healthy",
  "archive_status": "healthy", "wal_storage_status": "healthy" }
```

### F08 — The archive backend authority was incomplete

**Reproduced.** The entry fixture adapter never read the `archiveBackend`
field of the manifest; it hardcoded `abUnknown`. The recoverability was
established by the PRESENCE of two timestamps, so two observed ZEROS
produced a healthy recoverability. A nonzero historical failure counter
made the archiving permanently degraded.

### F09 — Ambiguous series resolved to the first match

**Reproduced.** The entry lookups returned the first matching sample, and
the parser exposed `labelKey()` without using it to reconcile duplicates.

### F10 — The CI subject comparison was tautological

**Reproduced.** The entry workflow read the expected subject OUT of the
receipt and then validated the receipt against it.

### F11 — Untrusted branch metadata was interpolated into shell code

**Reproduced.** The entry workflow contained:

```yaml
echo "SOURCE_BRANCH=${{ github.head_ref || github.ref_name }}"
```

### F12 — The live collection supplied no acquisition timestamp

**Reproduced.** The entry normalization boundary was called as
`normalizeObservation(resources, target)`, so the timestamp defaulted to
zero, and the pure Lease evaluator returned `ltoUndetermined`.

### F13 — The JSON output was two documents

**Reproduced.** The entry CLI wrote the observation document and then a
SEPARATE `diagnosticJson` document per diagnostic assessment.

### F14 — The configured thresholds were not applied

**Reproduced.** The entry policy declared `slotRetentionBytes` and the
assessment reported ANY positive distance with investigation severity.
`receiveLag` and `flushLag` were never populated.

### F15 — The artifact and aggregate custody defects

**Reproduced by source inspection.** The entry workflow created the
identity file under `build/` before `make clean`; copied the receipt to
`subject-manifest.json`; used `sha256sum * > SHA256SUMS`, so the
checksum file included itself; uploaded with
`if-no-files-found: ignore`; collected evidence only on success; checked
only the matrix job result; verified the Nim version but not the
toolchain download; used Python for the receipt extraction; and
`PROMOTED_RECEIPT` still targeted the M0 evidence.
