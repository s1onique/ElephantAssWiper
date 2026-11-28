## Fixture-driven classification tests for Elephant Ass Wiper.
##
## Every fixture is loaded offline and pushed through the identical
## production assessment path.

import std/[os, strutils]

import ../../src/eaw/domain/identity
import ../../src/eaw/domain/observation
import ../../src/eaw/domain/lifecycle
import ../../src/eaw/domain/assessment
import ../../src/eaw/engine/inspect
import ../../src/eaw/adapters/fixtures
import ../support/harness

proc fixturesRoot(): string =
  ## Resolves the fixture directory relative to the repository root.
  currentSourcePath().parentDir().parentDir() / "fixtures"

type
  FixtureCase = object
    name*: string
    lifecycle*: string
    verdict*: string
    topology*: string
    replication*: string
    evidenceComplete*: bool

const
  Cases = [
    FixtureCase(name: "healthy", lifecycle: "HEALTHY",
      verdict: "investigation_required", topology: "healthy",
      replication: "unknown", evidenceComplete: true),
    FixtureCase(name: "degraded", lifecycle: "DEGRADED",
      verdict: "degraded", topology: "degraded",
      replication: "unknown", evidenceComplete: true),
    FixtureCase(name: "unknown-primary", lifecycle: "UNKNOWN",
      verdict: "unknown", topology: "unknown",
      replication: "unknown", evidenceComplete: false),
    FixtureCase(name: "transitioning", lifecycle: "SWITCHOVER",
      verdict: "transitioning", topology: "unknown",
      replication: "unknown", evidenceComplete: true),
    # The bootstrap Job stays a Job. It is no longer fabricated into an
    # instance with a missing readiness condition, so the topology evidence
    # itself is complete (F18).
    FixtureCase(name: "bootstrapping-job", lifecycle: "BOOTSTRAPPING",
      verdict: "transitioning", topology: "unknown",
      replication: "unknown", evidenceComplete: true),
    FixtureCase(name: "bootstrapping-init", lifecycle: "BOOTSTRAPPING",
      verdict: "transitioning", topology: "unknown",
      replication: "unknown", evidenceComplete: true),
    FixtureCase(name: "updating", lifecycle: "UPDATING",
      verdict: "transitioning", topology: "unknown",
      replication: "unknown", evidenceComplete: true),
    FixtureCase(name: "scaling", lifecycle: "SCALING",
      verdict: "transitioning", topology: "degraded",
      replication: "unknown", evidenceComplete: true),
    FixtureCase(name: "maintenance", lifecycle: "MAINTENANCE",
      verdict: "degraded", topology: "healthy",
      replication: "unknown", evidenceComplete: true),
    FixtureCase(name: "hibernated", lifecycle: "HIBERNATED",
      verdict: "transitioning", topology: "degraded",
      replication: "unknown", evidenceComplete: true),
    FixtureCase(name: "missing-fields", lifecycle: "UNKNOWN",
      verdict: "unknown", topology: "unknown",
      replication: "unknown", evidenceComplete: false),
    FixtureCase(name: "unknown-phase", lifecycle: "UNKNOWN",
      verdict: "unknown", topology: "unknown",
      replication: "unknown", evidenceComplete: true),
    # The conflicting role evidence makes the lifecycle unknown. The
    # topology health CONSUMES the lifecycle facts, so the topology is
    # unknown as well: a healthy topology must not imply that the primary
    # identity is established when the evidence contradicts it (B06).
    FixtureCase(name: "conflicting-role", lifecycle: "UNKNOWN",
      verdict: "unknown", topology: "unknown",
      replication: "unknown", evidenceComplete: true),
    # The foreign Pod is not owned by the Cluster, so it is not associated
    # with it. The Cluster therefore shows fewer instances than it desires,
    # which is a scaling transition rather than an ownership contradiction.
    # A foreign Pod is not owned by the Cluster. The resulting count
    # mismatch is NOT an active scale operation: the first fact does not
    # establish the second. The topology is unknown, not scaling (R08).
    FixtureCase(name: "ownership-mismatch", lifecycle: "UNKNOWN",
      verdict: "unknown", topology: "unknown",
      replication: "unknown", evidenceComplete: false),
    # Two observations of the same instance name are an identity conflict.
    # The lifecycle is unknown, and the topology health consumes that fact
    # (B06).
    FixtureCase(name: "duplicate-pod-name", lifecycle: "UNKNOWN",
      verdict: "unknown", topology: "unknown",
      replication: "unknown", evidenceComplete: true),
    FixtureCase(name: "diverged", lifecycle: "DEGRADED",
      verdict: "degraded", topology: "healthy",
      replication: "degraded", evidenceComplete: true),
    FixtureCase(name: "fenced-cluster", lifecycle: "MAINTENANCE",
      verdict: "degraded", topology: "healthy",
      replication: "unknown", evidenceComplete: true)
  ]

proc runFixtureContracts*(): int =
  ## Executes the fixture-driven classification witnesses.
  let harness = newHarness("integration")
  for scenario in Cases:
    # The fixture-driven witnesses run under their OWN case identity, so
    # that the execution identity of a scenario is unique (R04).
    harness.setCase("fixture-scenarios-" & scenario.name)
    let (ok, collection, err) = loadFixture(fixturesRoot() / scenario.name)
    harness.check("T29", "the " & scenario.name & " fixture loads offline", ok, err)
    if not ok:
      continue
    let request = InspectRequest(namespace: "database", clusterName: "elephant",
      contextName: "", allNamespaces: false)
    let outcome = runInspect(request, collection)
    if outcome.assessments.len != 1:
      harness.setCase("cnpg-mapping-" & scenario.name)
      harness.check("T22", "the " & scenario.name & " fixture yields one assessment",
        false, "got " & $outcome.assessments.len)
      continue
    let assessment = outcome.assessments[0]
    harness.setCase("cnpg-mapping-" & scenario.name)
    harness.checkEqual("T22", "the " & scenario.name & " fixture lifecycle",
      $assessment.lifecycle, scenario.lifecycle)
    harness.checkEqual("T22", "the " & scenario.name & " fixture verdict",
      assessment.verdict.verdictName, scenario.verdict)
    harness.checkEqual("T22", "the " & scenario.name & " fixture topology status",
      assessment.topologyStatus.healthName, scenario.topology)
    harness.checkEqual("T22", "the " & scenario.name & " fixture replication status",
      assessment.replicationStatus.healthName, scenario.replication)
    harness.checkEqual("T22", "the " & scenario.name & " fixture evidence completeness",
      assessment.evidenceComplete, scenario.evidenceComplete)
    harness.setCase("telemetry-absence-" & scenario.name)
    harness.check("T25", "the " & scenario.name & " fixture is never healthy overall",
      assessment.verdict != avHealthy)
    harness.check("T25", "the " & scenario.name & " fixture archive status is unknown",
      assessment.archiveStatus == hsUnknown)
  let failures = harness.report()
  if failures > 0:
    return 1
  return 0
