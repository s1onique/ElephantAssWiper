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
import ../../src/eaw/domain/acquisition_identity
import ../../src/eaw/domain/endpoint_authority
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

  # M133 a Pod that is REPLACED during the acquisition is detected.
  #
  # The predecessor witness compared an OBSERVED Pod UID with a
  # TELEMETRY Pod UID, and it edited the domain object that the assessment
  # consumed. It therefore never exercised the acquisition sequence, and
  # it proved nothing about a replacement that happens WHILE the
  # exposition is collected (B-R06, W2).
  #
  # The witness now establishes the identity of an acquisition round from
  # a BEFORE and an AFTER observation of the topology, and it requires the
  # PRODUCTION assessment to report the replacement.
  harness.setCase("telemetry-identity")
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

  # The BEFORE observation. The instance carries the Pod UID that the
  # first observation of the topology reported.
  let before = identityCluster()
  # The AFTER observation. The SAME instance name carries a DIFFERENT Pod
  # UID: the Pod was REPLACED while the exposition was collected.
  var after = identityCluster()
  after.instances[1].identity.podRef.uid = "uid-pod-elephant-2-new"
  telemetry.acquisitionIdentity = establishAcquisitionIdentity(before, after)
  harness.check("M133", "the replaced Pod is detected",
    telemetry.acquisitionIdentity.wasReplaced("elephant-2"),
    "the replaced Pod was not detected")
  harness.check("M133", "the acquisition identity reports the change",
    telemetry.acquisitionIdentity.topologyChanged,
    "the topology change was not detected")
  let changedAssessment = assessTelemetry(cluster, telemetry)
  harness.check("M133", "a replaced pod UID is an identity conflict",
    changedAssessment.hasFinding(dfTelemetryIdentityConflict),
    "the changed pod UID was not reported")
  harness.check("M133", "the identity conflict makes the telemetry incomplete",
    not changedAssessment.telemetryComplete)

  # A STABLE topology establishes NO change, so that the witness proves
  # something and not merely that the replacement is detected.
  var stableTelemetry: TelemetryCollection
  stableTelemetry.clusterUid = cluster.identity.clusterUid
  stableTelemetry.collectionId = "c1"
  stableTelemetry.observedAt = "2026-01-01T00:00:00Z"
  stableTelemetry.instances.add(inst)
  stableTelemetry.acquisitionIdentity = establishAcquisitionIdentity(before,
    before)
  # The ENDPOINT AUTHORITY of the stable collection. The witness exercises
  # the acquisition identity, so the endpoint association is established
  # explicitly and the witness does not fail for an unrelated reason
  # (B-R04).
  for index in 0 ..< stableTelemetry.instances.len:
    stableTelemetry.instances[index].endpointAuthority = eaEndpointVerified
  harness.check("M133", "a stable topology establishes no change",
    not stableTelemetry.acquisitionIdentity.topologyChanged,
    "a stable topology was reported as changed")
  let stableAssessment = assessTelemetry(cluster, stableTelemetry)
  harness.check("M133", "a stable topology reports no identity conflict",
    not stableAssessment.hasFinding(dfTelemetryIdentityConflict),
    "the stable topology reported an identity conflict")

  # M134 a primary that MOVES during the acquisition is detected.
  #
  # The predecessor witness compared a telemetry of ANOTHER cluster with
  # the observed cluster. It never exercised a primary transition, and the
  # receipt therefore described another Cluster UID instead of a primary
  # transition (B-R06, W2).
  harness.setCase("telemetry-identity")
  var movingTelemetry: TelemetryCollection
  movingTelemetry.clusterUid = cluster.identity.clusterUid
  movingTelemetry.collectionId = "c2"
  movingTelemetry.observedAt = "2026-01-01T00:00:00Z"
  movingTelemetry.instances.add(inst)
  # The BEFORE observation names ``elephant-1`` as the current primary.
  let beforeMove = identityCluster()
  # The AFTER observation names ``elephant-2``: the primary MOVED while
  # the exposition was collected.
  var afterMove = identityCluster()
  afterMove.currentPrimary = observed("elephant-2")
  afterMove.instances[0].isCurrentPrimary = observed(false)
  afterMove.instances[1].isCurrentPrimary = observed(true)
  movingTelemetry.acquisitionIdentity = establishAcquisitionIdentity(beforeMove,
    afterMove)
  harness.check("M134", "the primary transition is detected",
    movingTelemetry.acquisitionIdentity.primaryChanged,
    "the primary transition was not detected")
  let moveAssessment = assessTelemetry(cluster, movingTelemetry)
  harness.check("M134", "a primary transition is an identity conflict",
    moveAssessment.hasFinding(dfTelemetryIdentityConflict),
    "the primary transition was not reported")
  harness.check("M134", "the primary transition makes the telemetry incomplete",
    not moveAssessment.telemetryComplete)

  # A telemetry of ANOTHER cluster remains an identity conflict.
  var otherCluster: TelemetryCollection
  otherCluster.clusterUid = "uid-cluster-another"
  otherCluster.collectionId = "c3"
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


  # M133 a DEFAULT CONSTRUCTED acquisition identity cannot establish the
  # authority of a round.
  #
  # The predecessor declared the validity enum with ``avEstablished`` as its
  # FIRST member, and an ordinary Nim enum defaults to its first value. A
  # default constructed identity was therefore an ESTABLISHED acquisition,
  # and the default was indistinguishable from positive evidence (D-R01).
  harness.setCase("telemetry-identity")
  var defaultIdentity: AcquisitionIdentity
  harness.check("M133", "a default acquisition identity is not established",
    defaultIdentity.validity != avEstablished,
    "got " & $defaultIdentity.validity)
  harness.check("M133", "a default acquisition identity does not establish",
    not establishesAcquisition(defaultIdentity),
    "the default identity established the acquisition")
  harness.check("M133", "a default acquisition identity is unobserved",
    defaultIdentity.validity == avUnobserved,
    "got " & $defaultIdentity.validity)

  # A MISSING post-acquisition Cluster cannot establish the authority.
  #
  # The comparison of two absent identities accepted them as an ESTABLISHED
  # acquisition, so a round that was never identified established itself
  # (D-R01).
  var missingAfter = identityCluster()
  missingAfter.identity.clusterUid = ""
  missingAfter.currentPrimary = Observed(state: esMissing, value: "")
  let missingIdentity = establishAcquisitionIdentity(identityCluster(), missingAfter)
  harness.check("M133", "a missing cluster identity does not establish",
    not establishesAcquisition(missingIdentity),
    "the missing cluster established the acquisition")
  harness.check("M133", "a missing cluster identity is unavailable",
    missingIdentity.validity == avUnavailable,
    "got " & $missingIdentity.validity)

  # A MISSING Pod identity cannot establish the authority either.
  var missingPod = identityCluster()
  missingPod.instances[1].identity.podRef.uid = ""
  let missingPodIdentity = establishAcquisitionIdentity(identityCluster(),
    missingPod)
  harness.check("M133", "a missing pod identity does not establish",
    not establishesAcquisition(missingPodIdentity),
    "the missing pod established the acquisition")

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
  establishTelemetry(plugin, cluster)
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
  # The collection is ESTABLISHED: the acquisition was bounded by two
  # consistent observations, and the endpoint association was established.
  # The witness exercises the ARCHIVE dimension, so the identity must not
  # fail for an unrelated reason (B-R04, B-R05).
  establishTelemetry(backupOnly, cluster)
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
