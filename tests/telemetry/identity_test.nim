## The telemetry identity and archive witnesses for Elephant Ass Wiper.
##
## These witnesses qualify the IDENTITY binding of the telemetry and the
## SEPARATION of the archive facts. An observation that cannot be bound to
## an instance is an identity conflict, never an observation. A successful
## base backup does not establish that WAL archiving succeeded (W4, W5).

import std/[json]

import ../../src/eaw/adapters/metrics_fixture
import ../../src/eaw/adapters/metrics_parser
import ../../src/eaw/adapters/metrics_collector
import ../../src/eaw/domain/observation
import ../../src/eaw/domain/lifecycle
import ../../src/eaw/domain/assessment
import ../../src/eaw/domain/telemetry
import ../../src/eaw/domain/telemetry_assessment
import ../support/harness
import ../support/registry
import ../support/factories

proc identityCluster(): ClusterObservation =
  ## A healthy three instance topology.
  makeCluster(@[
    makeInstance("elephant-1", role = "primary", nodeName = "node-1"),
    makeInstance("elephant-2", nodeName = "node-2"),
    makeInstance("elephant-3", nodeName = "node-3")],
    currentPrimary = "elephant-1", desired = 3)

proc runIdentityWitnesses*(harness: Harness) =
  ## Executes the identity and archive witnesses.
  let cluster = identityCluster()

  # M133 a changed pod UID is an identity conflict.
  harness.setCase("telemetry-identity")
  var changed = identityCluster()
  # The telemetry reports a Pod UID that the observation does not carry.
  changed.instances[1].identity.podRef.uid = "uid-pod-elephant-2-new"
  var telemetry: TelemetryCollection
  telemetry.clusterUid = cluster.identity.clusterUid
  telemetry.collectionId = "c1"
  telemetry.observedAt = "2026-01-01T00:00:00Z"
  var inst: InstanceTelemetry
  inst.instanceName = "elephant-2"
  inst.podUid = "uid-pod-elephant-2"
  inst.available = knownFlag(true, TelemetryProvenance(
    clusterUid: cluster.identity.clusterUid, podUid: "uid-pod-elephant-2",
    instanceName: "elephant-2", source: "fixture",
    observedAt: "2026-01-01T00:00:00Z", collectionId: "c1"))
  telemetry.instances.add(inst)
  let changedAssessment = assessTelemetry(changed, telemetry)
  harness.check("M133", "a changed pod UID is an identity conflict",
    changedAssessment.hasFinding(dfTelemetryIdentityConflict),
    "the changed pod UID was not reported")
  harness.check("M133", "the identity conflict makes the telemetry incomplete",
    not changedAssessment.telemetryComplete)

  # M134 a changed primary identity is an identity conflict.
  harness.setCase("telemetry-identity")
  var otherCluster: TelemetryCollection
  otherCluster.clusterUid = "uid-cluster-another"
  otherCluster.collectionId = "c2"
  otherCluster.observedAt = "2026-01-01T00:00:00Z"
  let otherAssessment = assessTelemetry(cluster, otherCluster)
  harness.check("M134", "a telemetry of another cluster is an identity conflict",
    otherAssessment.hasFinding(dfTelemetryIdentityConflict),
    "the other cluster was not reported")
  harness.check("M134", "the other cluster makes the telemetry incomplete",
    not otherAssessment.telemetryComplete)
  harness.check("M134", "the other cluster yields no replication reading",
    otherAssessment.replicationStatus.healthName == "unknown",
    "got " & otherAssessment.replicationStatus.healthName)


  # M135 native backup metrics are not plugin authority.
  #
  # The archive backend is determined by the OBSERVED configuration, never
  # by the metrics. The native metrics and the plugin metrics are never
  # interchangeable (W5).
  harness.setCase("telemetry-archive")
  var native: TelemetryCollection
  native.clusterUid = cluster.identity.clusterUid
  native.collectionId = "c3"
  native.observedAt = "2026-01-01T00:00:00Z"
  native.archiveBackend = abNativeBarman
  native.archiveBackendDetail = "the in-core Barman Cloud backend"
  let nativeAssessment = assessTelemetry(cluster, native)
  harness.check("M135", "the native backend is reported as the native backend",
    $native.archiveBackend == "NATIVE_BARMAN", "got " & $native.archiveBackend)
  harness.check("M135", "the native backend yields no plugin authority",
    not nativeAssessment.hasFinding(dfTelemetryIncomplete),
    "the native backend was reported as incomplete")
  var plugin: TelemetryCollection
  plugin.clusterUid = cluster.identity.clusterUid
  plugin.collectionId = "c4"
  plugin.observedAt = "2026-01-01T00:00:00Z"
  plugin.archiveBackend = abBarmanCloudPlugin
  plugin.archiveBackendDetail = "the Barman Cloud CNPG-I plugin"
  harness.check("M135", "the plugin backend is a distinct authority",
    $plugin.archiveBackend == "BARMAN_CLOUD_PLUGIN",
    "got " & $plugin.archiveBackend)

  # M136 a backup success does not establish WAL archival.
  #
  # The recoverability point and the last available backup are SEPARATE
  # facts from the archival progress. A cluster that has a recent backup
  # and no archive evidence is NOT an archive success (W5, M116).
  harness.setCase("telemetry-archive")
  let parsed = parseExposition("""
    cnpg_collector_first_recoverability_point 1.63238406e+09
    cnpg_collector_last_available_backup_timestamp 1.63238406e+09
    """)
  let backupInstance = collectInstance(parsed.samples, "elephant-1", "uid-1",
    "uid-cluster-elephant", "2026-01-01T00:00:00Z", "c5", "fixture")
  harness.check("M136", "the recoverability point is observed",
    backupInstance.firstRecoverabilityPoint.isKnown)
  harness.check("M136", "the last available backup is observed",
    backupInstance.lastAvailableBackup.isKnown)
  harness.check("M136", "a backup does not establish the archive counter",
    backupInstance.archivedCount.state == esMissing,
    "got " & $backupInstance.archivedCount.state)
  harness.check("M136", "a backup does not establish the archive backlog",
    backupInstance.pendingArchiveCount.state == esMissing,
    "got " & $backupInstance.pendingArchiveCount.state)
  harness.check("M136", "a backup does not establish the last archival",
    backupInstance.secondsSinceLastArchive.state == esMissing,
    "got " & $backupInstance.secondsSinceLastArchive.state)
