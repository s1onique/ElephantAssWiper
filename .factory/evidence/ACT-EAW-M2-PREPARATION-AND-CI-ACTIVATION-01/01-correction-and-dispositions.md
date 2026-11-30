# ACT-EAW-M2-PREPARATION-AND-CI-ACTIVATION-01 — AMENDMENT A

## The scope of this amendment

This amendment closes the two P0 findings of the review and the bounded
residuals that they exposed. It introduces NO new framework, NO new
dependency, NO remediation executor and NO infrastructure mutation.

| Work item | Disposition |
| --------- | ----------- |
| W0 — the qualification subject covers the executed code | CLOSED |
| W1 — the empirical metric contract matches the deployed exporter | CLOSED |
| W2 — the slot and sender authority | CLOSED |
| W3 — the bounded test infrastructure residuals | CLOSED |
| W4 — the qualification of the committed source | PERFORMED |
| W5 — the remote activation and the live qualification | NOT ESTABLISHED |
| W6 — the terminal disposition | RECORDED |

## W0 — the qualification subject covers the executed code

The review established that the qualification subject covered only the
TRACKED inputs, while the compiler and the suites consumed UNTRACKED
sources and UNTRACKED fixtures. The published subject therefore described
a tree that was not the tree that ran.

The correction does NOT change the hashing algorithm and does NOT introduce
a manifest format. It adds the missing INVARIANT to the existing subject
implementation:

* the receipt generator now acquires the UNTRACKED files of the working
  tree, and
* every eligible untracked file is a PROBLEM of the qualification, because
  it does not participate in the published subject.

The invariant is therefore:

```
EXPECTED_QUALIFICATION_INPUTS
  = TRACKED_QUALIFICATION_INPUTS
  = HASHED_QUALIFICATION_INPUTS
  = PUBLISHED_MANIFEST_INPUTS
```

and an untracked source file consumed by the compilation, or an untracked
fixture consumed by the qualification, INVALIDATES the subject
qualification.

The demonstration is direct. With the new source files still untracked,
the receipt reports:

```
QUALIFICATION: FAIL
  - the qualification input 'src/eaw/adapters/metrics_slots.nim' is not
    tracked by Git and does not participate in the qualification subject
  - ... (18 eligible untracked inputs in total)
```

The count of the eligible inputs is RECOMPUTED by the receipt from the
Git index. It is never hardcoded.

## W1 — the empirical metric contract matches the deployed exporter

The review established that the implementation and the fixtures agreed with
each other and NOT with the exporter. Three metric identities were
INVENTED:

| Invented identity | The published identity |
| ----------------- | ---------------------- |
| `cnpg_pg_settings_max_slot_wal_keep_size` | `cnpg_pg_settings_setting{name="max_slot_wal_keep_size"}` |
| `cnpg_pg_replication_slots_max_count` | `cnpg_collector_pg_wal{value="slots_max"}` |
| `cnpg_pg_stat_replication_replay_lag_seconds` as the local lag | `cnpg_pg_replication_lag` |

The identities are now derived from the upstream source of the pinned
release `v1.28.1` (operator commit `1ecc48340`):

* the published monitoring configuration of the release defines the
  `pg_settings` query with the columns `name` (LABEL) and `setting`
  (GAUGE), the `pg_replication` query with the column `lag`, and the
  `pg_replication_slots` query with the columns `slot_name`, `slot_type`,
  `database`, `active` and `pg_wal_lsn_diff`;
* the upstream collector computes the `slots_max` bound and publishes it
  through the `value` label of `cnpg_collector_pg_wal`, as a NON-FINITE
  value when the setting `max_slot_wal_keep_size` is `-1`, and it expresses
  the bound in WAL SEGMENTS.

The following corrections follow from that authority:

| Item | Correction |
| ---- | ---------- |
| The retention limit | the series carries the `name` label, and the value is the setting in MEGABYTES |
| The slot bound | the `value="slots_max"` dimension of the collector metric, in WAL SEGMENTS |
| The local lag | an INDEPENDENT observation, `cnpg_pg_replication_lag`, and not the per-connection sender lag |
| The signed distance | BOTH bounds of the signed conversion are checked before the conversion |
| The retention estimate | the evidence state of the estimate FOLLOWS the evidence state of the signed measurement |
| The retention limit | the multiplication into bytes is BOUNDED before the conversion |
| The physical slots | the `database` label is EMPTY, because a physical slot is not associated with a database |

The regression control is in the EMPIRICAL witnesses themselves. They pin
the published identities and they name the invented ones. Substituting an
invented identity produces three NAMED failures:

```
FAIL M121  an unlimited retention limit is observed
FAIL M121  the slot retention limit is the observed setting
FAIL M121  the invented setting identity is not used
```

The first failure is the SEMANTIC one: with the invented identity the
unlimited retention configuration is no longer recognised at all.

## The provenance of the empirical fixtures

The three fixture categories are kept SEPARATE:

| Category | Manifest provenance | Permitted contents |
| -------- | ------------------- | ------------------ |
| A raw capture | `capture` | the actual exporter response, byte for byte |
| A faithful reconstruction | `reconstructed` | the OBSERVED values and label sets, with the omissions documented |
| A synthetic scenario | `synthetic` | deliberately constructed measurements that exercise a specified behaviour |

| Fixture | Provenance | Basis |
| ------- | ---------- | ----- |
| `telemetry-cnpg128-healthy` | `reconstructed` | the observed exposition of the healthy reference |
| `telemetry-cnpg128-standby-slot-retention` | `reconstructed` | the observed exposition of the degraded reference |
| `telemetry-cnpg128-primary-unavailable` | `synthetic` | a constructed scenario that exercises an absent primary side |

The reconstructions carry the OBSERVED measurements: the WAL segment
counts, the WAL byte counts, the slot distances, the archiver counters and
the label sets. No measurement was invented, changed or substituted, and the
omitted series are documented in the manifest.

The capture-count discrepancy between the exit report and the timestamps of
the reconnaissance document is recorded as **UNRESOLVED**. The original
capture inventory is no longer available, and the provenance of a fixture
does not establish how many captures were taken.

## W2 — the slot and the sender authority

The domain now carries a STRUCTURED relationship between a slot and the
instance that exposes it:

```
SlotRelationship = srUnknown | srPrimaryHA | srStandbyHA |
                   srExternalPhysical | srLogical
```

The distinction is derived from the OBSERVED facts: the slot type, the
managed status and the observed recovery role of the exposing instance.

The consequence is the one the review required:

```
STANDBY_HA_SLOT_INACTIVE
  does not imply
DESIGNED_CONSUMER_DISCONNECTED
```

A synchronized standby copy is normally inactive, because no local WAL
sender consumes it. It is reported as a LOCAL retention condition, through
the distinct finding `STANDBY_LOCAL_SLOT_RETENTION`, and it is never
reported as an inactive primary slot.

The local retention reporting is kept INDEPENDENT of the relationship
classification, and the empirical witnesses now verify the STRUCTURED
observations and the STRUCTURED findings. The predecessor searched the
diagnostic prose for the words "stale" and "permanently", so its witness
passed even when the underlying model attributed the retention to the
wrong instance.

The SENDER authority no longer has an unknown-primary fallback. The
primary side samples are accepted only from an AUTHORITATIVE reporter that
AGREES with the primary that the observed topology established, and the
current primary must be ESTABLISHED. A COMPETING report is REJECTED
rather than resolved by taking the first, and the ambiguity is reported.

The COVERAGE is no longer vacuous. The set equality alone is not
sufficient: the coverage is established only when the topology itself is
COMPLETE, that is, when every instance is positively owned by the cluster
and carries a Pod UID. Two empty sets no longer satisfy the coverage.

## W3 — the bounded test infrastructure residuals

The per-server ownership correction is KEPT. The residual synchronization
problems are closed:

| Residual | Correction |
| -------- | ---------- |
| The unsynchronized counters | the transmission counters are GUARDED by an explicit lock, and the witness reads them only after the server COMPLETED |
| The lifetime allocation limit | the slot is RELEASED after the completion of its server, so the registry is a CONCURRENCY limit |
| The leaked listening socket | the server closes its OWN descriptor, and it is the OWNER of that descriptor |
| The unbounded shutdown | the accept is BOUNDED, and the owner asks the server to STOP and waits for its COMPLETION on a DEADLINE |

The D-R07 regression witness is now DETERMINISTIC rather than
statistical. Two servers run at the SAME TIME with OVERLAPPING lifetimes,
and the witness proves that completing the first server cannot close or
alter the descriptor of the second one:

```
PASS M131  the overlapping servers own different descriptors
PASS M131  completing one server never alters the descriptor of the other
PASS M131  the surviving server still answers after the other completed
```

The `ValidatorOutcome` enumeration now defaults to `voUnavailable`. An
unconstructed outcome is never an acceptance, and a validator that timed
out or that crashed can never satisfy a positive control.

The mandatory registry is NOT expanded. It remains at 156 obligations, and
the new assertions are attached to the EXISTING obligations.

## The disclosure review of the outgoing commits

The review required a review of ALL outgoing commits, including the
previous live reconnaissance evidence, and it stated that a secret scan
alone does not establish that the evidence is safe to publish.

The review found and corrected the following disclosures in the committed
evidence and in the empirical fixtures:

| Disclosure | Correction |
| ---------- | ---------- |
| The SSH address of the remote host | REDACTED |
| The kubeconfig path of the operator | REDACTED |
| The Pod addresses of the production instances | REDACTED |
| The object store bucket of the archive backend | REDACTED |
| The Kubernetes context name | REDACTED |
| The namespace names of the production clusters | SANITIZED |
| The instance names of the production instances | SANITIZED |

The FACTS are preserved. The measurements, the incident conditions, the
verdicts and the correction of the reconnaissance interpretation are
unchanged, and the sanitized identifiers remain stable across the
evidence, the fixtures and the witnesses.

The remaining private addresses in the fixtures are the RFC 1918
documentation addresses that the pre-existing tracked fixtures already
carried. They are synthetic and they were never observed.

## The terminal dispositions

```
ENTRY_HEAD: 72bc2216109b6e7f6817be878df14948abc27ecc
TESTED_HEAD: 208522cfd984ee3425f260c25f35b659142876a6
FINAL_HEAD: 208522cfd984ee3425f260c25f35b659142876a6

WORKTREE_STATUS: CLEAN
SUBJECT_SHA256: 9575ad26d7bad46fc0b01b6cbdb511a35cfa5d04436e8b066257e918ba6382be
SUBJECT_INPUTS: 250
UNCOVERED_INPUTS: 0
REGISTRY_SHA256: 239512d7aa4702da8ecdb666d75a696edeaae3c540cf3d6c2273deff83655680

EMPIRICAL_CONTRACT: PUBLISHED_IDENTITIES, SIGNED_DISTANCE,
                    UNAVAILABLE_CAPACITY, UNLIMITED_LIMIT, EMPTY_DATABASE_LABEL
PRIMARY_SLOT_AUTHORITY: OBSERVED
STANDBY_SLOT_AUTHORITY: OBSERVED
SENDER_AUTHORITY: AUTHORITATIVE_REPORTER_AGREES_WITH_ESTABLISHED_PRIMARY
TEST_SERVER_OWNERSHIP: PER_SERVER_SLOT, LOCKED_COUNTERS, BOUNDED_SHUTDOWN

MANDATORY_OBLIGATIONS: 156
ASSERTION_RECORDS: 859
RECEIPT_CONTROLS_PASSED: 15
RECEIPT_CONTROLS_UNAVAILABLE: 2

CI_RUN_ID: NOT_ESTABLISHED
LINUX_AMD64: NOT_ESTABLISHED
DARWIN_ARM64: LOCAL_ONLY
AGGREGATE_GATE: NOT_ESTABLISHED

LIVE_EAW_HEALTHY_REFERENCE: NOT_DEMONSTRATED
LIVE_EAW_DEGRADED_REFERENCE: NOT_DEMONSTRATED

SOURCE_VERDICT: PASS
CI_VERDICT: NOT_ESTABLISHED
LIVE_VERDICT: NOT_ESTABLISHED
M2_VERDICT: CONDITIONAL_GO
BLOCKERS: the remote qualification and the live operational qualification
```

### The subject reconciliation, as published

The receipt publishes the reconciliation, so that the conservation
invariant is verifiable from the receipt alone:

```
subject_tracked_inputs   : 250
subject_hashed_inputs    : 250
subject_published_inputs : 250
subject_untracked_inputs : 0
subject_uncovered_inputs : 0
subject_authority        : git
```

The counts are ACQUIRED from the Git index. They are never hardcoded. The
review estimated 243 inputs; the recomputed count is 250, because the
correction added the transport server module and the topology fixture of
the empirical scenario.

### The two qualifications of the committed subject

The subject was qualified twice, and the two runs agree:

| Run | Location | Subject | Assertions | Mandatory |
| --- | -------- | ------- | ---------- | --------- |
| The working tree | the checkout | `9575ad26...` | 859 | 156/156 |
| A fresh clone | `/tmp/eaw-final` | `9575ad26...` | 859 | 156/156 |

The IDENTICAL subject in two different checkout locations is the evidence
that the identity depends on the CONTENT of the tracked inputs and on
nothing else.

### The receipt controls, as executed

```
CONTROLS_REQUIRED:   17
CONTROLS_EXECUTED:  15
CONTROLS_PASSED:    15
CONTROLS_FAILED:     0
CONTROLS_UNAVAILABLE: 2  (RC14 and RC16: no remote producer receipt)
```

RC14 and RC16 are UNAVAILABLE locally, because the receipt of a REAL
remote producer exists only after the aggregate job of the continuous
integration has reconciled the two mandatory platforms. They are not
passing controls, and they are not counted as such.

The wiring was verified against a simulated remote producer receipt, and
both controls then EXECUTED and PASSED:

```
PASS RC14: a genuine remote producer receipt is accepted
PASS RC16: the missing mandatory platform artifact is rejected
```

### The end to end evidence of the corrected contract

The production executable, run against the topology and the telemetry of
the observed incident, reports:

```
TELEMETRY_INCOMPLETE        | inst-a-1 | the metrics exporter could not be reached
REPLICATION_DISCONNECTED    | inst-a-3 | the WAL receiver is not running
SLOT_RETENTION_OBSERVED     | inst-a-3 | _cnpg_inst_a_2 | 35 GiB consumed by inst-a-2
STANDBY_LOCAL_SLOT_RETENTION| inst-a-3 | _cnpg_inst_a_2 | 35 GiB
TELEMETRY_INCOMPLETE        | inst-a-3 | the WAL share of the volume could not be established
```

The synchronized standby copy is reported as a LOCAL retention condition
and never as an inactive primary slot, and the reported quantity is the
OBSERVED byte quantity of the reconnaissance.

The independent dispositions are established ONLY as follows:

```
M1_SOURCE_QUALIFIED: ESTABLISHED
CI_REMOTE_QUALIFIED: NOT ESTABLISHED
M1_LIVE_TELEMETRY_QUALIFIED: NOT ESTABLISHED
GO_M2_TEMPORAL_DIAGNOSIS: CONDITIONAL
```
