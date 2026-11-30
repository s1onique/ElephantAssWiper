# Amendment C — the identity and the diagnostic authority

## The shared collection finalization

The offline fixture path and the HTTP path now feed the SAME
finalization: `src/eaw/adapters/telemetry_finalize.nim :: finalizeCollection`.

| Capability | Fixture | HTTP |
| --- | --- | --- |
| Parse the instance samples | yes | yes |
| Normalize the instance metrics | yes | yes |
| Reconcile the source and the topology identities | yes | yes |
| Resolve the sender relationships | yes | yes |
| Resolve the managed slot consumers | yes | yes |
| Apply the observed cluster configuration | yes | yes |
| Establish the acquisition identity interval | yes | yes |
| Pure diagnostic assessment | yes | yes |

The predecessor finalized the fixture path with the sender
reconciliation and the slot consumer resolution, and finalized the HTTP
path with neither, so the operational path reported less than the fixture
path.

## The structured endpoint identity

The endpoint configuration is STRUCTURED data. Every endpoint names the
instance it belongs to, and the binding establishes the Pod identity of
that instance against the observed topology.

| Endpoint form | Before | After |
| --- | --- | --- |
| `http://elephant-1:9187/metrics` | inferred from the host | bound by the declaration |
| `http://127.0.0.1:9187/metrics` | NO match | bound by the declaration |
| `http://<pod-address>:9187/metrics` (address REDACTED) | NO match | bound by the declaration |
| A fully qualified Pod DNS name | NO match | bound by the declaration |
| A Kubernetes Service endpoint | attributed to one Pod | bound by the declaration |

The predecessor derived the instance name from the FIRST COMPONENT of
the host part of the URL. That was a hostname heuristic, and it
established no identity at all.

An endpoint that is only DECLARED produces PROVISIONAL evidence. It
never establishes an authoritative replica identity.

## The positive ownership

The ownership is a BOOLEAN observation, and the boolean VALUE carries the
authority. An observed ownership of FALSE is an observed result, and it
never establishes the ownership of the Pod.

The coverage is a SET comparison over the UNIQUE Pod UIDs of the
authoritative instances, and not a count of the bound instances. Repeated
telemetry for one Pod can therefore no longer conceal the absence of
another Pod.

## The acquisition identity interval

The acquisition reads the topology, collects the exposition, and reads the
topology AGAIN. The two observations bound the acquisition.

* A Pod REPLACEMENT during the acquisition is detected: the same instance
  name carries a DIFFERENT Pod UID in the two observations.
* A PRIMARY TRANSITION during the acquisition is detected: the current
  primary differs in the two observations.

The collection that describes such an intermediate state is INCOMPLETE,
because it was never observed as a whole.

## The diagnostic authority

| Area | Correction |
| --- | --- |
| Recoverability | Consumes the IDENTITY FILTERED collection. A foreign instance, an unbound instance and an unanswered exporter carry no recoverability authority. |
| Archive backend | Derived from the OBSERVED CNPG Cluster specification, through the domain rule `parseArchiveBackendName`. The fixture path and the operational path use the SAME rule. |
| Storage | A missing WAL share operand sets the storage completeness to FALSE. The assessment can no longer report missing storage evidence and healthy storage at the same time. |
| Logical slots | PRESERVED as a retention. A logical slot retains WAL, and the finding reports it. It is NEVER attributed to a CNPG standby. |
| Managed slots | The prefix is the OBSERVED prefix, read from `spec.replicationSlots.highAvailability.slotPrefix`. A slot that does not carry it is not a managed slot. |
| Retention conditions | Typed and counted PER INSTANCE. The cluster global counters never decide the condition of one instance. |
| Retention naming | `MULTIPLE_RETENTION_CAUSES` is renamed `MULTIPLE_RETENTION_CONDITIONS`. The evidence establishes that more than one condition holds; it does not establish which condition CAUSED the accumulation. |
| Numeric conversion | A fractional value, a negative value and a value that does not fit into an unsigned 64-bit integer are rejected BEFORE the conversion. A conflicting duplicate series stays conflicting. |
| Exporter errors | An exporter error never establishes complete evidence: the instance is excluded from the authoritative collection. |
| Archive progress | The historical failure counter is INFORMATIONAL. The CURRENT evidence of a failure is the time since the last failed archival. The counter increments the ARCHIVE counter, never the slot counter. |
| Lagging set | An instance enters the lagging set when the replay TIME, the FLUSH TIME or the BYTE DISTANCE exceeds its threshold. |
| Policy | The thresholds are exposed as the `DiagnosticPolicy` of the assessment, and the configuration is read from the policy rather than from a constant inside the logic. |

## The lease freshness

The RFC3339 parser accepts the FRACTIONAL SECOND form that the
Kubernetes timestamps carry, and the live collection passes the
observation time into the normalization, so the Lease freshness is
EVALUATED against the moment of the observation.

The live timestamp now carries the fractional second part as well, so
that the two are interpreted in the same way.

## The witness semantics

The witnesses that the review found to be unchanged were requalified
against the PRODUCTION paths:

| Witness | Before | After |
| --- | --- | --- |
| M106 | the supervisor timeout was claimed, the implementation was unchanged | the process qualification still exercises the bounded supervisor, and the receipt records the ACTUAL outcomes of the executable runs |
| M107 | the forced closure versus the observed EOF | the same production behaviour, and the receipt records the observed outcomes |
| M124 | the receipt recorded the OPPOSITE of the requested correction | the logical slot IS reported as a retention and is NEVER attributed to a standby |
| M131 | the receipt concerned the configuration parsing | the receipt concerns the TOTAL DEADLINE, the STREAMING BOUND, the redirect prohibition and the TLS contract, measured on the SERVER side |
| M133 | a static identity test | a REAL before and after observation, with a replaced Pod |
| M134 | the receipt described another Cluster UID | a REAL before and after observation, with a moved primary |
| M144 | a direct adapter invocation | the PRODUCTION EXECUTABLE is invoked with the documented command |
| CI03 | a minimal receipt | the receipt MUTATION controls, applied to a receipt that the gate ACCEPTS |
| CI04 | a failed platform result | the aggregate RECONCILIATION of a receipt of a remote producer |
| CI06 | the committed evidence | unchanged, and it still holds |

The M144 witness executes:

```
bin/eaw inspect elephant
  --fixture tests/fixtures/healthy
  --metrics-config <CONTROLLED_ENDPOINT_CONFIG>
  --output json
```

and it verifies, INDEPENDENTLY of the output document, that the local
HTTP server received the request, that the CLI output is ONE parseable
JSON document, that the reported metrics came from THAT request, that an
unbound endpoint produces provisional evidence only, and that the exit
status agrees with the evidence disposition.
