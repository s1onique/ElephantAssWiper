## The archive authority of Elephant Ass Wiper.
##
## Pure domain module: no adapter, no file, no clock and no network.
##
## The module holds the rules that decide WHICH archive backend produced
## the observed metrics, and whether the observed metrics establish the
## recoverability of the cluster.
##
## The two facts are SEPARATE. A successful base backup does not establish
## that WAL archiving succeeded, and the deprecated native backup metrics
## do not apply to a plugin based backup architecture at all (M1-F08, W4).

import ./observation
import ./telemetry
import ./archive_backend
import ./assessment

type
  ArchiveAuthority* = object
    ## The authority of the archive facts of one cluster.
    complete*: bool
      ## Whether the archive evidence is sufficient to establish a health.
    findings*: seq[string]
      ## The reasons why the archive evidence is incomplete.

proc assessArchiveBackend*(backend: ArchiveBackend): ArchiveAuthority =
  ## The authority of the observed archive backend.
  ##
  ## The native backend and the plugin expose DIFFERENT metrics, so their
  ## readings are never interchangeable (W5).
  ##
  ## An UNKNOWN backend carries NO authority at all: the cluster
  ## configuration was not read, so EAW cannot claim which backend produces
  ## which metric (M1-F08).
  case backend
  of abConflicting:
    result.complete = false
    result.findings.add "the cluster configures more than one archive backend"
  of abUnknown:
    result.complete = false
    result.findings.add "the archive backend of the cluster could not be established"
  of abDisabled:
    result.complete = false
    result.findings.add "the cluster configures no archive backend"
  else:
    result.complete = true

proc assessRecoverability*(backend: ArchiveBackend;
                           instances: seq[InstanceTelemetry]):
                           (HealthStatus, bool, seq[string]) =
  ## The recoverability of the cluster, and whether the evidence for it is
  ## complete.
  ##
  ## The recoverability metrics are DEPRECATED since the operator release
  ## 1.26. They remain ZERO until the first backup completed to the object
  ## store, and they do not apply to a plugin based backup architecture at
  ## all (M1-F08).
  ##
  ## Two observed ZEROS therefore establish NOTHING: a zero is exactly what
  ## the deprecated metric reports before the first backup completed. The
  ## recoverability is established only by a NON-ZERO point that the
  ## configured backend actually produces.
  ##
  ## The three results are (status, complete, reasons).
  var reasons: seq[string] = @[]
  if backend == abBarmanCloudPlugin or backend == abOtherPlugin:
    # The deprecated native backup metrics do not apply to a plugin
    # architecture, so they carry no authority at all.
    reasons.add "the native backup metrics do not apply to a plugin based " &
      "backup architecture"
    return (hsUnknown, false, reasons)
  for inst in instances:
    if inst.firstRecoverabilityPoint.state == esObserved and
       inst.lastAvailableBackup.state == esObserved:
      if inst.firstRecoverabilityPoint.value > 0 and
         inst.lastAvailableBackup.value > 0:
        return (hsHealthy, true, reasons)
      reasons.add "the backup timestamps are zero, which is what the " &
        "deprecated metrics report before the first backup completed"
      return (hsUnknown, false, reasons)
    if inst.firstRecoverabilityPoint.state == esMissing:
      reasons.add "the recoverability point was not reported"
      return (hsUnknown, false, reasons)
  reasons.add "no instance reported a recoverability point"
  (hsUnknown, false, reasons)
