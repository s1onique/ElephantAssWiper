## The rendering of the diagnostic assessment for Elephant Ass Wiper.
##
## The rendering is presentation only: it never interprets the findings and
## it never introduces a recommendation. The machine readable output is
## deterministic, so that the same observation always yields the same
## document (W7).

import std/[json, strutils]

import ./domain/assessment
import ./domain/telemetry_assessment

proc diagnosticJson*(assessment: DiagnosticAssessment): JsonNode =
  ## Serialises one diagnostic assessment.
  ##
  ## The document carries the status of every dimension and the complete
  ## list of findings. It never carries a recommendation: EAW does not act.
  result = newJObject()
  result["cluster_uid"] = %assessment.clusterUid
  result["telemetry_complete"] = %assessment.telemetryComplete
  result["replication_status"] = %assessment.replicationStatus.healthName
  result["archive_status"] = %assessment.archiveStatus.healthName
  result["wal_storage_status"] = %assessment.walStorageStatus.healthName
  result["recoverability_status"] = %assessment.recoverabilityStatus.healthName
  var findings = newJArray()
  for finding in assessment.findings:
    var node = newJObject()
    node["finding"] = %($finding.finding)
    node["severity"] = %($finding.severity)
    node["instance"] = %finding.instance
    node["subject"] = %finding.subject
    node["detail"] = %finding.detail
    node["value"] = %finding.value
    findings.add(node)
  result["findings"] = findings

proc renderDiagnosticHuman*(assessment: DiagnosticAssessment): string =
  ## Renders the human readable diagnostic report of one cluster.
  ##
  ## The report names the finding, the subject that it belongs to and the
  ## observed value. It never names a destructive action.
  var lines: seq[string] = @[]
  lines.add("Diagnostic findings")
  lines.add("")
  if assessment.findings.len == 0:
    lines.add("  no diagnostic finding")
    lines.add("")
    return lines.join("\n")
  for finding in assessment.findings:
    lines.add("**" & $finding.finding & "**")
    var where = ""
    if finding.instance.len > 0:
      where = finding.instance
    if finding.subject.len > 0:
      if where.len > 0:
        where = where & " · " & finding.subject
      else:
        where = finding.subject
    if where.len > 0:
      lines.add("  " & where)
    if finding.value.len > 0:
      lines.add("  " & finding.value)
    lines.add("  " & finding.detail)
    lines.add("")
  lines.join("\n")
