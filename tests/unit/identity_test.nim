## Resource identity and lifecycle authority witnesses for Elephant Ass Wiper.
##
## These witnesses qualify the production association and classification
## rules: the Pod volume-claim reference, the CNPG ownership contract, the
## primary Lease reconciliation, the bootstrap Job terminality and the
## consumption of every evidence flag (R08, R09).

import std/json

import ../../src/eaw/domain/identity
import ../../src/eaw/domain/observation
import ../../src/eaw/domain/lifecycle
import ../../src/eaw/domain/normalization
import ../../src/eaw/domain/mapping
import ../support/harness
import ../support/factories

proc foreignPvc(): JsonNode =
  ## A PVC that carries a matching instance label but is mounted by no Pod.
  parseJson("""
    {"apiVersion":"v1","kind":"PersistentVolumeClaim",
     "metadata":{"name":"orphan-claim","namespace":"database",
       "uid":"uid-pvc-orphan","resourceVersion":"3000","generation":1,
       "labels":{"cnpg.io/cluster":"elephant",
                 "cnpg.io/instanceName":"elephant-1",
                 "cnpg.io/pvcRole":"PG_DATA"}},
     "spec":{"volumeName":"pv-orphan"},
     "status":{"phase":"Bound"}}
    """)

proc runIdentityWitnesses*(): int =
  ## Executes the identity and lifecycle authority witnesses.
  let harness = newHarness("unit")

  # C29 the Pod volume-claim reference is the storage authority.
  #
  # A foreign or orphaned PVC with a matching instance label is NOT
  # accepted as the storage of the instance (R08).
  harness.setCase("pvc-identity-by-volume-reference")
  var resources: CollectedResources
  resources.clusters.add(parseJson("""
    {"apiVersion":"postgresql.cnpg.io/v1","kind":"Cluster",
     "metadata":{"name":"elephant","namespace":"database",
       "uid":"uid-cluster-elephant","resourceVersion":"1000","generation":1},
     "spec":{"instances":1},
     "status":{"phase":"Cluster in healthy state","currentPrimary":"elephant-1",
       "instances":1,"readyInstances":1}}
    """))
  resources.pods.add(parseJson("""
    {"apiVersion":"v1","kind":"Pod",
     "metadata":{"name":"elephant-1","namespace":"database",
       "uid":"uid-pod-1","resourceVersion":"2000","generation":1,
       "labels":{"cnpg.io/cluster":"elephant",
                 "cnpg.io/instanceName":"elephant-1",
                 "cnpg.io/instanceRole":"primary"},
       "ownerReferences":[{"apiVersion":"postgresql.cnpg.io/v1",
         "kind":"Cluster","name":"elephant","uid":"uid-cluster-elephant",
         "controller":true}]},
     "spec":{"nodeName":"node-1","volumes":[{"name":"pgdata",
       "persistentVolumeClaim":{"claimName":"elephant-1"}}]},
     "status":{"phase":"Running","conditions":[{"type":"Ready","status":"True"}]}}
    """))
  resources.pvcs.add(parseJson("""
    {"apiVersion":"v1","kind":"PersistentVolumeClaim",
     "metadata":{"name":"elephant-1","namespace":"database",
       "uid":"uid-pvc-1","resourceVersion":"3000","generation":1,
       "labels":{"cnpg.io/cluster":"elephant",
                 "cnpg.io/instanceName":"elephant-1",
                 "cnpg.io/pvcRole":"PG_DATA"}},
     "spec":{"volumeName":"pv-elephant-1"},"status":{"phase":"Bound"}}
    """))
  resources.pvcs.add(foreignPvc())
  var target: ObservationTarget
  target.allNamespaces = true
  let normalized = normalizeObservation(resources, target)
  harness.checkEqual("C29", "the normalization yields the cluster",
    normalized.len, 1)
  if normalized.len == 1:
    let storage = normalized[0].instances[0].storage
    harness.checkEqual("C29", "only the mounted claim is associated",
      storage.len, 1)
    harness.check("C29", "the mounted claim is the associated one",
      storage.len == 1 and storage[0].pvcRef.name == "elephant-1",
      "got " & (if storage.len > 0: storage[0].pvcRef.name else: "none"))
    var foreignAccepted = false
    for entry in storage:
      if entry.pvcRef.name == "orphan-claim":
        foreignAccepted = true
    harness.check("C29", "an unreferenced foreign claim is not accepted",
      not foreignAccepted, "the orphan claim was accepted")

  # C30 the ownership contract requires the controlling owner reference.
  #
  # An owner reference with the right UID but the wrong API group or that
  # is not the controller is not ownership (R08).
  harness.setCase("ownership-contract")
  let cluster = parseJson("""
    {"apiVersion":"postgresql.cnpg.io/v1","kind":"Cluster",
     "metadata":{"name":"elephant","namespace":"database",
       "uid":"uid-cluster-elephant","resourceVersion":"1000","generation":1},
     "spec":{"instances":1},
     "status":{"phase":"Cluster in healthy state","currentPrimary":"elephant-1"}}
    """).clusterObservationFrom()
  let wrongGroup = parseJson("""
    {"apiVersion":"v1","kind":"Pod",
     "metadata":{"name":"x","namespace":"database",
       "ownerReferences":[{"apiVersion":"apps/v1","kind":"Cluster",
         "name":"elephant","uid":"uid-cluster-elephant","controller":true}]}}
    """)
  harness.check("C30", "an owner reference of another API group is not ownership",
    not ownsCluster(wrongGroup, cluster))
  let notController = parseJson("""
    {"apiVersion":"v1","kind":"Pod",
     "metadata":{"name":"x","namespace":"database",
       "ownerReferences":[{"apiVersion":"postgresql.cnpg.io/v1",
         "kind":"Cluster","name":"elephant","uid":"uid-cluster-elephant"}]}}
    """)
  harness.check("C30", "a non-controlling owner reference is not ownership",
    not ownsCluster(notController, cluster))
  let wrongKind = parseJson("""
    {"apiVersion":"v1","kind":"Pod",
     "metadata":{"name":"x","namespace":"database",
       "ownerReferences":[{"apiVersion":"postgresql.cnpg.io/v1",
         "kind":"Deployment","name":"elephant",
         "uid":"uid-cluster-elephant","controller":true}]}}
    """)
  harness.check("C30", "an owner reference of another kind is not ownership",
    not ownsCluster(wrongKind, cluster))
  let correct = parseJson("""
    {"apiVersion":"v1","kind":"Pod",
     "metadata":{"name":"x","namespace":"database",
       "ownerReferences":[{"apiVersion":"postgresql.cnpg.io/v1",
         "kind":"Cluster","name":"elephant","uid":"uid-cluster-elephant",
         "controller":true}]}}
    """)
  harness.check("C30", "the controlling CNPG owner reference is ownership",
    ownsCluster(correct, cluster))

  # C31 a cardinality mismatch is not an active scale operation.
  harness.setCase("cardinality-is-not-an-operation")
  let mismatch = makeCluster(@[
    makeInstance("elephant-1", role = "primary", nodeName = "node-1")],
    phase = PhasesHealthy, currentPrimary = "elephant-1", desired = 3)
  harness.check("C31", "a cardinality mismatch is not a scale operation",
    $classifyLifecycle(mismatch) != "SCALING",
    "got " & $classifyLifecycle(mismatch))
  harness.check("C31", "a cardinality mismatch never yields a healthy topology",
    $classifyLifecycle(mismatch) != "HEALTHY",
    "got " & $classifyLifecycle(mismatch))

  # C32 the primary Lease is reconciled with the observed primary.
  #
  # A Lease holder that names another instance contradicts the observed
  # primary. The topology is then unknown, never healthy (R09).
  harness.setCase("lease-primary-reconciliation")
  var conflicting = makeCluster(@[
    makeInstance("elephant-1", role = "primary", nodeName = "node-1")],
    currentPrimary = "elephant-1", desired = 1)
  conflicting.lease = LeaseObservation(present: ObservedBool(state: esObserved,
    value: true), name: "elephant",
    holder: Observed(state: esObserved, value: "elephant-9"),
    duplicateCandidates: 1)
  harness.checkEqual("C32", "a conflicting lease holder yields UNKNOWN",
    $classifyLifecycle(conflicting), "UNKNOWN")

  # C33 a retrying bootstrap Job is still active.
  harness.setCase("retrying-bootstrap-job")
  let retrying = parseJson("""
    {"apiVersion":"batch/v1","kind":"Job",
     "metadata":{"name":"elephant-2-initdb","namespace":"database"},
     "status":{"failed":1,"active":1,"succeeded":0,
       "conditions":[{"type":"Failed","status":"False"}]}}
    """)
  harness.check("C33", "a retrying bootstrap Job is still active",
    bootstrapJobActive(retrying), "the retrying Job was read as inactive")
  let terminallyFailed = parseJson("""
    {"apiVersion":"batch/v1","kind":"Job",
     "metadata":{"name":"elephant-2-initdb","namespace":"database"},
     "status":{"failed":1,"active":0,"succeeded":0,
       "conditions":[{"type":"Failed","status":"True"}]}}
    """)
  harness.check("C33", "a terminally failed bootstrap Job is not active",
    not bootstrapJobActive(terminallyFailed))
  let completed = parseJson("""
    {"apiVersion":"batch/v1","kind":"Job",
     "metadata":{"name":"elephant-2-initdb","namespace":"database"},
     "status":{"failed":0,"active":0,"succeeded":1,
       "conditions":[{"type":"Complete","status":"True"}]}}
    """)
  harness.check("C33", "a completed bootstrap Job is not active",
    not bootstrapJobActive(completed))

  # C34 an unknown bootstrap state is consumed by the classification.
  harness.setCase("unknown-bootstrap-state")
  var unknownBootstrap = makeCluster(@[
    makeInstance("elephant-1", role = "primary", nodeName = "node-1")],
    currentPrimary = "elephant-1", desired = 1)
  unknownBootstrap.instances[0].bootstrapEvidence = Evidence(state: esUnknown,
    detail: "the bootstrap state could not be determined")
  unknownBootstrap.instances[0].bootstrapContainerState = Observed(
    state: esUnknown, detail: "the bootstrap state could not be determined")
  harness.checkEqual("C34", "an unknown bootstrap state yields UNKNOWN",
    $classifyLifecycle(unknownBootstrap), "UNKNOWN")

  let failures = harness.report()
  if failures > 0:
    return 1
  return 0
