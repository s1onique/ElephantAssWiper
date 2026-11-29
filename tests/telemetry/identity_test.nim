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
import ../../src/eaw/adapters/metrics_contract
import ../../src/eaw/domain/observation
import ../../src/eaw/domain/lifecycle
import ../../src/eaw/domain/assessment
import ../../src/eaw/domain/telemetry
import ../../src/eaw/domain/archive_backend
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
  #
  # The predecessor witness only checked that the ENUM carried a value. It
  # asserted nothing about the PRODUCTION DECISION that the backend
  # governs. The witness now feeds REAL native backup metrics into a
  # PLUGIN configured production assessment and requires the production
  # assessment to refuse to establish the recoverability (M1-F08, M1-F20).
  harness.setCase("telemetry-archive")
  let nativeMetrics = parseExposition("""
    cnpg_collector_first_recoverability_point 1.63238406e+09
    cnpg_collector_last_available_backup_timestamp 1.63238406e+09
    """)
  let nativeInstance = collectInstance(nativeMetrics.samples, "elephant-1",
    "uid-pod-elephant-1", cluster.identity.clusterUid,
    "2026-01-01T00:00:00Z", "c3", "fixture")
  harness.check("M135", "the native metrics are observed",
    nativeInstance.firstRecoverabilityPoint.isKnown and
      nativeInstance.lastAvailableBackup.isKnown,
    "the native metrics were not observed")
  # The plugin configured collection carries the SAME native metrics. The
  # deprecated native metrics do not apply to a plugin architecture, so
  # the production assessment must not establish the recoverability.
  var plugin: TelemetryCollection
  plugin.clusterUid = cluster.identity.clusterUid
  plugin.collectionId = "c4"
  plugin.observedAt = "2026-01-01T00:00:00Z"
  plugin.archiveBackend = abBarmanCloudPlugin
  plugin.archiveBackendDetail = "the Barman Cloud CNPG-I plugin"
  plugin.instances = @[nativeInstance]
  let pluginAssessment = assessTelemetry(cluster, plugin)
  harness.check("M135", "the native metrics establish no plugin recoverability",
    pluginAssessment.recoverabilityStatus != hsHealthy,
    "the native metrics established a plugin recoverability")
  harness.check("M135", "the plugin recoverability is unknown",
    pluginAssessment.recoverabilityStatus == hsUnknown,
    "got " & $pluginAssessment.recoverabilityStatus)
  harness.check("M135", "the recoverability evidence is incomplete",
    not pluginAssessment.recoverabilityEvidenceComplete,
    "the plugin recoverability was reported as complete")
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
    cnpg_collector_up 1
    cnpg_collector_first_recoverability_point 1.63238406e+09
    cnpg_collector_last_available_backup_timestamp 1.63238406e+09
    """)
  # The instance carries the Pod UID that the OBSERVED topology carries,
  # so that the identity gate accepts it and the recoverability is
  # assessed from an AUTHORITATIVE instance. An instance whose identity
  # was not established carries no recoverability authority (B-R10).
  let backupInstance = collectInstance(parsed.samples, "elephant-1",
    "uid-pod-elephant-1", "uid-cluster-elephant", "2026-01-01T00:00:00Z",
    "c5", "fixture")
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
  # The FINAL ARCHIVE ASSESSMENT is what matters. The predecessor witness
  # only inspected the collector fields, so it established nothing about
  # the archive health that EAW reports (M1-F20).
  var backupOnly: TelemetryCollection
  backupOnly.clusterUid = cluster.identity.clusterUid
  backupOnly.collectionId = "c5"
  backupOnly.observedAt = "2026-01-01T00:00:00Z"
  backupOnly.archiveBackend = abNativeBarman
  backupOnly.archiveBackendDetail = "the in-core Barman Cloud backend"
  backupOnly.instances = @[backupInstance]
  let backupAssessment = assessTelemetry(cluster, backupOnly)
  harness.check("M136", "a backup alone does not establish a healthy archive",
    backupAssessment.archiveStatus != hsHealthy,
    "the archive was reported as healthy without archival evidence")
  harness.check("M136", "the archive without archival evidence is unknown",
    backupAssessment.archiveStatus == hsUnknown,
    "got " & $backupAssessment.archiveStatus)
  harness.check("M136", "the archive evidence is incomplete",
    not backupAssessment.archiveEvidenceComplete,
    "the archive evidence was reported as complete")
  # The recoverability is a SEPARATE fact: the backup timestamps may
  # establish it, but the archiving is still unknown.
  harness.check("M136", "the recoverability is separate from the archiving",
    backupAssessment.recoverabilityStatus == hsHealthy and
      backupAssessment.archiveStatus == hsUnknown,
    "the recoverability and the archiving were not separated")
