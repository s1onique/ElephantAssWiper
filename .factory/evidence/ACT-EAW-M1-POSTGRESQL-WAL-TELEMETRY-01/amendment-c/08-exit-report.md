# Amendment C — the terminal report

```
ENTRY_HEAD:

The FINAL_HEAD is the commit that carries this report. It is published
AFTER the tested head, because the receipt of a qualification describes
the source that was tested and not the evidence that describes it. The
TESTED_HEAD is therefore the authoritative identity of the tested source,
and the FINAL_HEAD is the identity of the tree that carries the evidence.

```
ENTRY_HEAD: bfe32cb8535e5fb8910e01f2499d02fb010c8ab9
TESTED_HEAD: 3a12aabf343b60fb41f0a681622d26542d5591b5
FINAL_HEAD: f5153df7eed738871b1fe55174de4e23bc0e1882
SUBJECT_SHA256: e07990a78cb893d3ce817337f0ae9764bda752b266caa7c9301d00c0555de670
REGISTRY_SHA256: 239512d7aa4702da8ecdb666d75a696edeaae3c540cf3d6c2273deff83655680

RESIDUAL_FINDINGS_REPRODUCED: 17
RESIDUAL_FINDINGS_CLOSED: 17
RESIDUAL_FINDINGS_OPEN: 0

HTTP_TRANSPORT: libcurl
LIBCURL_VERSION: libcurl 8.7.1
TOTAL_DEADLINE_QUALIFICATION: PASS (a server that never answers and a slow trickle body are both bounded by the total deadline; the elapsed time is measured OUTSIDE the transport)
STREAMING_BOUND_QUALIFICATION: PASS (the write callback ABORTS the transfer at the bound; the server records how much it attempted to transmit)
TLS_QUALIFICATION: PASS (an untrusted certificate and a certificate with a wrong hostname are both REJECTED)

CLI_HTTP_PATH: PASS (the production executable is invoked with the documented command; the server received the request independently of the output document)
PRE_POST_IDENTITY_QUALIFICATION: PASS (a replaced Pod and a moved primary are both detected by the acquisition identity interval)
SHARED_COLLECTION_FINALIZATION: PASS (the fixture path and the HTTP path call the SAME finalization)
ARCHIVE_BACKEND_AUTHORITY: PASS (the backend is derived from the OBSERVED cluster specification through the domain rule)
LEASE_FRESHNESS_QUALIFICATION: PASS (the fractional second RFC3339 form is parsed and the live path passes the observation time)

CI_WORKFLOW_VALIDATION: PASS (actionlint 1.7.7, exit status 0; the Linux AMD64 asset digest matches the recorded value)
AGGREGATE_GATE_QUALIFICATION: PASS (the aggregate mode accepts a receipt of the expected producer on a different validating host and rejects a receipt of a different producer)
RECEIPT_MUTATION_CONTROLS: 15/15 satisfied

UNIQUE_MANDATORY_OBLIGATIONS: 156
SATISFIED_MANDATORY_OBLIGATIONS: 156
ASSERTION_RECORDS: 780

HISTORICAL_EVIDENCE_PRESERVED: true
WORKING_TREE_CLEAN: false

LIVE_KUBERNETES_ACCESS: false
KUBERNETES_MUTATIONS: 0
POSTGRESQL_MUTATIONS: 0
S3_MUTATIONS: 0

PUSHED: false
MERGED: false

M1_VERDICT: PARTIAL_M1_TELEMETRY
CI_VERDICT: CI_CONFIGURED_REMOTE_PENDING

BLOCKERS:
  - the remote platform qualification has NOT been executed. The workflow
    is configured, it is semantically valid, and the aggregate gate
    reconciles a receipt of a remote producer, but the run itself
    requires an authorised branch push, which this amendment does not
    authorise.
  - the live CNPG reconnaissance has NOT been executed. The acquisition
    is bounded, the identity is established, and the diagnostic authority
    is repaired, but NO real exporter observation exists yet.

KNOWN_LIMITATIONS:
  - the HTTP transport depends on libcurl. It is a documented external
    dependency with a recorded runtime version, a pinned CI provisioning
    step and a documented license review.
  - the TLS qualification uses the ``openssl s_server`` executable. The
    witness REPORTS the absence of the executable rather than skipping
    silently, and the CI workflow provisions it on both mandatory
    platforms.
  - the archive backend of the operational path is derived from the
    observed cluster specification. The rule covers the native Barman
    backend and the Barman Cloud plugins; a plugin with an unexpected
    name is reported as an OTHER_PLUGIN backend and never as the native
    one.
  - the acquisition identity interval observes the topology before and
    after the acquisition. A replacement that happens entirely BETWEEN
    the two observations and is reverted before the second one is
    invisible, and no mechanism can detect it.
  - the receipt mutation controls reuse the EXISTING CI obligations. The
    framework was not expanded: the 156 mandatory obligations of the
    entry state are preserved exactly.

---

## The accounting

```
Mandatory obligations:      156
Distinct witnesses:         156
Witness and case pairs:     207
Assertion records:          780
Subject manifest paths:     219
Executables recorded:       13
Suites:                     unit, integration, contract, process, telemetry, qualification
Duplicate registry ids:     0
Subject authority:          git
Receipt status:             passed
```

The receipt accounts for every mandatory obligation exactly once, and
every recorded assertion passed.

## The evidence

| File | Content |
| --- | --- |
| `00-entry-state.md` | the entry head, the preserved corrections and the commits |
| `01-residual-reproductions.json` | the 17 residual findings with their reproductions and dispositions |
| `02-transport-qualification.json` | the libcurl binding, the mechanisms and the ten required server behaviours |
| `03-identity-and-diagnostic-authority.md` | the shared finalization, the structured identity, the acquisition interval and the diagnostic corrections |
| `04-ci-workflow-qualification.md` | the workflow jobs, the four CI corrections and the three gate executions |
| `05-receipt-mutation-controls.json` | the 15 receipt mutation controls and the five canonical relationships |
| `06-witness-execution-audit.json` | the actual assertion descriptions of the 11 requalified witnesses |
| `07-qualification-receipt.json` | the promoted qualification receipt |
| `08-exit-report.md` | this report |
