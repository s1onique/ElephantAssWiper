# 02 — Evidence authority (W1, closes F01 and F02)

## The correction

`EvidenceState` now begins with `esUnobserved`:

```nim
EvidenceState* = enum
  esUnobserved      ## The safe default. The evidence was never collected.
  esObserved
  esMissing
  esUnsupported
  esUnavailable
  esConflicting
  esUnknown         ## Sought, but not determinable.
  esInvalid         ## The payload did not have the expected structure.
```

The default is now the safe one. A zero-initialised observation is
**unobserved**, never an observed negative.

### Every constructor and consumer was audited

| Site                                 | Correction                                                        |
| ------------------------------------ | ----------------------------------------------------------------- |
| `Observed`, `ObservedBool`, `ObservedInt` | The default state is `esUnobserved`.                           |
| `isKnown`                            | Unchanged: only `esObserved` is known. The change is in the default. |
| `cnpg.clusterObservationFrom`        | Every field that the adapter does not populate is `esMissing`, never `esObserved`. |
| `cnpg.instanceObservationFrom`       | `fenced` is now an observed fact derived from the fencing evidence, not a hard-coded `false`. |
| `fixtures.loadFixture`               | A missing or empty file is `esUnavailable`, never an empty list.   |
| `kubernetes.evidenceState`           | A new mapping from a collection outcome to the typed authority.     |
| `assessment.assess`                  | A failed collection makes the topology evidence incomplete.        |

### Typed collection outcomes

```nim
ResourceCollection* = object
  resource*: string
  state*: EvidenceState
  items*: int
  detail*: string
```

The outcome of every collection is preserved through acquisition,
normalization, assessment and rendering. An unavailable collection is never
an observed empty collection.

## The completeness contract

The single `evidenceComplete` flag was replaced by four dimensions:

| Dimension                    | True in M0? | Meaning                                        |
| ---------------------------- | ----------- | ---------------------------------------------- |
| `topologyEvidenceComplete`   | sometimes   | The Kubernetes evidence was completely collected. |
| `replicationEvidenceComplete`| **never**   | M0 collects no PostgreSQL telemetry.           |
| `archiveEvidenceComplete`    | **never**   | M0 collects no archive telemetry.              |
| `observationComplete`        | **never**   | The overall health cannot be asserted in M0.   |

The healthy verdict requires `observationComplete`, so the healthy verdict
is unreachable in M0. That is the correct behaviour, not a defect.

## Regression witnesses

| Witness | Behaviour                                                |
| ------- | -------------------------------------------------------- |
| C01     | The default evidence state is unobserved.                 |
| C02     | The default boolean is not an observed negative.          |
| C03     | A missing fixture file is not an empty collection.       |
| C04     | A forbidden supporting collection remains unavailable.    |
| C05     | A malformed collection shape cannot become observed.      |
| C21     | Missing telemetry prevents the overall completeness.      |

## The schema change

The observation schema was bumped from `eaw.observation/v1` to
`eaw.observation/v2`. The new completeness dimensions are an incompatible
change, so the bump is required. The contract test asserts the new fields.
