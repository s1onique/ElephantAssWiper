## The diagnostic vocabulary of Elephant Ass Wiper.
##
## Pure domain module: no adapter, no file, no clock and no network.
##
## The module holds the findings, the severities, the thresholds and the
## detail of ONE diagnostic finding. The vocabulary lives in its own
## module, so that the assessment and the dimension assessment can share
## it without an import cycle (ENG-03).

import ./assessment

proc formatBytes*(value: uint64): string =
  ## Renders a byte quantity with a binary unit.
  ##
  ## The rendered string is PRESENTATION. The byte quantity itself travels
  ## in the machine readable output, so that a consumer never has to parse
  ## a formatted string to recover a quantity (W4).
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
    dfStandbyLocalSlotRetention
      ## A SYNCHRONIZED STANDBY slot that retains WAL locally.
      ##
      ## The operator maintains the synchronized copy of a high
      ## availability slot on a standby, and no local WAL sender consumes
      ## it. Such a slot is therefore normally INACTIVE, and an inactive
      ## standby slot does NOT establish that the designated consumer is
      ## disconnected. It reports a LOCAL retention condition, and it is
      ## never a proof of a consumer failure (W2).
      ##
      ## The predecessor reported the standby copy exactly like the primary
      ## slot, so the assessment could not tell a potential consumer
      ## problem from a local retention condition (W2).
    dfArchiveBacklogObserved
      ## A positive pending archive count.
    dfArchiveFailureObserved
      ## Valid archival failure evidence.
    dfWalStoragePressure
      ## The observed occupancy against the configured policy.
    dfMultipleRetentionConditions
      ## Independent evidence of more than one RETENTION CONDITION.
      ##
      ## The finding reports CONDITIONS and not CAUSES. The collected
      ## evidence establishes that more than one retention condition
      ## holds, and it does not establish which condition CAUSED the WAL
      ## accumulation. The predecessor named the finding
      ## ``MULTIPLE_RETENTION_CAUSES`` and therefore claimed a causality
      ## that the evidence does not carry (B-R13).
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
    ##
    ## Every threshold is ACTUALLY CONSUMED by a rule. A threshold that no
    ## rule reads is a documentation artefact, not a policy (M1-F14).
    replayLagSeconds*: float64
      ## The replay lag above which a replica is reported as lagging.
    flushLagSeconds*: float64
      ## The flush lag above which a replica is reported as lagging.
    replayLagBytes*: uint64
      ## The outstanding WAL distance above which a replica is reported as
      ## lagging.
      ##
      ## The outstanding WAL DISTANCE is a DIFFERENT fact from the lag
      ## time. The lag time describes a recent processing latency and does
      ## not predict the catch-up time (M1-F14).
    slotRetentionBytes*: uint64
      ## The slot retention distance above which a slot is reported as
      ## retaining WAL beyond the configured threshold.
      ##
      ## A slot below this threshold is INFORMATIONAL; a slot above it is
      ## an investigation (M1-F14).
    archiveFailureSeconds*: float64
      ## The time since the last failed archival below which the failure
      ## is reported as CURRENT rather than historical (M1-F08).
    walOccupancyFraction*: float64
      ## The WAL share of the volume capacity above which the storage is
      ## reported as under pressure.
      ##
      ## This is the WAL SHARE, not the filesystem utilisation. The
      ## exporter publishes no free space evidence, so the filesystem
      ## utilisation is a separate, unknown fact (M1-F02).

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
    replicationEvidenceComplete*: bool
      ## The replication evidence is sufficient to establish a health.
    archiveEvidenceComplete*: bool
      ## The archiving evidence is sufficient to establish a health.
    storageEvidenceComplete*: bool
      ## The storage evidence is sufficient to establish a health.
    recoverabilityEvidenceComplete*: bool
      ## The recoverability evidence is sufficient to establish a health.
    replicationStatus*: HealthStatus
    archiveStatus*: HealthStatus
    walStorageStatus*: HealthStatus
    recoverabilityStatus*: HealthStatus
