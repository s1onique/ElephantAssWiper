## The per-instance dimensions of the Elephant Ass Wiper assessment.
##
## Pure domain module: no adapter, no file, no clock and no network.
##
## The module holds the assessment of the DIMENSIONS of one observed
## instance: the replication, the slot retention, the archiving and the WAL
## storage. Every dimension is assessed on its own, and every dimension
## reports its OWN completeness: a gap in one dimension never conceals a
## gap in another (M1-F07, W4).
##
## The module is a separate one because the assessment of a cluster is
## large, and the source length limit keeps the two apart (ENG-03).

import ./observation
import ./telemetry
import ./telemetry_vocabulary
import ./slot_retention

type
  DimensionAssessment* = object
    ## The assessment of the dimensions of ONE instance.
    findings*: seq[DiagnosticDetail]
      ## The findings of every dimension of the instance.
    replicationFindings*: int
      ## The number of replication findings.
    slotFindings*: int
      ## The number of slot retention findings.
    archiveFindings*: int
      ## The number of archiving findings.
    replicationComplete*: bool
      ## Whether the replication evidence is sufficient.
    archiveComplete*: bool
      ## Whether the archiving evidence is sufficient.
    storageComplete*: bool
      ## Whether the storage evidence is sufficient.
    lagging*: bool
      ## Whether the instance reported a replication lag above the
      ## threshold.

proc slotFindingsOf*(inst: InstanceTelemetry): int =
  ## The number of slot retention findings of ONE instance.
  ##
  ## The count is PER INSTANCE. The cluster global counter must never
  ## decide the condition of one instance: the predecessor consulted the
  ## global counters inside the per instance loop, so the retention of one
  ## instance could mask or manufacture the condition of another
  ## (B-R13).
  var count = 0
  for slot in inst.slots:
    if slot.retentionDistance.state != esObserved:
      continue
    if slot.retentionDistance.value <= 0:
      continue
    inc count
  count

proc replicationFindingsOf*(inst: InstanceTelemetry): int =
  ## The number of replication findings of ONE instance.
  ##
  ## The count is PER INSTANCE, for the same reason as the slot count
  ## (B-R13).
  var count = 0
  if inst.replayLag.state == esObserved and
     inst.replayLag.value > 0:
    inc count
  if inst.flushLag.state == esObserved and
     inst.flushLag.value > 0:
    inc count
  if inst.replayLagBytes.state == esObserved and
     inst.replayLagBytes.value > 0:
    inc count
  count

proc assessInstanceDimensions*(inst: InstanceTelemetry;
                               policy: DiagnosticPolicy): DimensionAssessment =
  ## Assesses the dimensions of one observed instance.
  ##
  ## The findings may COEXIST. An instance can have a lagging replica AND
  ## a failing archiver, and both are reported. The assessment never claims
  ## that one CAUSED the other (W6).
  var result: DimensionAssessment
  result.replicationComplete = true
  result.archiveComplete = true
  result.storageComplete = true
  # The replication dimensions.
  #
  # The SENDER dimensions are exposed by the primary only, and they
  # describe the STANDBY. A primary therefore legitimately has no sender
  # dimensions of its own, and their absence is not a gap in the
  # evidence (W4).
  #
  # A STANDBY must report its recovery role and its WAL receiver state.
  # A missing role is a gap in the replication evidence (M1-F07, M1-F14).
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
      inc result.replicationFindings
      result.lagging = true
    elif inst.replayLag.state != esObserved:
      # The replay lag column of ``pg_stat_replication`` can be NULL on
      # an idle system, so an absent lag is NOT an observed zero (M1-F14).
      result.replicationComplete = false
    if inst.flushLag.state == esObserved and
       inst.flushLag.value > policy.flushLagSeconds:
      result.findings.add(DiagnosticDetail(
        finding: dfReplicaLagObserved,
        severity: fsInvestigation,
        instance: inst.instanceName,
        detail: "the replica reported a flush lag above the threshold",
        value: $inst.flushLag.value & " s"))
      inc result.replicationFindings
      # The instance is LAGGING. The predecessor entered the instance into
      # the lagging set ONLY when the replay TIME exceeded its threshold,
      # so a replica that lagged in FLUSH TIME or in BYTE DISTANCE alone
      # never entered the set, and the slot that retained its own WAL was
      # then counted as an independent condition (B-R13).
      result.lagging = true
    # The OUTSTANDING WAL DISTANCE is a DIFFERENT fact from the lag time.
    # The lag time describes a recent processing latency; it does not
    # predict the catch-up time. The distance is the outstanding WAL
    # (M1-F14).
    if inst.replayLagBytes.state == esObserved and
       inst.replayLagBytes.value > policy.replayLagBytes:
      result.findings.add(DiagnosticDetail(
        finding: dfReplicaLagObserved,
        severity: fsInvestigation,
        instance: inst.instanceName,
        detail: "the replica reported an outstanding WAL distance above the threshold",
        value: formatBytes(inst.replayLagBytes.value)))
      inc result.replicationFindings
      # The instance is LAGGING, for the same reason as the flush lag
      # (B-R13).
      result.lagging = true
    # The WAL receiver state is REQUIRED for a standby. An absent
    # receiver state is a gap in the replication evidence (M1-F07).
    if inst.walReceiverUp.state != esObserved:
      result.replicationComplete = false
  elif inst.inRecovery.state != esObserved:
    result.replicationComplete = false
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
    inc result.replicationFindings

  # The slot retention. A LOGICAL slot is never attributed to a replica.
  #
  # The slot OWNER is the instance that exposes the slot, and the slot
  # CONSUMER is the standby that uses it. The finding reports BOTH, and
  # an UNATTRIBUTED slot is reported as a retention whose consumer is
  # unknown (M1-F06, W4).
  for slot in inst.slots:
    # A LOGICAL slot retains WAL as well. The predecessor discarded every
    # logical slot, so the retention of a logical slot was never reported
    # at all (B-R14). The logical slot is reported as a retention, and it
    # is NEVER attributed to a CNPG standby: a logical slot belongs to a
    # subscriber, not to a replica.
    if slot.retentionDistance.state == esObserved and
       slot.retentionDistance.value > 0:
      # The threshold is APPLIED. A slot that retains less than the
      # configured distance is INFORMATIONAL, not an investigation
      # (M1-F14).
      let aboveThreshold = slot.retentionDistance.value >
        policy.slotRetentionBytes
      let severity = if aboveThreshold: fsInvestigation else: fsInformation
      # A LOGICAL slot has no CNPG standby consumer, and the report
      # therefore never names one (B-R14).
      let consumer = if slot.slotType == "physical" and
         slot.consumerPodUid.state == esObserved:
        slot.consumerPodUid.instanceName else: "unknown"
      result.findings.add(DiagnosticDetail(
        finding: dfSlotRetentionObserved,
        severity: severity,
        instance: inst.instanceName,
        subject: slot.name,
        detail: (if aboveThreshold:
          "the slot retains WAL above the configured threshold"
        else:
          "the slot retains WAL within the configured threshold"),
        value: formatBytes(slot.retentionDistance.value) & " consumed by " &
          consumer))
      inc result.slotFindings
      if slot.active.state == esObserved and not slot.active.value and
         aboveThreshold:
        if slot.relationship == srStandbyHA:
          # The SYNCHRONIZED STANDBY copy. Such a slot is normally
          # INACTIVE, because no local WAL sender consumes it, and the
          # operator maintains it for a potential promotion. An inactive
          # standby slot is therefore a LOCAL retention condition, and it
          # is NEVER a proof that the designated consumer is
          # disconnected (W2).
          #
          # The predecessor reported the standby copy exactly like the
          # primary slot, so the assessment could not tell a potential
          # consumer problem from a local retention condition.
          result.findings.add(DiagnosticDetail(
            finding: dfStandbyLocalSlotRetention,
            severity: fsInvestigation,
            instance: inst.instanceName,
            subject: slot.name,
            detail: "the synchronized standby slot is inactive and retains " &
              "WAL locally",
            value: formatBytes(slot.retentionDistance.value)))
        else:
          # An inactive slot that retains a significant distance warrants
          # an investigation. An inactive slot that retains a normal
          # distance does not (M1-F14).
          #
          # The finding is reported for the slots whose relationship
          # leaves the consumer DISCONNECTED a possibility: the PRIMARY
          # high availability slot and the slots whose relationship could
          # not be established. A standby copy is reported separately
          # (W2).
          result.findings.add(DiagnosticDetail(
            finding: dfInactiveSlotRetainingWal,
            severity: fsInvestigation,
            instance: inst.instanceName,
            subject: slot.name,
            detail: "the slot is inactive and still retains WAL",
            value: formatBytes(slot.retentionDistance.value)))
        inc result.slotFindings
    elif slot.retentionDistance.state != esObserved:
      result.replicationComplete = false

  # The archive dimensions.
  #
  # The archiving evidence is INDEPENDENT of the replication evidence: a
  # missing archive counter leaves the archive assessment UNKNOWN, and
  # the replication assessment is unaffected (M1-F07).
  #
  # The archive BACKLOG is a CURRENT fact: the ``.ready`` files that
  # await archival right now.
  if inst.pendingArchiveCount.state == esObserved and
     inst.pendingArchiveCount.value > 0:
    result.findings.add(DiagnosticDetail(
      finding: dfArchiveBacklogObserved,
      severity: fsInvestigation,
      instance: inst.instanceName,
      detail: "completed WAL segments are awaiting archival",
      value: $inst.pendingArchiveCount.value & " segments"))
    inc result.archiveFindings
  elif inst.pendingArchiveCount.state != esObserved:
    result.archiveComplete = false
  # The failure counter is a HISTORICAL fact. It counts the failures
  # within the current statistics epoch of PostgreSQL. A nonzero counter
  # therefore reports that failures were RECORDED; it does not report
  # that archiving is failing NOW, and it must never make the archiving
  # permanently degraded (M1-F08).
  #
  # The CURRENT evidence of a failure is the time since the last failed
  # archival, which the upstream exporter publishes as
  # ``seconds_since_last_failure``.
  if inst.failedArchiveCount.state == esObserved and
     inst.failedArchiveCount.value > 0:
    result.findings.add(DiagnosticDetail(
      finding: dfArchiveFailureObserved,
      severity: fsInformation,
      instance: inst.instanceName,
      detail: "the archiver recorded failed attempts in the current statistics epoch",
      value: $inst.failedArchiveCount.value & " attempts"))
    # The counter is the ARCHIVE counter. The predecessor incremented the
    # SLOT counter here, so an archival failure was counted as a
    # replication slot retention, and the assessment could report two
    # independent retention mechanisms where only one existed (B-R13).
    inc result.archiveFindings
  elif inst.failedArchiveCount.state != esObserved:
    result.archiveComplete = false
  # The time since the last FAILED archival is the CURRENT evidence.
  if inst.secondsSinceLastArchiveFailure.state == esObserved and
     inst.secondsSinceLastArchiveFailure.value >= 0 and
     inst.secondsSinceLastArchiveFailure.value < policy.archiveFailureSeconds:
    result.findings.add(DiagnosticDetail(
      finding: dfArchiveFailureObserved,
      severity: fsInvestigation,
      instance: inst.instanceName,
      detail: "an archival failure was recorded recently",
      value: $inst.secondsSinceLastArchiveFailure.value & " s"))
    inc result.archiveFindings
  # The time since the last SUCCESSFUL archival is the positive evidence
  # of a working archiver. Without it the archiving is UNKNOWN (M1-F07).
  if inst.secondsSinceLastArchive.state != esObserved:
    result.archiveComplete = false

  # The WAL storage pressure.
  #
  # The pressure is the WAL SHARE of the volume capacity. It is NOT the
  # filesystem utilisation, which the exporter does not publish
  # (M1-F02). The share exists only when both of its byte operands were
  # observed; a missing operand leaves the ratio UNKNOWN, never zero.
  if inst.walStorage.share.state == esObserved and
     inst.walStorage.share.value >= policy.walOccupancyFraction:
    result.findings.add(DiagnosticDetail(
      finding: dfWalStoragePressure,
      severity: fsInvestigation,
      instance: inst.instanceName,
      detail: "the observed WAL share of the volume exceeds the configured policy",
      value: formatBytes(inst.walStorage.segmentBytesTotal.value) & " of " &
        formatBytes(inst.walStorage.volumeCapacityBytes.value)))
  elif inst.walStorage.share.state != esObserved:
    # The storage evidence is INCOMPLETE. A missing operand means that
    # the storage could not be established, and the predecessor reported
    # the gap as a finding while leaving the completeness flag set, so
    # the assessment could report missing storage evidence and healthy
    # storage at the same time (B-R12).
    result.storageComplete = false
    result.findings.add(DiagnosticDetail(
      finding: dfTelemetryIncomplete,
      severity: fsIncomplete,
      instance: inst.instanceName,
      detail: "the WAL share of the volume could not be established"))

  # The result is returned EXPLICITLY. A proc whose last expression is a
  # call that returns nothing would otherwise leave the implicit result at
  # its zero value, and every completeness flag would read as false.
  result
