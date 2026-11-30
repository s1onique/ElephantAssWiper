## The M1 functional qualification for Elephant Ass Wiper.
##
## The suite is driven by OPERATIONALLY MEANINGFUL scenarios. It exercises
## the PRODUCTION parser, the PRODUCTION collector, the PRODUCTION
## assessment and the PRODUCTION fixture adapter. A control that exercises
## an auxiliary function instead is a defect (R05).
##
## The suite never touches Kubernetes, PostgreSQL, S3 or any network
## service. The only network use is a deterministic loopback HTTP test
## server, which the ACT explicitly permits.

import std/[os, strutils, json, tables, options]

import ../../src/eaw/adapters/metrics_fixture
import ../../src/eaw/adapters/metrics_parser
import ../../src/eaw/domain/observation
import ../../src/eaw/domain/lifecycle
import ../../src/eaw/domain/assessment
import ../../src/eaw/domain/telemetry
import ../../src/eaw/domain/archive_backend
import ../../src/eaw/domain/telemetry_assessment
import ../support/harness
import ../support/registry
import ../support/factories
import ./parser_test
import ./contract_test
import ./acquisition_test
import ./identity_test
import ./empirical_test
import ./transport_test
import ./tls_test
import ./cli_path_test

proc repoRoot(): string =
  currentSourcePath().parentDir().parentDir().parentDir()

proc fixturesRoot(): string =
  repoRoot() / "tests" / "fixtures"

proc healthyCluster(): ClusterObservation =
  ## A healthy three instance topology.
  makeCluster(@[
    makeInstance("elephant-1", role = "primary", nodeName = "node-1"),
    makeInstance("elephant-2", nodeName = "node-2"),
    makeInstance("elephant-3", nodeName = "node-3")],
    currentPrimary = "elephant-1", desired = 3)

proc loadFixture(scenario: string; cluster: ClusterObservation):
               (bool, TelemetryCollection, string) =
  ## Loads one telemetry fixture.
  ##
  ## The fixture is bounded by the topology that the suite observes, so the
  ## acquisition identity is established explicitly (D-R01).
  loadTelemetryFixture(fixturesRoot() / scenario, cluster,
    "2026-01-01T00:00:00Z", "collection-" & cluster.identity.clusterUid)

proc runTelemetryQualification*(): int =
  ## Executes the M1 functional qualification.
  let harness = newHarness("telemetry")
  let cluster = healthyCluster()
  let clusterUid = cluster.identity.clusterUid

  # M121 a healthy topology with complete telemetry.
  harness.setCase("telemetry-assessment")
  let (healthyOk, healthy, healthyErr) = loadFixture("telemetry-healthy", cluster)
  harness.check("M121", "the healthy telemetry fixture loads", healthyOk,
    healthyErr)
  let healthyAssessment = assessTelemetry(cluster, healthy)
  harness.check("M121", "the healthy telemetry is complete",
    healthyAssessment.telemetryComplete)
  harness.check("M121", "the healthy telemetry reports a healthy replication",
    healthyAssessment.replicationStatus.healthName == "healthy",
    "got " & healthyAssessment.replicationStatus.healthName)
  harness.check("M121", "the healthy telemetry reports a healthy archive",
    healthyAssessment.archiveStatus.healthName == "healthy",
    "got " & healthyAssessment.archiveStatus.healthName)
  harness.check("M121", "the healthy telemetry reports no finding",
    healthyAssessment.findings.len == 0,
    "the assessment reported " & $healthyAssessment.findings.len & " findings")

  # M122 a ready replica with a substantial replay lag.
  harness.setCase("telemetry-assessment")
  let (lagOk, lagged, lagErr) = loadFixture("telemetry-slot-retention", cluster)
  harness.check("M122", "the lagging telemetry fixture loads", lagOk, lagErr)
  let laggedAssessment = assessTelemetry(cluster, lagged)
  harness.check("M122", "the replica lag is reported",
    laggedAssessment.hasFinding(dfReplicaLagObserved))
  harness.check("M122", "the replication status is degraded",
    laggedAssessment.replicationStatus.healthName == "degraded",
    "got " & laggedAssessment.replicationStatus.healthName)

  # M123 an inactive physical slot retaining WAL.
  harness.check("M123", "the slot retention is reported",
    laggedAssessment.hasFinding(dfSlotRetentionObserved))
  harness.check("M123", "the inactive slot retaining WAL is reported",
    laggedAssessment.hasFinding(dfInactiveSlotRetainingWal))

  # M124 a logical slot RETAINS WAL, and it is never attributed to a CNPG
  # replica.
  #
  # The predecessor DISCARDED every logical slot, so the retention of a
  # logical slot was never reported at all. The receipt even recorded the
  # opposite of the requested correction. A logical slot retains WAL, and
  # the retention must therefore be REPORTED, while the consumer must
  # never be a CNPG standby: a logical slot belongs to a subscriber
  # (B-R14).
  harness.setCase("telemetry-assessment")
  let (logicalOk, logical, logicalErr) = loadFixture("telemetry-logical-slot", cluster)
  harness.check("M124", "the logical slot fixture loads", logicalOk, logicalErr)
  let logicalAssessment = assessTelemetry(cluster, logical)
  # The retention of the logical slot IS reported.
  harness.check("M124", "the logical slot is reported as a retention",
    logicalAssessment.hasFinding(dfSlotRetentionObserved),
    "the logical slot retention was not reported")
  # The inactive logical slot that retains WAL is reported as well.
  harness.check("M124", "the inactive logical slot is reported",
    logicalAssessment.hasFinding(dfInactiveSlotRetainingWal),
    "the inactive logical slot was not reported")
  # The finding NEVER attributes the retention to a CNPG standby.
  var namedAStandby = false
  var reported = false
  for finding in logicalAssessment.findings:
    if finding.finding != dfSlotRetentionObserved:
      continue
    reported = true
    if finding.value.contains("consumed by elephant-"):
      namedAStandby = true
  harness.check("M124", "the logical slot retention names no standby",
    reported and not namedAStandby,
    "the logical slot retention was attributed to a standby")
  # The physical slot filter of the domain excludes the logical slot: the
  # logical slot is never a PHYSICAL slot of a replica.
  let physical = physicalSlots(logical)
  harness.check("M124", "the logical slot is not a physical slot",
    physical.len == 0, "the logical slot was counted as a physical slot")

  # M125 archive failures without replica lag.
  harness.setCase("telemetry-assessment")
  let (archiveOk, archive, archiveErr) = loadFixture("telemetry-archive-failure", cluster)
  harness.check("M125", "the archive failure fixture loads", archiveOk,
    archiveErr)
  let archiveAssessment = assessTelemetry(cluster, archive)
  harness.check("M125", "the archive failure is reported",
    archiveAssessment.hasFinding(dfArchiveFailureObserved))
  harness.check("M125", "the archive backlog is reported",
    archiveAssessment.hasFinding(dfArchiveBacklogObserved))
  harness.check("M125", "the archive failure does not imply a replica lag",
    not archiveAssessment.hasFinding(dfReplicaLagObserved),
    "the archive failure was reported as a replica lag")
  harness.check("M125", "the archive status is degraded",
    archiveAssessment.archiveStatus.healthName == "degraded",
    "got " & archiveAssessment.archiveStatus.healthName)

  # M126 replica lag with successful archiving.
  harness.check("M126", "the archiving progress does not hide the lag",
    laggedAssessment.hasFinding(dfReplicaLagObserved))
  harness.check("M126", "the successful archiving is not a failure",
    not laggedAssessment.hasFinding(dfArchiveFailureObserved),
    "a successful archive was reported as a failure")

  # M127 simultaneous archive and replication problems.
  harness.check("M127", "the independent causes are reported",
    laggedAssessment.hasFinding(dfMultipleRetentionConditions),
    "the independent causes were not reported")

  # M128 an idle primary does not imply a failed archiving.
  harness.check("M128", "the idle primary is not a disconnected replica",
    not healthyAssessment.hasFinding(dfReplicationDisconnected),
    "an idle primary was reported as a disconnected replica")
  harness.check("M128", "the idle primary does not imply an archive failure",
    not healthyAssessment.hasFinding(dfArchiveFailureObserved))

  # M137 a retention distance differs from the physical occupancy.
  harness.setCase("telemetry-assessment")
  var retentionFound = false
  for inst in lagged.instances:
    if inst.walStorage.segmentBytesTotal.isKnown and
       inst.walStorage.segmentBytesTotal.value > 0:
      for slot in inst.slots:
        if slot.retentionDistance.isKnown and
           slot.retentionDistance.value >
             inst.walStorage.segmentBytesTotal.value:
          retentionFound = true
  harness.check("M137", "the retention distance differs from the occupancy",
    retentionFound,
    "the retention distance and the occupancy are the same fact")

  # M138 one sample cannot establish a persistent staleness.
  #
  # The assessment reports a LAG, and it never reports a staleness: there is
  # no such finding, because a persistent diagnosis belongs to M2.
  var stalenessFound = false
  for finding in laggedAssessment.findings:
    let text = finding.detail.toLowerAscii
    if text.contains("stale") or text.contains("permanently"):
      stalenessFound = true
  harness.check("M138", "one sample never establishes a persistent staleness",
    not stalenessFound,
    "the assessment reported a persistent staleness")
  harness.check("M138", "the assessment reports the lag observation",
    laggedAssessment.hasFinding(dfReplicaLagObserved))

  # M140 no mutation or remediation path is reachable.
  #
  # The diagnostic assessment produces findings and nothing else. There is
  # no executor, and no finding names a destructive action (W6).
  var remediationNamed = false
  for finding in laggedAssessment.findings:
    let text = finding.detail.toLowerAscii
    if text.contains("delete") or text.contains("rebuild") or
       text.contains("replace") or text.contains("remove"):
      remediationNamed = true
  harness.check("M140", "no finding names a destructive action",
    not remediationNamed, "a finding named a destructive action")
  harness.check("M140", "the assessment carries evidence",
    laggedAssessment.findings.len > 0,
    "the assessment produced no evidence at all")

  # The TLS witness runs BEFORE the loopback transport witnesses.
  #
  # The TLS probe is a SEPARATE executable, and the probe inherits every
  # file descriptor of this process. A loopback server that is still
  # running when the probe starts would hold an inherited descriptor open,
  # and the probe would then never complete (R07).
  #
  # The order of the witness groups is ARBITRARY, and this order keeps the
  # qualification deterministic.
  runTlsWitnesses(harness)
  runParserWitnesses(harness)
  runContractWitnesses(harness)
  runAcquisitionWitnesses(harness)
  runTransportWitnesses(harness)
  runCliPathWitnesses(harness)
  runIdentityWitnesses(harness)
  runEmpiricalWitnesses(harness)

  let failures = harness.report()
  if failures > 0:
    return 1
  return 0

when isMainModule:
  quit(runTelemetryQualification())
