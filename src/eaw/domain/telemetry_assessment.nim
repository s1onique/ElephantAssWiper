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
import ./lifecycle
import ./assessment

type
  DiagnosticFinding* = enum
    ## The diagnostic findings that EAW can report.
    dfReplicaLagObserved
      ## A valid replica lag observation.
    dfReplicationDisconnected
      ## Authoritative connection-state evidence.
    dfSlotRetentionObserved
      ## A valid physical slot retention distance.
    dfInactiveSlotRetainingWal
      ## An inactive slot with a positive retention distance.
    dfArchiveBacklogObserved
      ## A positive pending archive count.
    dfArchiveFailureObserved
      ## Valid archival failure evidence.
    dfWalStoragePressure
      ## The observed occupancy against the configured policy.
    dfMultipleRetentionCauses
      ## Independent evidence of more than one condition.
    dfTelemetryIncomplete
      ## A required observation is unavailable or unsupported.
    dfTelemetryIdentityConflict
      ## The metric observations cannot be bound to the instance.

  FindingSeverity* = enum
    ## The severity of one finding.
    fsInformation
      ## A fact worth reporting.
    fsInvestigation
      ## A condition that warrants an investigation.
    fsIncomplete
      ## A gap in the evidence.

  DiagnosticPolicy* = object
    ## The configurable diagnostic thresholds.
    ##
    ## Every threshold carries an explicit unit. There is NO universal
    ## replica-lag threshold that automatically equates lag with staleness:
    ## a threshold exceedance is a distinct fact from an observed
    ## underlying failure (W6).
    replayLagSeconds*: float64
      ## The replay lag above which a replica is reported as lagging.
    flushLagSeconds*: float64
      ## The flush lag above which a replica is reported as lagging.
    slotRetentionBytes*: uint64
      ## The slot retention distance above which a slot is reported as
      ## retaining WAL.
    walOccupancyFraction*: float64
      ## The occupied fraction of the WAL volume above which the storage
      ## is reported as under pressure.

  DiagnosticDetail* = object
    ## One diagnostic finding with its evidence.
    finding*: DiagnosticFinding
    severity*: FindingSeverity
    instance*: string
      ## The instance the finding belongs to. Empty for a cluster-wide
      ## finding.
    subject*: string
      ## A short description of the subject, e.g. a slot name.
    detail*: string
      ## A short, sanitized explanation.
    value*: string
      ## The observed value, rendered with its unit.

  DiagnosticAssessment* = object
    ## The complete diagnostic assessment of one cluster.
    clusterUid*: string
    findings*: seq[DiagnosticDetail]
    telemetryComplete*: bool
      ## Every required observation was collected.
    replicationStatus*: HealthStatus
    archiveStatus*: HealthStatus
    walStorageStatus*: HealthStatus
    recoverabilityStatus*: HealthStatus

proc defaultPolicy*(): DiagnosticPolicy =
  ## The default diagnostic thresholds.
  ##
  ## The values are EXAMPLES of a documented policy, not a universal truth.
  ## A deployment configures its own thresholds (W6).
  DiagnosticPolicy(
    replayLagSeconds: 60.0,
    flushLagSeconds: 60.0,
    slotRetentionBytes: 1_073_741_824'u64,
    walOccupancyFraction: 0.8)

proc formatBytes(value: uint64): string =
  ## Renders a byte quantity with a binary unit.
  if value >= 1_099_511_627_776'u64:
    $(value div 1_099_511_627_776'u64) & " TiB"
  elif value >= 1_073_741_824'u64:
    $(value div 1_073_741_824'u64) & " GiB"
  elif value >= 1_048_576'u64:
    $(value div 1_048_576'u64) & " MiB"
  elif value >= 1024'u64:
    $(value div 1024'u64) & " KiB"
  else:
    $value & " B"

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

  for inst in telemetry.instances:
    # The Pod UID must match the observed Pod. An observation that cannot be
    # bound to an instance is an identity conflict, never an observation
    # (W4, M113).
    var bound = true
    for observed in cluster.instances:
      if observed.identity.instanceName != inst.instanceName:
        continue
      if observed.identity.podRef.uid.len > 0 and inst.podUid.len > 0 and
         observed.identity.podRef.uid != inst.podUid:
        bound = false
    if not bound:
      result.findings.add(DiagnosticDetail(
        finding: dfTelemetryIdentityConflict,
        severity: fsIncomplete,
        instance: inst.instanceName,
        detail: "the telemetry cannot be bound to the observed pod"))
      incomplete = true
      continue

    # The exporter must have answered.
    if inst.available.state == esObserved and not inst.available.value:
      result.findings.add(DiagnosticDetail(
        finding: dfTelemetryIncomplete,
        severity: fsIncomplete,
        instance: inst.instanceName,
        detail: "the metrics exporter did not answer"))
      incomplete = true
      continue
    if inst.available.state != esObserved:
      result.findings.add(DiagnosticDetail(
        finding: dfTelemetryIncomplete,
        severity: fsIncomplete,
        instance: inst.instanceName,
        detail: "the metrics exporter could not be reached"))
      incomplete = true
      continue

    # The replication dimensions.
    #
    # The SENDER dimensions are exposed by the primary only, and they
    # describe the STANDBY. A primary therefore legitimately has no sender
    # dimensions of its own, and their absence is not a gap in the
    # evidence (W4).
    let isStandby = inst.inRecovery.isKnown and inst.inRecovery.value
    if isStandby:
      if inst.replayLag.state == esObserved and
         inst.replayLag.value > policy.replayLagSeconds:
        result.findings.add(DiagnosticDetail(
          finding: dfReplicaLagObserved,
          severity: fsInvestigation,
          instance: inst.instanceName,
          detail: "the replica reported a replay lag above the threshold",
          value: $inst.replayLag.value & " s"))
        inc replicationFindings
      elif inst.replayLag.state != esObserved:
        incomplete = true
      if inst.flushLag.state == esObserved and
         inst.flushLag.value > policy.flushLagSeconds:
        result.findings.add(DiagnosticDetail(
          finding: dfReplicaLagObserved,
          severity: fsInvestigation,
          instance: inst.instanceName,
          detail: "the replica reported a flush lag above the threshold",
          value: $inst.flushLag.value & " s"))
        inc replicationFindings
    elif inst.inRecovery.state != esObserved:
      incomplete = true
    # The receiver state. A WAL receiver only exists on a STANDBY, so the
    # check applies to the instances that are in recovery. A primary that
    # reports no WAL receiver is NOT a disconnected replica (W6).
    if inst.inRecovery.isKnown and inst.inRecovery.value and
       inst.walReceiverUp.state == esObserved and not inst.walReceiverUp.value:
      result.findings.add(DiagnosticDetail(
        finding: dfReplicationDisconnected,
        severity: fsInvestigation,
        instance: inst.instanceName,
        detail: "the WAL receiver is not running"))
      inc replicationFindings

    # The slot retention. A LOGICAL slot is never attributed to a replica.
    for slot in inst.slots:
      if slot.slotType != "physical":
        continue
      if slot.retentionDistance.state == esObserved and
         slot.retentionDistance.value > 0:
        result.findings.add(DiagnosticDetail(
          finding: dfSlotRetentionObserved,
          severity: fsInvestigation,
          instance: inst.instanceName,
          subject: slot.name,
          detail: "the slot retains WAL",
          value: formatBytes(slot.retentionDistance.value)))
        inc slotFindings
        if slot.active.state == esObserved and not slot.active.value:
          result.findings.add(DiagnosticDetail(
            finding: dfInactiveSlotRetainingWal,
            severity: fsInvestigation,
            instance: inst.instanceName,
            subject: slot.name,
            detail: "the slot is inactive and still retains WAL",
            value: formatBytes(slot.retentionDistance.value)))
          inc slotFindings
      elif slot.retentionDistance.state != esObserved:
        incomplete = true

    # The archive dimensions.
    if inst.pendingArchiveCount.state == esObserved and
       inst.pendingArchiveCount.value > 0:
      result.findings.add(DiagnosticDetail(
        finding: dfArchiveBacklogObserved,
        severity: fsInvestigation,
        instance: inst.instanceName,
        detail: "completed WAL segments are awaiting archival",
        value: $inst.pendingArchiveCount.value & " segments"))
      inc archiveFindings
    if inst.failedArchiveCount.state == esObserved and
       inst.failedArchiveCount.value > 0:
      result.findings.add(DiagnosticDetail(
        finding: dfArchiveFailureObserved,
        severity: fsInvestigation,
        instance: inst.instanceName,
        detail: "the archiver reported failed attempts",
        value: $inst.failedArchiveCount.value & " attempts"))
      inc archiveFindings

    # The WAL storage pressure.
    if inst.walOccupancy.state == esObserved and
       inst.walCapacity.state == esObserved and
       inst.walCapacity.value > 0:
      let fraction = float64(inst.walOccupancy.value) /
                     float64(inst.walCapacity.value)
      if fraction >= policy.walOccupancyFraction:
        result.findings.add(DiagnosticDetail(
          finding: dfWalStoragePressure,
          severity: fsInvestigation,
          instance: inst.instanceName,
          detail: "the observed WAL occupancy exceeds the configured policy",
          value: formatBytes(inst.walOccupancy.value) & " of " &
            formatBytes(inst.walCapacity.value)))
    elif inst.walOccupancy.state != esObserved:
      incomplete = true

  # The archive backend. The native backend and the plugin expose
  # DIFFERENT metrics, so their readings are never interchangeable (W5).
  if telemetry.archiveBackend == abConflicting:
    result.findings.add(DiagnosticDetail(
      finding: dfTelemetryIncomplete,
      severity: fsIncomplete,
      detail: "the cluster configures more than one archive backend"))
    incomplete = true

  # The recoverability is a SEPARATE fact. A successful base backup does
  # not establish that WAL archiving succeeded (M116).
  var recoverability = hsUnknown
  for inst in telemetry.instances:
    if inst.firstRecoverabilityPoint.state == esObserved and
       inst.lastAvailableBackup.state == esObserved:
      recoverability = hsHealthy
      break
    if inst.firstRecoverabilityPoint.state == esMissing:
      recoverability = hsUnknown
      break

  # The independent causes.
  if slotFindings > 0 and archiveFindings > 0:
    result.findings.add(DiagnosticDetail(
      finding: dfMultipleRetentionCauses,
      severity: fsInvestigation,
      detail: "independent evidence of more than one retention condition"))
  if replicationFindings > 0 and slotFindings > 0:
    result.findings.add(DiagnosticDetail(
      finding: dfMultipleRetentionCauses,
      severity: fsInvestigation,
      detail: "independent evidence of more than one retention condition"))

  if incomplete:
    result.findings.add(DiagnosticDetail(
      finding: dfTelemetryIncomplete,
      severity: fsIncomplete,
      detail: "required telemetry evidence is unavailable or unsupported"))

  result.telemetryComplete = not incomplete
  result.replicationStatus =
    if replicationFindings > 0: hsDegraded
    elif incomplete: hsUnknown
    else: hsHealthy
  result.archiveStatus =
    if archiveFindings > 0: hsDegraded
    elif incomplete: hsUnknown
    else: hsHealthy
  var storagePressure = false
  for entry in result.findings:
    if entry.finding == dfWalStoragePressure:
      storagePressure = true
  result.walStorageStatus =
    if storagePressure: hsDegraded
    elif incomplete: hsUnknown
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
