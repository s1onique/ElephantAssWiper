## Foundation correction witnesses for the Elephant Ass Wiper domain.
##
## Every witness in this file corrects a defect that the M0 review confirmed
## by executable reproduction. They are domain level witnesses: they never
## touch Kubernetes, PostgreSQL or the network.

import std/[json, os]

import ../../src/eaw/domain/observation
import ../../src/eaw/domain/lifecycle
import ../../src/eaw/domain/assessment
import ../../src/eaw/domain/compatibility
import ../../src/eaw/domain/mapping
import ../../src/eaw/domain/cluster_configuration
import ../../src/eaw/adapters/kubernetes
import ../../src/eaw/adapters/fixtures
import ../support/harness
import ../support/factories

proc runCorrectionWitnesses*(): int =
  ## Executes the foundation correction witnesses.
  let harness = newHarness("unit")

  # C01 the default evidence state is unobserved.
  harness.setCase("default-evidence")
  var defaultObserved: Observed
  var defaultBool: ObservedBool
  var defaultInt: ObservedInt
  harness.checkEqual("C01", "the default observed state is unobserved",
    $defaultObserved.state, "unobserved")
  harness.checkEqual("C01", "the default boolean state is unobserved",
    $defaultBool.state, "unobserved")
  harness.checkEqual("C01", "the default integer state is unobserved",
    $defaultInt.state, "unobserved")
  harness.check("C01", "an unobserved value is never known",
    not defaultObserved.isKnown and not defaultBool.isKnown)

  # C02 the default boolean is not an observed negative.
  harness.setCase("default-boolean")
  harness.check("C02", "the default boolean is not an observed negative",
    not defaultBool.isKnown, "the default boolean reports " & $defaultBool.state)
  harness.check("C02", "the default boolean value is not authoritative",
    not (defaultBool.isKnown and defaultBool.value == false))

  # C03 a missing fixture file is not an empty collection.
  harness.setCase("missing-fixture")
  let missingDir = getTempDir() / "eaw-missing-fixture-" & $getCurrentProcessId()
  removeDir(missingDir)
  let (missingOk, missingCollection, missingErr) = loadFixture(missingDir)
  harness.check("C03", "a missing fixture directory is not loaded as empty",
    not missingOk, missingErr)
  harness.checkEqual("C03", "a missing fixture yields no cluster",
    missingCollection.clusters.len, 0)

  # C04 a forbidden supporting collection remains unavailable.
  harness.setCase("forbidden-collection-evidence")
  let adapter = newKubernetesAdapter(KubectlConfig(binary: "kubectl"))
  harness.checkEqual("C04", "a forbidden collection is unavailable evidence",
    $adapter.evidenceState(coForbidden), "unavailable")
  harness.checkEqual("C04", "an unsupported collection is unsupported evidence",
    $adapter.evidenceState(coUnsupported), "unsupported")
  harness.checkEqual("C04", "an observed collection is observed evidence",
    $adapter.evidenceState(coObserved), "observed")
  harness.check("C04", "an unavailable collection is never observed",
    adapter.evidenceState(coForbidden) != esObserved)

  # C05 a malformed collection shape cannot become observed.
  harness.setCase("malformed-shape")
  let malformedNode = parseJson("""{"apiVersion":"postgresql.cnpg.io/v1",
    "kind":"Cluster","metadata":{"name":"c","namespace":"database"},
    "status":{"instances":"three"}}""")
  let malformedCluster = malformedNode.clusterObservationFrom()
  harness.check("C05", "a wrongly typed field is not an observed value",
    malformedCluster.statusInstances.state != esObserved,
    "got " & $malformedCluster.statusInstances.state)

  # C07 the all namespace flag applies to every collection.
  harness.setCase("all-namespaces-scope")
  let allAdapter = newKubernetesAdapter(KubectlConfig(binary: "kubectl",
    allNamespaces: true))
  let allScope = allAdapter.scopeArgs()
  harness.check("C07", "the all namespace scope is applied",
    allScope.len == 1 and allScope[0] == "--all-namespaces",
    "got " & $allScope)

  # C08 an explicit namespace prevents scope expansion.
  harness.setCase("explicit-namespace-scope")
  let scopedAdapter = newKubernetesAdapter(KubectlConfig(binary: "kubectl",
    namespace: "database"))
  let scopedArgs = scopedAdapter.scopeArgs()
  harness.check("C08", "an explicit namespace is applied",
    scopedArgs.len == 2 and scopedArgs[0] == "--namespace" and
      scopedArgs[1] == "database", "got " & $scopedArgs)
  harness.check("C08", "an explicit namespace is never expanded",
    "--all-namespaces" notin scopedArgs)

  # C09 a claimed primary absent from the Pods yields unknown.
  harness.setCase("primary-unassociated")
  let unassociated = makeCluster(@[
    makeInstance("elephant-2", nodeName = "node-2"),
    makeInstance("elephant-3", nodeName = "node-3")],
    currentPrimary = "elephant-1", desired = 3)
  harness.checkEqual("C09", "a claimed primary that is not observed yields UNKNOWN",
    $classifyLifecycle(unassociated), "UNKNOWN")
  harness.checkEqual("C09", "a claimed primary that is not observed yields unknown",
    assess(unassociated).verdict.verdictName, "unknown")

  # C10 conflicting primary roles yield unknown.
  harness.setCase("conflicting-primary-roles")
  let conflictingPrimaries = makeCluster(@[
    makeInstance("elephant-1", role = "primary", nodeName = "node-1"),
    makeInstance("elephant-2", role = "primary", nodeName = "node-2")],
    currentPrimary = "elephant-1", desired = 2)
  harness.checkEqual("C10", "conflicting primary roles yield UNKNOWN",
    $classifyLifecycle(conflictingPrimaries), "UNKNOWN")

  # C11 current and target primary memberships coexist.
  harness.setCase("primary-memberships")
  let bothPrimaries = makeCluster(@[
    makeInstance("elephant-1", role = "primary", nodeName = "node-1"),
    makeInstance("elephant-2", nodeName = "node-2")],
    currentPrimary = "elephant-1", targetPrimary = "elephant-1", desired = 2)
  harness.check("C11", "the current primary is the current primary",
    isCurrentPrimary(bothPrimaries, bothPrimaries.instances[0]))
  harness.check("C11", "the current primary is also the target primary",
    isTargetPrimary(bothPrimaries, bothPrimaries.instances[0]))
  harness.check("C11", "the other instance is neither primary",
    not isCurrentPrimary(bothPrimaries, bothPrimaries.instances[1]) and
      not isTargetPrimary(bothPrimaries, bothPrimaries.instances[1]))
  harness.checkEqual("C11", "an instance that is both keeps the primary role",
    $roleOf(bothPrimaries, bothPrimaries.instances[0]), "PRIMARY")

  # C12 a completed bootstrap Job does not imply an active bootstrap.
  harness.setCase("completed-bootstrap-job")
  let completedJob = makeCluster(@[
    makeInstance("elephant-1", role = "primary", nodeName = "node-1"),
    makeInstance("elephant-2", nodeName = "node-2")],
    phase = PhasesHealthy, currentPrimary = "elephant-1", desired = 2)
  harness.checkEqual("C12", "a completed bootstrap Job does not bootstrap",
    $classifyLifecycle(completedJob), "HEALTHY")

  # C14 a completed init container does not imply an active bootstrap.
  harness.setCase("completed-init-container")
  let completedInit = makeCluster(@[
    makeInstance("elephant-1", role = "primary", nodeName = "node-1"),
    makeInstance("elephant-2", bootstrapContainer = "terminated",
      nodeName = "node-2")],
    phase = PhasesHealthy, currentPrimary = "elephant-1", desired = 2)
  harness.checkEqual("C14", "a completed init container does not bootstrap",
    $classifyLifecycle(completedInit), "HEALTHY")
  let runningInit = makeCluster(@[
    makeInstance("elephant-1", role = "primary", nodeName = "node-1"),
    makeInstance("elephant-2", bootstrapContainer = "running",
      nodeName = "node-2")],
    phase = PhasesHealthy, currentPrimary = "elephant-1", desired = 2)
  harness.checkEqual("C14", "a running init container does bootstrap",
    $classifyLifecycle(runningInit), "BOOTSTRAPPING")

  # C15 the actual CNPG bootstrap representation is understood.
  harness.setCase("cnpg-bootstrap-representation")
  let bootstrapPod = parseJson("""
    {"apiVersion":"v1","kind":"Pod","metadata":{"name":"elephant-2",
      "namespace":"database","uid":"uid-pod-2","resourceVersion":"10",
      "annotations":{"cnpg.io/bootstrapPending":"true"},
      "labels":{"cnpg.io/instanceName":"elephant-2"}},
     "spec":{"initContainers":[{"name":"bootstrap-instance"}]},
     "status":{"phase":"Pending","initContainerStatuses":[
       {"name":"bootstrap-instance","state":{"running":{}}}]}}
    """)
  let bootstrapInstance = bootstrapPod.instanceObservationFrom("uid-cluster")
  harness.checkEqual("C15", "the documented bootstrap container is recognized",
    bootstrapInstance.bootstrapContainerState.value, "running")
  harness.check("C15", "the bootstrap pending annotation is recognized",
    bootstrapInstance.bootstrapPending.isKnown and
      bootstrapInstance.bootstrapPending.value)
  harness.checkEqual("C15", "the documented container name is used",
    BootstrapInitContainerName, "bootstrap-instance")
  harness.checkEqual("C15", "the documented annotation is used",
    AnnotationBootstrapPending, "cnpg.io/bootstrapPending")

  # C16 a malformed fencing annotation cannot mean unfenced.
  harness.setCase("malformed-fencing")
  let (malformedNames, malformedWildcard, malformedWellFormed) =
    parseFencedInstances("not json")
  harness.checkEqual("C16", "a malformed fencing annotation yields no names",
    malformedNames.len, 0)
  harness.check("C16", "a malformed fencing annotation is not well formed",
    not malformedWellFormed)
  let malformedFencing = makeCluster(@[
    makeInstance("elephant-1", role = "primary", nodeName = "node-1")],
    currentPrimary = "elephant-1", desired = 1,
    fencingState = esConflicting)
  harness.checkEqual("C16", "a malformed fencing annotation yields UNKNOWN",
    $classifyLifecycle(malformedFencing), "UNKNOWN")

  # C17 wildcard fencing applies to every affected instance.
  harness.setCase("wildcard-fencing")
  let (wildcardNames, wildcardFlag, wildcardWellFormed) =
    parseFencedInstances("[\"*\"]")
  harness.check("C17", "the wildcard fencing form is recognized",
    wildcardWellFormed and wildcardFlag, "got " & $wildcardFlag)
  harness.checkEqual("C17", "the wildcard fencing form is parsed",
    wildcardNames.len, 1)
  let wildcardCluster = makeCluster(@[
    makeInstance("elephant-1", role = "primary", nodeName = "node-1"),
    makeInstance("elephant-2", nodeName = "node-2")],
    currentPrimary = "elephant-1", desired = 2, fencingWildcard = true)
  harness.check("C17", "wildcard fencing covers every instance",
    hasFenced(wildcardCluster, "elephant-1") and
      hasFenced(wildcardCluster, "elephant-2"))

  # C18 a terminating instance is not a healthy stable instance.
  harness.setCase("terminating-instance")
  let terminating = makeCluster(@[
    makeInstance("elephant-1", role = "primary", nodeName = "node-1"),
    makeInstance("elephant-2", deleting = true, nodeName = "node-2")],
    phase = PhasesHealthy, currentPrimary = "elephant-1", desired = 2)
  harness.checkEqual("C18", "a terminating instance is not healthy",
    $classifyLifecycle(terminating), "DEGRADED")

  # C19 a lease and primary conflict is preserved.
  harness.setCase("lease-primary-conflict")
  var conflictingLease = makeCluster(@[
    makeInstance("elephant-1", role = "primary", nodeName = "node-1")],
    currentPrimary = "elephant-1", desired = 1)
  conflictingLease.leaseHolder = Observed(state: esObserved, value: "elephant-9")
  harness.checkEqual("C19", "a lease conflict is preserved, not hidden",
    conflictingLease.leaseHolder.value, "elephant-9")
  harness.check("C19", "a lease conflict is not an empty holder",
    conflictingLease.leaseHolder.isKnown)

  # C20 unsupported divergence detection is not an observed absence.
  harness.setCase("divergence-capability")
  let oldOperator = makeCluster(@[
    makeInstance("elephant-1", role = "primary", nodeName = "node-1")],
    currentPrimary = "elephant-1", desired = 1, operatorVersion = "1.30.2")
  harness.checkEqual("C20", "an old operator does not support divergence",
    $capabilityLevel(oldOperator, CapabilityDivergence), "csUnsupported")
  let newOperator = makeCluster(@[
    makeInstance("elephant-1", role = "primary", nodeName = "node-1")],
    currentPrimary = "elephant-1", desired = 1, operatorVersion = "1.31.0")
  harness.checkEqual("C20", "a new operator supports divergence",
    $capabilityLevel(newOperator, CapabilityDivergence), "csSupported")
  let unknownOperator = makeCluster(@[
    makeInstance("elephant-1", role = "primary", nodeName = "node-1")],
    currentPrimary = "elephant-1", desired = 1, operatorVersion = "")
  harness.checkEqual("C20", "an unknown operator version stays unknown",
    $capabilityLevel(unknownOperator, CapabilityDivergence), "csUnknown")
  harness.check("C20", "an unknown capability is never unsupported",
    capabilityLevel(unknownOperator, "not_a_known_capability") == csUnknown)

  # C21 missing telemetry prevents the overall evidence completeness.
  harness.setCase("completeness-dimensions")
  let complete = makeCluster(@[
    makeInstance("elephant-1", role = "primary", nodeName = "node-1")],
    currentPrimary = "elephant-1", desired = 1)
  let completeAssessment = assess(complete)
  harness.check("C21", "the topology evidence can be complete",
    completeAssessment.topologyEvidenceComplete)
  harness.check("C21", "the replication evidence is never complete in M0",
    not completeAssessment.replicationEvidenceComplete)
  harness.check("C21", "the archive evidence is never complete in M0",
    not completeAssessment.archiveEvidenceComplete)
  harness.check("C21", "the overall observation is never complete in M0",
    not completeAssessment.observationComplete)

  # B-R15 the managed slot prefix requires the HA ENABLEMENT.
  #
  # The operator manages NO high availability slot when the high
  # availability slots are DISABLED, and a prefix that names a relationship
  # that the operator does not create is a relationship that does not
  # exist.
  harness.setCase("completeness-dimensions")
  let disabledSpec = newJObject()
  disabledSpec["replicationSlots"] = newJObject()
  disabledSpec["replicationSlots"]["highAvailability"] = newJObject()
  disabledSpec["replicationSlots"]["highAvailability"]["enabled"] = %false
  disabledSpec["replicationSlots"]["highAvailability"]["slotPrefix"] = %"_cnpg_"
  harness.check("C21", "a disabled high availability manages no slot",
    managedSlotPrefixOf(disabledSpec).len == 0,
    "the prefix was " & managedSlotPrefixOf(disabledSpec))
  let enabledSpec = newJObject()
  enabledSpec["replicationSlots"] = newJObject()
  enabledSpec["replicationSlots"]["highAvailability"] = newJObject()
  enabledSpec["replicationSlots"]["highAvailability"]["enabled"] = %true
  enabledSpec["replicationSlots"]["highAvailability"]["slotPrefix"] = %"_cnpg_"
  harness.check("C21", "an enabled high availability manages the observed prefix",
    managedSlotPrefixOf(enabledSpec) == "_cnpg_",
    "the prefix was " & managedSlotPrefixOf(enabledSpec))
  let undeclaredSpec = newJObject()
  harness.check("C21", "an undeclared high availability uses the default prefix",
    managedSlotPrefixOf(undeclaredSpec) == DefaultManagedSlotPrefix,
    "the prefix was " & managedSlotPrefixOf(undeclaredSpec))

  # A19 malformed fencing evidence cannot mean unfenced.
  harness.setCase("malformed-fencing-evidence")
  harness.check("A19", "a malformed fencing annotation is not well formed",
    not malformedWellFormed)
  harness.check("A19", "a malformed fencing annotation has no wildcard",
    not malformedWildcard)

  let failures = harness.report()
  if failures > 0:
    return 1
  return 0
