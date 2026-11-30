## The upstream contract witnesses for Elephant Ass Wiper.
##
## These witnesses qualify the PRODUCTION collector against the UPSTREAM
## exposition of a CloudNativePG instance manager.
##
## The fixture is NOT derived from the EAW implementation: it is a
## transcription of the example that the upstream project publishes at the
## pinned release v1.30.2. A fixture that qualifies an external protocol
## must be derived from that protocol (M1-F01, W1).

import std/[os, strutils, math]

import ../../src/eaw/adapters/metrics_parser
import ../../src/eaw/adapters/metrics_collector
import ../../src/eaw/adapters/metrics_contract
import ../../src/eaw/adapters/telemetry_finalize
import ../../src/eaw/domain/observation
import ../../src/eaw/domain/assessment
import ../../src/eaw/domain/telemetry
import ../../src/eaw/domain/archive_backend
import ../../src/eaw/domain/telemetry_assessment
import ../support/harness
import ../support/registry
import ../support/factories

proc fixturesRoot(): string =
  ## The root of the test fixtures.
  currentSourcePath().parentDir().parentDir().parentDir() / "tests" / "fixtures"

proc upstreamInstance(): InstanceTelemetry =
  ## The telemetry of the UPSTREAM exposition.
  let body = readFile(fixturesRoot() / "telemetry-upstream-wal-example" /
    "elephant-1.prom")
  let parsed = parseExposition(body)
  collectInstance(parsed.samples, "elephant-1", "uid-pod-elephant-1",
    "uid-cluster-elephant", "2026-01-01T00:00:00Z", "c1", "fixture")

proc runContractWitnesses*(harness: Harness) =
  ## Executes the upstream contract witnesses.

  # M141 the upstream metric names are recognised.
  #
  # The predecessor implementation used the ``cnpg_collector_`` prefix for
  # the SQL derived metrics, so a REAL exporter exposition was not
  # recognised at all (M1-F01).
  harness.setCase("telemetry-upstream-contract")
  let upstream = upstreamInstance()
  harness.check("M141", "the upstream recovery role is recognised",
    upstream.inRecovery.state == esObserved,
    "got " & $upstream.inRecovery.state)
  harness.check("M141", "the upstream recovery role is the primary",
    upstream.inRecovery.value == false, "the primary was reported as a standby")
  harness.check("M141", "the upstream WAL receiver state is recognised",
    upstream.walReceiverUp.state == esObserved,
    "got " & $upstream.walReceiverUp.state)
  harness.check("M141", "the upstream availability is recognised",
    upstream.available.state == esObserved and upstream.available.value,
    "the availability was not recognised")
  harness.check("M141", "the upstream PostgreSQL version is recognised",
    upstream.postgresVersion.state == esObserved,
    "got " & $upstream.postgresVersion.state)
  harness.check("M141", "the upstream version label is read",
    upstream.postgresVersion.value == "18.7",
    "got " & upstream.postgresVersion.value)
  # The SQL derived names are the upstream ones, and the collector derived
  # names keep the collector prefix.
  harness.check("M141", "the recovery metric is the upstream SQL derived name",
    MetricInRecovery == "cnpg_pg_replication_in_recovery",
    "got " & MetricInRecovery)
  harness.check("M141", "the WAL receiver metric is the upstream SQL derived name",
    MetricWalReceiverUp == "cnpg_pg_replication_is_wal_receiver_up",
    "got " & MetricWalReceiverUp)
  harness.check("M141", "the WAL metric keeps the collector prefix",
    MetricWal == "cnpg_collector_pg_wal", "got " & MetricWal)
  harness.check("M141", "the archiver counter is the upstream SQL derived name",
    MetricArchivedCount == "cnpg_pg_stat_archiver_archived_count",
    "got " & MetricArchivedCount)
  harness.check("M141", "the availability keeps the collector prefix",
    MetricUp == "cnpg_collector_up", "got " & MetricUp)

  # M142 the upstream WAL example yields a correct ratio.
  #
  # The predecessor read ``volume_max`` as a BYTE quantity, and the
  # resulting ratio was impossible (M1-F02).
  harness.setCase("telemetry-upstream-contract")
  let storage = upstream.walStorage
  harness.check("M142", "the upstream WAL segment count is read",
    storage.segmentCount.state == esObserved and storage.segmentCount.value == 9'i64,
    "got " & $storage.segmentCount.value)
  harness.check("M142", "the upstream WAL size is read in bytes",
    storage.segmentBytesTotal.state == esObserved and
      storage.segmentBytesTotal.value == 150994944'u64,
    "got " & $storage.segmentBytesTotal.value)
  harness.check("M142", "the upstream WAL volume capacity is read in bytes",
    storage.volumeCapacityBytes.state == esObserved and
      storage.volumeCapacityBytes.value == 2147483648'u64,
    "got " & $storage.volumeCapacityBytes.value)
  # The volume_max of the upstream exposition is a SEGMENT count.
  harness.check("M142", "the upstream volume_max is read as a segment count",
    storage.volumeSegmentCapacity.state == esObserved and
      storage.volumeSegmentCapacity.value == 128'i64,
    "got " & $storage.volumeSegmentCapacity.value)
  # The size of ONE segment is derived from the two published quantities.
  harness.check("M142", "the WAL segment size is derived",
    storage.segmentBytes.state == esObserved and
      storage.segmentBytes.value == 16777216'u64,
    "got " & $storage.segmentBytes.value)
  # The WAL SHARE of the volume capacity. The upstream example yields
  # 7.03125 percent, and the predecessor yielded 117964800 percent.
  harness.check("M142", "the WAL share of the volume is observed",
    storage.share.state == esObserved, "got " & $storage.share.state)
  harness.check("M142", "the WAL share is the documented ratio",
    abs(storage.share.value - 150994944.0 / 2147483648.0) < 1e-9,
    "got " & $storage.share.value)
  harness.check("M142", "the WAL share is below one",
    storage.share.value < 1.0, "got " & $storage.share.value)
  # The filesystem utilisation is a DIFFERENT fact, and the exporter does
  # not publish it.
  harness.check("M142", "the filesystem utilisation is not the WAL share",
    storage.filesystemUtilisation.state != esObserved,
    "the filesystem utilisation was reported as observed")
  harness.check("M142", "the filesystem utilisation is unavailable",
    storage.filesystemUtilisation.state == esUnavailable,
    "got " & $storage.filesystemUtilisation.state)

  # M143 an empty telemetry collection yields no healthy status.
  #
  # The predecessor assessment produced four healthy assessments for an
  # EMPTY collection (M1-F07).
  harness.setCase("telemetry-completeness")
  let cluster = makeCluster(@[
    makeInstance("elephant-1", role = "primary", nodeName = "node-1"),
    makeInstance("elephant-2", nodeName = "node-2"),
    makeInstance("elephant-3", nodeName = "node-3")],
    currentPrimary = "elephant-1", desired = 3)
  var empty: TelemetryCollection
  empty.clusterUid = cluster.identity.clusterUid
  empty.collectionId = "c-empty"
  empty.observedAt = "2026-01-01T00:00:00Z"
  empty.archiveBackend = abNativeBarman
  let emptyAssessment = assessTelemetry(cluster, empty)
  harness.check("M143", "an empty telemetry collection is not complete",
    not emptyAssessment.telemetryComplete,
    "the empty collection was reported as complete")
  harness.check("M143", "an empty telemetry collection yields no healthy replication",
    emptyAssessment.replicationStatus != hsHealthy,
    "got " & $emptyAssessment.replicationStatus)
  harness.check("M143", "an empty telemetry collection yields no healthy archive",
    emptyAssessment.archiveStatus != hsHealthy,
    "got " & $emptyAssessment.archiveStatus)
  harness.check("M143", "an empty telemetry collection yields no healthy storage",
    emptyAssessment.walStorageStatus != hsHealthy,
    "got " & $emptyAssessment.walStorageStatus)
  harness.check("M143", "an empty telemetry collection yields no healthy recoverability",
    emptyAssessment.recoverabilityStatus != hsHealthy,
    "got " & $emptyAssessment.recoverabilityStatus)
  harness.check("M143", "the replication evidence of an empty collection is incomplete",
    not emptyAssessment.replicationEvidenceComplete,
    "the replication evidence was reported as complete")
  harness.check("M143", "the archive evidence of an empty collection is incomplete",
    not emptyAssessment.archiveEvidenceComplete,
    "the archive evidence was reported as complete")
  harness.check("M143", "the storage evidence of an empty collection is incomplete",
    not emptyAssessment.storageEvidenceComplete,
    "the storage evidence was reported as complete")
  # An UNKNOWN archive backend carries no backend specific authority.
  var unknownBackend: TelemetryCollection
  unknownBackend.clusterUid = cluster.identity.clusterUid
  unknownBackend.collectionId = "c-unknown"
  unknownBackend.observedAt = "2026-01-01T00:00:00Z"
  unknownBackend.archiveBackend = abUnknown
  unknownBackend.instances = @[upstream]
  let unknownAssessment = assessTelemetry(cluster, unknownBackend)
  harness.check("M143", "an unknown archive backend yields no archive authority",
    unknownAssessment.archiveStatus != hsHealthy,
    "got " & $unknownAssessment.archiveStatus)
  harness.check("M143", "an unknown archive backend leaves the archive incomplete",
    not unknownAssessment.archiveEvidenceComplete,
    "the archive evidence was reported as complete")

  # M145 a foreign telemetry identity is not bound.
  #
  # The predecessor binding started at "bound" and only cleared the flag
  # on a mismatch, so an unknown instance name was accepted (M1-F05).
  harness.setCase("telemetry-identity")
  var foreign: TelemetryCollection
  foreign.clusterUid = cluster.identity.clusterUid
  foreign.collectionId = "c-foreign"
  foreign.observedAt = "2026-01-01T00:00:00Z"
  foreign.archiveBackend = abNativeBarman
  var foreignInst: InstanceTelemetry
  foreignInst.instanceName = "elephant-9"
  foreignInst.podUid = "uid-pod-elephant-9"
  foreignInst.available = knownFlag(true, TelemetryProvenance(
    clusterUid: cluster.identity.clusterUid, podUid: "uid-pod-elephant-9",
    instanceName: "elephant-9", source: "fixture",
    observedAt: "2026-01-01T00:00:00Z", collectionId: "c-foreign"))
  foreign.instances = @[foreignInst]
  let foreignAssessment = assessTelemetry(cluster, foreign)
  harness.check("M145", "a foreign instance is an identity conflict",
    foreignAssessment.hasFinding(dfTelemetryIdentityConflict),
    "the foreign instance was not reported")
  harness.check("M145", "a foreign instance yields no healthy replication",
    foreignAssessment.replicationStatus != hsHealthy,
    "got " & $foreignAssessment.replicationStatus)
  # A telemetry WITHOUT a Pod UID is not bound either.
  var noUid: TelemetryCollection
  noUid.clusterUid = cluster.identity.clusterUid
  noUid.collectionId = "c-nouid"
  noUid.observedAt = "2026-01-01T00:00:00Z"
  noUid.archiveBackend = abNativeBarman
  var noUidInst: InstanceTelemetry
  noUidInst.instanceName = "elephant-1"
  noUidInst.podUid = ""
  noUidInst.available = knownFlag(true, TelemetryProvenance(
    clusterUid: cluster.identity.clusterUid, podUid: "",
    instanceName: "elephant-1", source: "fixture",
    observedAt: "2026-01-01T00:00:00Z", collectionId: "c-nouid"))
  noUid.instances = @[noUidInst]
  let noUidAssessment = assessTelemetry(cluster, noUid)
  harness.check("M145", "a telemetry without a Pod UID is an identity conflict",
    noUidAssessment.hasFinding(dfTelemetryIdentityConflict),
    "the telemetry without a Pod UID was not reported")
  harness.check("M145", "a telemetry without a Pod UID yields no healthy replication",
    noUidAssessment.replicationStatus != hsHealthy,
    "got " & $noUidAssessment.replicationStatus)

  # M145 a DUPLICATE Pod observation cannot substitute for a MISSING Pod.
  #
  # The predecessor incremented a coverage counter for every accepted
  # telemetry instance, and it incremented the counter BEFORE the duplicate
  # check. A collection that described the SAME Pod twice therefore
  # satisfied the coverage of a cluster whose other Pods were never
  # observed (D-R05).
  harness.setCase("telemetry-identity")
  var duplicateCollection: TelemetryCollection
  duplicateCollection.clusterUid = cluster.identity.clusterUid
  duplicateCollection.collectionId = "c-duplicate"
  duplicateCollection.observedAt = "2026-01-01T00:00:00Z"
  duplicateCollection.archiveBackend = abNativeBarman
  # The SAME Pod is described twice, and the third Pod of the topology is
  # never described at all.
  var duplicateInst: InstanceTelemetry
  duplicateInst.instanceName = "elephant-1"
  duplicateInst.podUid = "uid-pod-elephant-1"
  duplicateInst.available = knownFlag(true, TelemetryProvenance(
    clusterUid: cluster.identity.clusterUid, podUid: "uid-pod-elephant-1",
    instanceName: "elephant-1", source: "fixture",
    observedAt: "2026-01-01T00:00:00Z", collectionId: "c-duplicate"))
  duplicateCollection.instances = @[duplicateInst, duplicateInst]
  establishTelemetry(duplicateCollection, cluster)
  let duplicateAssessment = assessTelemetry(cluster, duplicateCollection)
  harness.check("M145", "a duplicate pod observation is an identity conflict",
    duplicateAssessment.hasFinding(dfTelemetryIdentityConflict),
    "the duplicate was not reported")
  harness.check("M145", "a duplicate pod observation never completes the " &
    "coverage",
    not duplicateAssessment.telemetryComplete,
    "the duplicate completed the coverage")
  harness.check("M145", "a duplicate pod observation yields no healthy " &
    "replication",
    duplicateAssessment.replicationStatus != hsHealthy,
    "the duplicate yielded a healthy replication")

  # M146 the slot owner and the slot consumer are distinct.
  #
  # The predecessor fixture placed the inactive slot in the exposition of
  # the very instance that consumes it (M1-F06).
  harness.setCase("telemetry-identity")
  let body = readFile(fixturesRoot() / "telemetry-slot-retention" /
    "elephant-1.prom")
  let parsed = parseExposition(body)
  let primary = collectInstance(parsed.samples, "elephant-1",
    "uid-pod-elephant-1", "uid-cluster-elephant", "2026-01-01T00:00:00Z",
    "c-slot", "fixture")
  var slotCollection: TelemetryCollection
  slotCollection.clusterUid = "uid-cluster-elephant"
  slotCollection.collectionId = "c-slot"
  slotCollection.observedAt = "2026-01-01T00:00:00Z"
  slotCollection.archiveBackend = abNativeBarman
  # The COLLECTION carries the primary that exposes the slot and the
  # standby that consumes it. The consumer is resolved against the
  # collection, because the consumer is another instance of it (M1-F06).
  var standby: InstanceTelemetry
  standby.instanceName = "elephant-3"
  standby.podUid = "uid-pod-elephant-3"
  slotCollection.instances = @[primary, standby]
  # The consumer resolution is the SHARED one, and it takes the OBSERVED
  # managed slot prefix (B-R14).
  resolveSlotConsumers(slotCollection, ManagedSlotPrefix)
  var ownerFound = false
  var consumerUid = ""
  var consumerName = ""
  for inst in slotCollection.instances:
    for slot in inst.slots:
      if slot.name == "_cnpg_elephant_3":
        ownerFound = true
        consumerUid = slot.consumerPodUid.podUid
        consumerName = slot.consumerPodUid.instanceName
  harness.check("M146", "the managed slot is exposed by the primary",
    ownerFound, "the managed slot was not exposed")
  harness.check("M146", "the managed slot is a managed slot",
    primary.slots.len > 0 and
      primary.slots[0].managed.state == esObserved and
      primary.slots[0].managed.value,
    "the managed status was not established")
  # The CONSUMER is resolved from the naming convention, and it is NOT
  # the instance that exposes the slot.
  harness.check("M146", "the slot consumer is established",
    consumerUid.len > 0, "the consumer was not established")
  harness.check("M146", "the slot consumer is not the reporting instance",
    consumerName != "elephant-1",
    "the consumer was the reporting instance")
  harness.check("M146", "the slot consumer is the named standby",
    consumerName == "elephant-3", "got " & consumerName)
