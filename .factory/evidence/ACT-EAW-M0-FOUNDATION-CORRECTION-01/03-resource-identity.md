# 03 — Resource identity (W2, closes F03)

## The correction

The duplicated resource-joining code in `cli.nim` and `fixtures.nim` was
removed. There is now exactly one production association path:

```nim
proc normalizeObservation*(resources: CollectedResources,
                           target: ObservationTarget): seq[ClusterObservation]
```

in `src/eaw/domain/normalization.nim`. Both adapters feed it.

The CNPG JSON mapping was moved from `src/eaw/adapters/cnpg.nim` to
`src/eaw/domain/mapping.nim`, because it is a pure transformation of data
and the normalization module must not depend on an adapter.

## Namespace authority

| CLI arguments | Required behaviour                     | Implemented                       |
| ------------- | -------------------------------------- | --------------------------------- |
| `-A`          | Consistent all-namespace scope          | `scopeArgs` yields `--all-namespaces` for **every** collection. |
| `-n database` | Consistent explicit namespace scope      | `scopeArgs` yields `--namespace database` for every collection. |
| Neither       | The selected context namespace          | `scopeArgs` yields nothing; kubectl resolves the context namespace. |
| Both `-A` and `-n` | Reject ambiguous arguments          | Implemented in the argument parser. |

The supporting collections now use the identical scope as the cluster
collection. Previously `listClusters` added `--all-namespaces` while
`listNamespaced` did not, so `-A` produced a cluster list that spanned every
namespace and a Pod list that spanned only the context namespace.

## Identity rules

A label is a candidate selector, never ownership authority:

* A Pod belongs to a Cluster only when its **controlling owner reference**
  carries the Cluster UID.
* A PVC belongs to an instance through its **namespace** and the
  `cnpg.io/instanceName` label.
* A bootstrap Job belongs to a Cluster through its owner reference.
* A Lease belongs to a Cluster through its owner reference.

The namespace and the Cluster UID therefore both participate in the
association. Two clusters that share a name in different namespaces no
longer resolve to the same identity.

## The mandatory multi-namespace fixture

`tests/fixtures/namespace-isolation/` holds two CNPG Clusters with the
**same name** (`postgres`), the **same instance names** (`postgres-1`,
`postgres-2`), **different namespaces** (`production`, `testing`) and
**different UIDs**.

| Resource | production | testing | Crosses the boundary? |
| -------- | ---------- | ------- | --------------------- |
| Cluster  | `uid-cluster-production` | `uid-cluster-testing` | no |
| Pods     | `postgres-1`, `postgres-2` | `postgres-1`, `postgres-2` | no |
| PVCs     | 2 | 2 | no |
| Leases   | 1 | 1 | no |

## Regression witnesses

| Witness | Behaviour                                                      |
| ------- | -------------------------------------------------------------- |
| C06     | Same-name clusters in different namespaces remain isolated.     |
| C07     | The all-namespace flag applies to every collection.             |
| C08     | An explicit namespace prevents scope expansion.                 |
| C13     | An active bootstrap Job does not become an instance Pod.        |
| C24     | The live and the fixture path use identical production logic.   |

## A consequence that changed a fixture expectation

The `ownership-mismatch` fixture used to expect `UNKNOWN` with two
instances. Under the corrected ownership rule the foreign Pod is not
associated with the Cluster, so the Cluster shows one instance of three
desired. The correct classification is `SCALING` — a transition, not an
ownership contradiction. The expectation was corrected, not the rule.
