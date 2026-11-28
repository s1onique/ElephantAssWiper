# 03 — Resource identity (W3, closes F03, F14 and R08)

## The storage identity authority

The predecessor associated a PVC with an instance through its
`cnpg.io/instanceName` LABEL. A label is a candidate selector, not an
association: a foreign or orphaned PVC that carried a matching label was
accepted as the authoritative storage of the instance (R08).

The Pod volume-claim reference is now the ONLY storage authority:

```json
"spec": { "volumes": [ { "persistentVolumeClaim": { "claimName": "elephant-1" } } ] }
```

| Rule                                                              | Witness |
| ----------------------------------------------------------------- | ------- |
| A PVC is associated only when the Pod mounts it                    | C29     |
| A foreign or orphaned PVC is never associated                     | C29     |
| A claim that the Pod references but that was not observed is recorded as missing evidence, never as an absent resource | C29 |

## The ownership contract

The controlling owner reference is the ownership authority. The predecessor
checked the UID and an optional kind, but not the API group and not the
controller relationship, although its documentation claimed to do so (R08).

| Rule                                                        | Witness |
| ------------------------------------------------------------ | ------- |
| The owner UID must match the observed Cluster UID            | C30     |
| The owner kind must be `Cluster`                             | C30     |
| The owner API group must be the CNPG group                    | C30     |
| The owner reference must be the CONTROLLING one              | C30     |

## Contradictory candidates are retained

A Pod in the namespace that the Cluster does not own is a CONTRADICTORY
candidate. The predecessor silently discarded it, and the resulting count
mismatch was then read as an active scale operation (R08).

The foreign Pods are now recorded in `foreignPods` and `foreignPodOwners`.
They produce a finding, they make the topology evidence incomplete, and
they make the topology UNKNOWN. The instance count of a topology with a
foreign Pod is not trustworthy.

## A cardinality mismatch is not an operation

These are three different facts:

1. The foreign Pod is not owned by the Cluster.
2. The Cluster has fewer instances than desired.
3. The operator is actively scaling the Cluster.

The first two do not establish the third. The predecessor converted the
count mismatch into a definitive `SCALING` reading (R08).

The classification now requires the operator's own phase to establish an
active scale operation, and a count mismatch without such a phase yields
`UNKNOWN`. The `scaling` fixture therefore reports the documented
`Creating a new replica` phase, and the `ownership-mismatch` fixture now
expects `UNKNOWN` instead of `SCALING`.
