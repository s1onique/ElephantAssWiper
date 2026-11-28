# Architecture

## The shape

EAW uses a functional core with an imperative shell.

```
                +---------------------------+
   kubectl -->  |  adapters/kubernetes.nim  |  bounded subprocess
   fixtures --> |  adapters/fixtures.nim    |  offline documents
                |  adapters/cnpg.nim        |  CNPG mapping
                +-------------+-------------+
                              |
                              v
                +---------------------------+
                |  domain/observation.nim    |  explicit evidence states
                |  domain/identity.nim       |  opaque, stable identity
                |  domain/lifecycle.nim      |  conservative classification
                |  domain/assessment.nim     |  deterministic verdict
                +-------------+-------------+
                              |
                              v
                +---------------------------+
                |  engine/inspect.nim        |  orchestration
                |  cli.nim                   |  parsing and rendering
                +---------------------------+
```

The dependency direction never reverses. The domain does not know that
Kubernetes exists.

## The functional core

The domain modules under `src/eaw/domain/` are pure:

* they do not import an adapter;
* they do not read a file;
* they do not query a clock;
* they do not access the network;
* they are deterministic: the same input always produces the same output.

Timestamps and observations are **inputs**. A caller supplies the
observation timestamp; the domain never asks what time it is.

### Evidence states

Every observable fact carries an explicit state.

| State            | Meaning                                                  |
| ---------------- | -------------------------------------------------------- |
| `esObserved`     | The evidence was collected and understood.                |
| `esMissing`      | The evidence was authoritatively absent.                   |
| `esUnsupported`  | The evidence does not exist in the deployed contract.      |
| `esUnavailable`  | The evidence could not be collected.                       |
| `esConflicting`  | Two sources disagree about the same fact.                 |

The distinction between `esMissing`, `esUnsupported` and `esUnavailable`
matters operationally. A missing PVC is a fact about the cluster. An
unavailable PVC collection is a fact about the observer.

### Identity

A CNPG instance name is **not** an identity. `domain/identity.nim` captures,
where available:

* the Kubernetes context and cluster identity;
* the namespace and the CNPG Cluster UID;
* the Cluster generation and resource version;
* the Pod UID and resource version;
* the instance name and the CNPG ownership evidence;
* the associated PVC identities and UIDs;
* the observation timestamp and the source provenance.

Kubernetes resource versions are treated as **opaque strings**. They are
never parsed as integers and never interpreted as timestamps.

### Lifecycle classification

`domain/lifecycle.nim` maps the operator-reported phase and the observed
instance state onto a lifecycle. The rules are conservative:

* hibernation overrides the reported phase;
* an unrecognised operator phase yields `clUnknown`;
* a missing primary identity yields `clUnknown`;
* conflicting role evidence yields `clUnknown`;
* a pod whose owner reference does not match the observed Cluster UID
  yields `clUnknown`;
* two observations of the same instance name yield `clUnknown`.

The current primary and the target primary are tracked **separately**, so
neither is lost. An instance that is the target primary keeps the
`TARGET_PRIMARY` role even while a different instance is still the current
primary.

### Assessment

`domain/assessment.nim` derives the verdict. The topology health, the
replication health and the archive health are three separate readings.

M0 collects no PostgreSQL-level telemetry, so the replication and archive
health are always `unknown` unless the operator itself reported a
replication problem, for example a diverged instance, which CNPG 1.31+
reports natively. A healthy topology is therefore never reported as a
healthy overall status.

## The imperative shell

### The Kubernetes adapter

`adapters/kubernetes.nim` shells out to `kubectl` with `--request-timeout`.
This is a deliberate bootstrap decision, not a permanent architectural
dependency.

* The subprocess is launched from an **argument vector**. Externally
  supplied values are never interpolated into a command string (ENG-13).
* Every subprocess has a **deadline**, a **bounded output capture** and
  **child cleanup**. The request timeout alone does not bound the lifetime
  of the child process, so the adapter terminates and then kills a child
  that outlives the deadline.
* The output is drained by a dedicated thread, so a chatty child can never
  block the parent.

The collection outcomes are distinct and are never collapsed:

| Outcome           | Meaning                     |
| ----------------- | --------------------------- |
| Resource observed | Successful collection       |
| Resource absent   | Authoritative absence       |
| Permission denied | Evidence unavailable        |
| API unavailable   | Transport failure           |
| Invalid JSON      | Protocol or adapter failure |
| Unsupported API   | Compatibility limitation    |
| Deadline exceeded | Incomplete observation      |

### The CNPG mapping

`adapters/cnpg.nim` translates raw Kubernetes JSON into the domain
observations. It reads the operator's documented contract: the Cluster
`status.phase`, `status.currentPrimary`, `status.targetPrimary`,
`status.divergedInstances`, the `cnpg.io/instanceRole` label, the
`cnpg.io/hibernation` annotation, the `cnpg.io/fencedInstances` annotation
and the Pod owner references.

It does not assume any CNPG internal that has not been verified against the
deployed operator version.

### The fixture adapter

`adapters/fixtures.nim` reads the same JSON documents from a directory. The
fixtures are pushed through the **identical** production assessment path, so
an offline qualification is meaningful rather than decorative.

## The CLI

`cli.nim` parses arguments, invokes an adapter, and renders the result. It
contains no domain logic. The JSON output is written to stdout and the
diagnostics to stderr. The JSON output carries a `schema_version` and
contains no ANSI escape sequences, no emoji and no credentials.

## What M0 deliberately does not have

* No SQLite and no persistence layer.
* No long-running reconciliation service.
* No mutation backend and no executor of any kind.
* No direct PostgreSQL connection and no SQL credentials.
* No generic arbitrary-command execution interface.

These are not omissions. They are the decisions that keep the M0 result
verifiable.

## The qualification gate

`tools/gates.nim` is a small Nim implementation of the repository
invariants. It checks the source-length limit, the presence of every
mandatory witness, the absence of a forbidden runtime and the presence of
the upstream `LICENSE`.

The gate is itself tested: `tests/contract/gates_test.nim` presents a
deliberately oversized source file and a deliberately missing witness, and
asserts that the gate rejects both.
