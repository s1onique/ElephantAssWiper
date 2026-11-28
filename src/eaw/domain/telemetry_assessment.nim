## The diagnostic assessment of the PostgreSQL telemetry for Elephant Ass
## Wiper.
##
## Pure domain module. The assessment is a deterministic function of the M0
## topology observations and the M1 PostgreSQL telemetry. It reads no clock
## and consults no adapter.
##
## The assessment answers ONE operational question: what does the evidence
## say about the cause of the WAL accumulation? Replication retention and
## archival are distinct mechanisms that can independently cause local WAL
## accumulation, so the findings are kept apart.
##
## The assessment never claims a causal attribution between a particular
## replica and an archive failure, and it never introduces a destructive
## recommendation (W6).

import ./observation
import ./telemetry
import ./telemetry_archive
import ./telemetry_vocabulary
import ./telemetry_dimensions
import ./assessment

export DiagnosticFinding, FindingSeverity, DiagnosticPolicy, DiagnosticDetail, DiagnosticAssessment

proc defaultPolicy*(): DiagnosticPolicy =
  ## The default diagnostic thresholds.
  ##
  ## The values are EXAMPLES of a documented policy, not a universal truth.
  ## A deployment configures its own thresholds (W6).
  DiagnosticPolicy(
    replayLagSeconds: 60.0,
    flushLagSeconds: 60.0,
    replayLagBytes: 1_073_741_824'u64,
    slotRetentionBytes: 1_073_741_824'u64,
    archiveFailureSeconds: 300.0,
    walOccupancyFraction: 0.8)


proc slotRetentionBelongsToLaggingReplica*(inst: InstanceTelemetry;
                                          laggingReplicas: seq[string]): bool =
  ## True when every retaining slot of the instance belongs to a replica
  ## that is itself lagging.
  ##
  ## A slot that retains the WAL of a lagging replica is a SYMPTOM of that
  ## lag: the slot exists because the replica fell behind. It is not an
  ## INDEPENDENT retention mechanism, and it must not be counted as one
  ## (M1-F07, W4).
  ##
  ## An unattributed slot, and a slot of a replica that is not lagging,
  ## are both independent mechanisms.
  var retaining = 0
  var belonging = 0
  for slot in inst.slots:
    if slot.slotType != "physical":
      continue
    if slot.retentionDistance.state != esObserved or
       slot.retentionDistance.value <= 0:
      continue
    inc retaining
    if slot.consumerPodUid.state != esObserved:
      # An UNATTRIBUTED slot is an independent mechanism: the consumer is
      # unknown, so the retention cannot be a symptom of the lag.
      return false
    if slot.consumerPodUid.instanceName notin laggingReplicas:
      return false
    inc belonging
  if retaining == 0:
    return false
  belonging == retaining

proc assessTelemetry*(cluster: ClusterObservation;
                      telemetry: TelemetryCollection;
                      policy: DiagnosticPolicy = defaultPolicy()): DiagnosticAssessment =
  ## Produces the diagnostic assessment of one cluster.
  ##
  ## The findings may COEXIST. A cluster can have a lagging replica AND a
  ## failing archiver, and both are reported. The assessment never claims
  ## that one CAUSED the other (W6).
  var result: DiagnosticAssessment
  result.clusterUid = cluster.identity.clusterUid

  # The identity of the telemetry must match the identity of the cluster.
  # A telemetry collection of another cluster is never consumed (W4).
  if telemetry.clusterUid.len > 0 and cluster.identity.clusterUid.len > 0 and
     telemetry.clusterUid != cluster.identity.clusterUid:
    result.findings.add(DiagnosticDetail(
      finding: dfTelemetryIdentityConflict,
      severity: fsIncomplete,
      detail: "the telemetry was collected for a different cluster"))
    result.telemetryComplete = false
    result.replicationStatus = hsUnknown
    result.archiveStatus = hsUnknown
    result.walStorageStatus = hsUnknown
    result.recoverabilityStatus = hsUnknown
    return result

  var slotFindings = 0
  var archiveFindings = 0
  var replicationFindings = 0
  var incomplete = false
  # The completeness of every dimension is tracked SEPARATELY. A gap in
  # one dimension never conceals a gap in another, and none of them may be
  # established by the ABSENCE of a finding (M1-F07, W4).
  var replicationComplete = true
  var archiveComplete = true
  var storageComplete = true
  var boundInstances = 0
  # The instances whose replication lag was reported above the threshold.
  # A slot that retains the WAL of such an instance is a SYMPTOM of the
  # lag, not an independent retention mechanism (M1-F07, W4).
  var laggingReplicas: seq[string] = @[]
  # The number of instances that the topology expects. The telemetry must
  # cover them, otherwise the evidence is incomplete (M1-F07).
  var expectedInstances = cluster.instances.len

  for inst in telemetry.instances:
    # The telemetry must be BOUND to an owned instance of the observed
    # topology. The binding is POSITIVE: it starts unproven and is earned
    # by a unique owned instance with matching nonempty identities and a
    # consistent source provenance (M1-F05, W3).
    #
    # The predecessor logic started at "bound" and merely cleared the flag
    # on a mismatch. That admitted an unknown instance name, a missing
    # telemetry Pod UID and a missing topology Pod UID alike.
    var bound = false
    var bindingDetail = ""
    var matches = 0
    for observed in cluster.instances:
      if observed.identity.instanceName != inst.instanceName:
        continue
      # The instance must be OWNED by the observed cluster. A foreign Pod
      # is never authoritative.
      #
      # The ownership is carried by the evidence STATE: an observed
      # ownership means that the owner of the Pod is the observed cluster.
      if observed.ownedByCluster.state != esObserved:
        bindingDetail = "the instance is not owned by the observed cluster"
        continue
      inc matches
      # The Pod UID must be known on BOTH sides and must agree. A missing
      # identity is not a matching identity.
      if observed.identity.podRef.uid.len == 0:
        bindingDetail = "the observed Pod carries no UID"
        continue
      if inst.podUid.len == 0:
        bindingDetail = "the telemetry carries no Pod UID"
        continue
      if observed.identity.podRef.uid != inst.podUid:
        bindingDetail = "the telemetry Pod UID differs from the observed Pod UID"
        continue
      bound = true
    if matches > 1:
      # An ambiguous instance name is not authoritative either.
      bound = false
      bindingDetail = "the instance name is ambiguous"
    if not bound:
      result.findings.add(DiagnosticDetail(
        finding: dfTelemetryIdentityConflict,
        severity: fsIncomplete,
        instance: inst.instanceName,
        detail: (if bindingDetail.len > 0: bindingDetail else:
          "the telemetry cannot be bound to an owned instance")))
      incomplete = true
      replicationComplete = false
      archiveComplete = false
      storageComplete = false
      continue

    # The exporter must have answered.
    if inst.available.state == esObserved and not inst.available.value:
      result.findings.add(DiagnosticDetail(
        finding: dfTelemetryIncomplete,
        severity: fsIncomplete,
        instance: inst.instanceName,
        detail: "the metrics exporter did not answer"))
      incomplete = true
      replicationComplete = false
      archiveComplete = false
      storageComplete = false
      continue
    if inst.available.state != esObserved:
      result.findings.add(DiagnosticDetail(
        finding: dfTelemetryIncomplete,
        severity: fsIncomplete,
        instance: inst.instanceName,
        detail: "the metrics exporter could not be reached"))
      incomplete = true
      replicationComplete = false
      archiveComplete = false
      storageComplete = false
      continue

    inc boundInstances

    # The DIMENSIONS of the instance: the replication, the slots, the
    # archiving and the WAL storage. Every dimension reports its own
    # completeness (M1-F07, W4).
    let dimensions = assessInstanceDimensions(inst, policy)
    for finding in dimensions.findings:
      result.findings.add(finding)
    replicationFindings += dimensions.replicationFindings
    slotFindings += dimensions.slotFindings
    archiveFindings += dimensions.archiveFindings
    if not dimensions.replicationComplete:
      incomplete = true
      replicationComplete = false
    if not dimensions.archiveComplete:
      incomplete = true
      archiveComplete = false
    if not dimensions.storageComplete:
      incomplete = true
      storageComplete = false
    if dimensions.lagging and inst.instanceName notin laggingReplicas:
      laggingReplicas.add inst.instanceName

  # The archive backend. The native backend and the plugin expose
  # DIFFERENT metrics, so their readings are never interchangeable (W5).
  #
  # An UNKNOWN backend carries no authority at all: the cluster
  # configuration was not read, so EAW cannot claim which backend produces
  # which metric (M1-F08).
  let backend = assessArchiveBackend(telemetry.archiveBackend)
  for reason in backend.findings:
    result.findings.add(DiagnosticDetail(
      finding: dfTelemetryIncomplete,
      severity: fsIncomplete,
      detail: reason))
  if not backend.complete:
    incomplete = true
    archiveComplete = false

  # The recoverability is a SEPARATE fact. A successful base backup does
  # not establish that WAL archiving succeeded (M116).
  #
  # The recoverability rules live in the archive authority module, so that
  # the deprecated metrics and the backend authority are decided in ONE
  # place (M1-F08).
  let (recoverability, recoverabilityComplete, recoverabilityReasons) =
    assessRecoverability(telemetry.archiveBackend, telemetry.instances)
  for reason in recoverabilityReasons:
    result.findings.add(DiagnosticDetail(
      finding: dfTelemetryIncomplete,
      severity: fsIncomplete,
      detail: reason))

  # The independent causes.
  #
  # MULTIPLE_RETENTION_CAUSES requires GENUINELY DISTINCT retention
  # mechanisms. A slow replica and the slot that RETAINS ITS OWN WAL are
  # two SYMPTOMS of one mechanism: the slot exists because the replica
  # fell behind, and the replica falls behind because the WAL is retained
  # (M1-F07, W4).
  #
  # The mechanisms are counted by their KIND: an archival mechanism and a
  # replication mechanism are distinct; two replication symptoms are not.
  var archivalMechanism = archiveFindings > 0
  var replicationMechanism = false
  var slotMechanism = false
  for inst in telemetry.instances:
    # A slot whose consumer is a REPLICA that is itself lagging is a
    # symptom of the replica lag, not a second mechanism.
    let slotIsReplicaSymptom = slotRetentionBelongsToLaggingReplica(inst,
      laggingReplicas)
    if slotFindings > 0 and not slotIsReplicaSymptom:
      slotMechanism = true
    if replicationFindings > 0:
      replicationMechanism = true
  var mechanismCount = 0
  if archivalMechanism:
    inc mechanismCount
  if replicationMechanism:
    inc mechanismCount
  if slotMechanism:
    inc mechanismCount
  if mechanismCount > 1:
    result.findings.add(DiagnosticDetail(
      finding: dfMultipleRetentionCauses,
      severity: fsInvestigation,
      detail: "independent evidence of more than one retention condition"))

  # The expected instances must be covered. A topology instance that the
  # telemetry does not describe leaves the replication evidence incomplete:
  # a missing replica is not an absent finding (M1-F07, W4).
  if boundInstances < expectedInstances:
    incomplete = true
    replicationComplete = false
    archiveComplete = false
    storageComplete = false
    result.findings.add(DiagnosticDetail(
      finding: dfTelemetryIncomplete,
      severity: fsIncomplete,
      detail: "the telemetry covers " & $boundInstances & " of " &
        $expectedInstances & " observed instances"))

  if incomplete:
    result.findings.add(DiagnosticDetail(
      finding: dfTelemetryIncomplete,
      severity: fsIncomplete,
      detail: "required telemetry evidence is unavailable or unsupported"))

  # The completeness is INDEPENDENT per dimension. The predecessor used a
  # single flag for every dimension, so a missing archive counter left the
  # replication assessment healthy, and an EMPTY collection produced four
  # healthy assessments (M1-F07, W4).
  #
  # The health of a dimension is established from SUFFICIENT POSITIVE
  # EVIDENCE, never from the ABSENCE of a finding.
  # The storage pressure is derived from the findings, so that the status
  # and the finding can never disagree.
  var storagePressure = false
  for entry in result.findings:
    if entry.finding == dfWalStoragePressure:
      storagePressure = true

  result.replicationEvidenceComplete = replicationComplete
  result.archiveEvidenceComplete = archiveComplete
  result.storageEvidenceComplete = storageComplete
  result.recoverabilityEvidenceComplete =
    recoverability == hsHealthy or recoverability == hsDegraded

  result.telemetryComplete = replicationComplete and archiveComplete and
    storageComplete and result.recoverabilityEvidenceComplete
  result.replicationStatus =
    if replicationFindings > 0: hsDegraded
    elif not replicationComplete: hsUnknown
    else: hsHealthy
  result.archiveStatus =
    if archiveFindings > 0: hsDegraded
    elif not archiveComplete: hsUnknown
    else: hsHealthy
  result.walStorageStatus =
    if storagePressure: hsDegraded
    elif not storageComplete: hsUnknown
    else: hsHealthy
  result.recoverabilityStatus = recoverability
  result

proc `$`*(finding: DiagnosticFinding): string =
  case finding
  of dfReplicaLagObserved: "REPLICA_LAG_OBSERVED"
  of dfReplicationDisconnected: "REPLICATION_DISCONNECTED"
  of dfSlotRetentionObserved: "SLOT_RETENTION_OBSERVED"
  of dfInactiveSlotRetainingWal: "INACTIVE_SLOT_RETAINING_WAL"
  of dfArchiveBacklogObserved: "ARCHIVE_BACKLOG_OBSERVED"
  of dfArchiveFailureObserved: "ARCHIVE_FAILURE_OBSERVED"
  of dfWalStoragePressure: "WAL_STORAGE_PRESSURE"
  of dfMultipleRetentionCauses: "MULTIPLE_RETENTION_CAUSES"
  of dfTelemetryIncomplete: "TELEMETRY_INCOMPLETE"
  of dfTelemetryIdentityConflict: "TELEMETRY_IDENTITY_CONFLICT"

proc `$`*(severity: FindingSeverity): string =
  case severity
  of fsInformation: "information"
  of fsInvestigation: "investigation"
  of fsIncomplete: "incomplete"

proc `$`*(backend: ArchiveBackend): string =
  case backend
  of abDisabled: "ARCHIVE_DISABLED"
  of abNativeBarman: "NATIVE_BARMAN"
  of abBarmanCloudPlugin: "BARMAN_CLOUD_PLUGIN"
  of abOtherPlugin: "OTHER_PLUGIN"
  of abConflicting: "CONFLICTING_CONFIGURATION"
  of abUnknown: "UNKNOWN"

proc hasFinding*(assessment: DiagnosticAssessment;
                 finding: DiagnosticFinding): bool =
  ## True when the assessment carries the given finding.
  for entry in assessment.findings:
    if entry.finding == finding:
      return true
  false

proc findingCount*(assessment: DiagnosticAssessment;
                   finding: DiagnosticFinding): int =
  ## The number of times the assessment carries the given finding.
  for entry in assessment.findings:
    if entry.finding == finding:
      inc result
