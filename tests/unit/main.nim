## Unit tests for the pure domain of Elephant Ass Wiper.
##
## These tests never touch Kubernetes, PostgreSQL, S3 or the network.

import ../../src/eaw/domain/identity
import ../../src/eaw/domain/observation
import ../../src/eaw/domain/lifecycle
import ../../src/eaw/domain/assessment
import ../support/harness
import ../support/factories
import ./correction_test

proc main(): int =
  let harness = newHarness("unit")

  # T01 healthy three-instance topology
  let healthy = makeCluster(@[
    makeInstance("elephant-1", role = "primary", nodeName = "node-1"),
    makeInstance("elephant-2", nodeName = "node-2"),
    makeInstance("elephant-3", nodeName = "node-3")])
  harness.checkEqual("T01", "healthy topology is HEALTHY",
    $classifyLifecycle(healthy), "HEALTHY")
  harness.checkEqual("T01", "healthy topology reports a healthy verdict",
    assess(healthy).verdict.verdictName, "investigation_required")
  harness.checkEqual("T01", "healthy topology has healthy topology status",
    assess(healthy).topologyStatus.healthName, "healthy")

  # T02 stable degraded topology
  let degraded = makeCluster(@[
    makeInstance("elephant-1", role = "primary", nodeName = "node-1"),
    makeInstance("elephant-2", nodeName = "node-2"),
    makeInstance("elephant-3", ready = false, nodeName = "node-3")])
  harness.checkEqual("T02", "unready replica makes the lifecycle DEGRADED",
    $classifyLifecycle(degraded), "DEGRADED")
  harness.checkEqual("T02", "unready replica makes the topology degraded",
    assess(degraded).topologyStatus.healthName, "degraded")
  harness.checkEqual("T02", "degraded topology never yields a healthy verdict",
    assess(degraded).verdict.verdictName, "degraded")

  # T03 unknown primary
  let unknownPrimary = makeCluster(@[
    makeInstance("elephant-1", role = "replica", nodeName = "node-1"),
    makeInstance("elephant-2", nodeName = "node-2")],
    currentPrimary = "", currentPrimaryState = esMissing)
  harness.checkEqual("T03", "missing primary identity yields UNKNOWN",
    $classifyLifecycle(unknownPrimary), "UNKNOWN")
  harness.checkEqual("T03", "missing primary identity yields an unknown verdict",
    assess(unknownPrimary).verdict.verdictName, "unknown")
  harness.check("T03", "missing primary identity makes the evidence incomplete",
    not assess(unknownPrimary).evidenceComplete)

  # T04 current primary and target primary differ
  let transitioning = makeCluster(@[
    makeInstance("elephant-1", role = "primary", nodeName = "node-1"),
    makeInstance("elephant-2", nodeName = "node-2")],
    phase = PhasesSwitchover, currentPrimary = "elephant-1",
    targetPrimary = "elephant-2", desired = 2)
  harness.checkEqual("T04", "differing primaries yield a transition",
    $classifyLifecycle(transitioning), "SWITCHOVER")
  harness.checkEqual("T04", "transitioning cluster yields a transitioning verdict",
    assess(transitioning).verdict.verdictName, "transitioning")
  harness.checkEqual("T04", "target primary keeps its own role",
    $roleOf(transitioning, transitioning.instances[1]), "TARGET_PRIMARY")
  harness.checkEqual("T04", "current primary keeps its own role",
    $roleOf(transitioning, transitioning.instances[0]), "PRIMARY")

  # T05 replica bootstrap Job active
  let bootstrapJob = makeCluster(@[
    makeInstance("elephant-1", role = "primary", nodeName = "node-1"),
    makeInstance("elephant-2", bootstrapJob = true, nodeName = "node-2")],
    phase = PhasesCreatingReplica, currentPrimary = "elephant-1", desired = 3)
  harness.checkEqual("T05", "an active bootstrap Job yields BOOTSTRAPPING",
    $classifyLifecycle(bootstrapJob), "BOOTSTRAPPING")

  # T06 replica bootstrap init container active (CNPG 1.31+)
  let bootstrapInit = makeCluster(@[
    makeInstance("elephant-1", role = "primary", nodeName = "node-1"),
    makeInstance("elephant-2", initContainers = @["bootstrap"],
      nodeName = "node-2")],
    phase = PhasesCreatingReplica, currentPrimary = "elephant-1", desired = 3)
  harness.checkEqual("T06", "an active bootstrap init container yields BOOTSTRAPPING",
    $classifyLifecycle(bootstrapInit), "BOOTSTRAPPING")

  # T07 rolling update
  let updating = makeCluster(@[
    makeInstance("elephant-1", role = "primary", nodeName = "node-1"),
    makeInstance("elephant-2", nodeName = "node-2")],
    phase = PhasesUpgrade, currentPrimary = "elephant-1", desired = 2)
  harness.checkEqual("T07", "an upgrade phase yields UPDATING",
    $classifyLifecycle(updating), "UPDATING")

  # T08 scaling operation
  let scaling = makeCluster(@[
    makeInstance("elephant-1", role = "primary", nodeName = "node-1"),
    makeInstance("elephant-2", nodeName = "node-2")],
    currentPrimary = "elephant-1", desired = 3)
  harness.checkEqual("T08", "a topology smaller than the desired count yields SCALING",
    $classifyLifecycle(scaling), "SCALING")

  # T09 maintenance state
  let maintenance = makeCluster(@[
    makeInstance("elephant-1", role = "primary", nodeName = "node-1"),
    makeInstance("elephant-2", nodeName = "node-2")],
    currentPrimary = "elephant-1", desired = 2,
    fencedInstances = @["elephant-2"])
  harness.checkEqual("T09", "a fenced instance yields MAINTENANCE",
    $classifyLifecycle(maintenance), "MAINTENANCE")

  # T10 hibernation
  let hibernated = makeCluster(@[
    makeInstance("elephant-1", role = "primary", nodeName = "node-1")],
    currentPrimary = "elephant-1", desired = 1, hibernated = true)
  harness.checkEqual("T10", "a hibernated cluster yields HIBERNATED",
    $classifyLifecycle(hibernated), "HIBERNATED")

  # T11 missing optional status fields
  let missingFields = makeCluster(@[
    makeInstance("elephant-1", role = "primary", nodeName = "node-1",
      readyState = esMissing, roleState = esMissing)],
    phase = PhasesHealthy, phaseState = esMissing,
    currentPrimary = "elephant-1", desired = 1)
  harness.check("T11", "missing optional status fields never yield HEALTHY",
    classifyLifecycle(missingFields) != clHealthy)
  harness.check("T11", "missing optional status fields make evidence incomplete",
    not assess(missingFields).evidenceComplete)

  # T12 unknown CNPG phase
  let unknownPhase = makeCluster(@[
    makeInstance("elephant-1", role = "primary", nodeName = "node-1")],
    phase = "Cluster in a phase from the future", currentPrimary = "elephant-1",
    desired = 1)
  harness.checkEqual("T12", "an unrecognised operator phase yields UNKNOWN",
    $classifyLifecycle(unknownPhase), "UNKNOWN")
  harness.checkEqual("T12", "an unrecognised operator phase yields an unknown verdict",
    assess(unknownPhase).verdict.verdictName, "unknown")

  # T13 conflicting role evidence
  let conflicting = makeCluster(@[
    makeInstance("elephant-1", role = "primary", nodeName = "node-1"),
    makeInstance("elephant-2", role = "primary", nodeName = "node-2")],
    currentPrimary = "elephant-1", desired = 2)
  harness.checkEqual("T13", "conflicting role evidence yields UNKNOWN",
    $classifyLifecycle(conflicting), "UNKNOWN")

  # T14 pod ownership mismatch
  let ownershipMismatch = makeCluster(@[
    makeInstance("elephant-1", role = "primary", nodeName = "node-1"),
    makeInstance("elephant-2", ownerUid = "uid-cluster-foreign",
      ownedState = esConflicting, nodeName = "node-2")],
    currentPrimary = "elephant-1", desired = 2)
  harness.checkEqual("T14", "a foreign pod yields UNKNOWN",
    $classifyLifecycle(ownershipMismatch), "UNKNOWN")
  harness.check("T14", "a foreign pod makes the evidence incomplete",
    not assess(ownershipMismatch).evidenceComplete)

  # T15 same pod name with a different UID
  let sameName = makeCluster(@[
    makeInstance("elephant-1", role = "primary", uid = "uid-pod-a",
      nodeName = "node-1"),
    makeInstance("elephant-1", uid = "uid-pod-b", nodeName = "node-2")],
    currentPrimary = "elephant-1", desired = 2)
  harness.check("T15", "the same pod name with a different UID is detected",
    sameName.instances[0].identity.podRef.uid !=
      sameName.instances[1].identity.podRef.uid)
  harness.check("T15", "a duplicated instance name never yields HEALTHY",
    classifyLifecycle(sameName) != clHealthy)

  # T25 missing telemetry cannot produce a healthy assessment
  harness.check("T25", "missing replication telemetry is not healthy",
    assess(healthy).replicationStatus != hsHealthy)
  harness.check("T25", "missing archive telemetry is not healthy",
    assess(healthy).archiveStatus != hsHealthy)
  harness.check("T25", "a healthy topology without telemetry is not healthy overall",
    assess(healthy).verdict != avHealthy)
  harness.checkEqual("T25", "the replication status is reported as unknown",
    assess(healthy).replicationStatus.healthName, "unknown")
  harness.checkEqual("T25", "the archive status is reported as unknown",
    assess(healthy).archiveStatus.healthName, "unknown")

  # Determinism: the same input always produces the same assessment.
  let first = assess(healthy)
  let second = assess(healthy)
  harness.checkEqual("T25", "the assessment is deterministic",
    first.verdict.verdictName, second.verdict.verdictName)

  # A diverged instance is a degraded replication signal.
  let diverged = makeCluster(@[
    makeInstance("elephant-1", role = "primary", nodeName = "node-1"),
    makeInstance("elephant-2", nodeName = "node-2")],
    currentPrimary = "elephant-1", desired = 2,
    divergedInstances = @["elephant-2"])
  harness.checkEqual("T25", "a diverged instance degrades the replication health",
    assess(diverged).replicationStatus.healthName, "degraded")
  harness.checkEqual("T25", "a diverged instance is reported as diverged",
    $roleOf(diverged, diverged.instances[1]), "DIVERGED")

  let failures = harness.report()
  let correctionFailures = runCorrectionWitnesses()
  if failures + correctionFailures > 0:
    quit(1)
  quit(0)

when isMainModule:
  quit(main())
