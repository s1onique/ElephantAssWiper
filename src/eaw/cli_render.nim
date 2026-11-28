## The rendering of the observation documents of Elephant Ass Wiper.
##
## The module holds the rendering of the machine readable and the human
## readable documents. The rendering is a separate concern from the
## collection and the assessment, and the source length limit keeps it in
## its own module (ENG-03).
##
## The machine readable output is ONE document. The predecessor wrote the
## observation document and then a SEPARATE document per diagnostic
## assessment, so a consumer could not parse the output as a single JSON
## document (M1-F13).

import std/[json, strutils]

import ./domain/identity
import ./domain/observation
import ./domain/lifecycle
import ./domain/assessment
import ./domain/telemetry_assessment

const
  Version* = "0.1.0-dev"
  SchemaVersion* = "eaw.observation/v3"
    ## The version of the machine readable observation document.
    ##
    ## The version was bumped because the document now carries the
    ## diagnostic assessments INSIDE the envelope: the predecessor wrote
    ## them as SEPARATE documents, so the output was not one JSON document
    ## (M1-F13).

proc instanceJson*(assessment: InstanceAssessment): JsonNode =
  ## Serialises one instance assessment.
  result = newJObject()
  result["name"] = %assessment.name
  result["role"] = %($assessment.role)
  if assessment.readinessKnown:
    result["ready"] = %assessment.ready
  else:
    result["ready"] = newJNull()
  result["fenced"] = %assessment.fenced
  result["diverged"] = %assessment.diverged
  result["node"] = %assessment.node
  result["pod_uid"] = %assessment.podUid
  result["ownership"] = %($assessment.ownedByCluster)

proc clusterJson*(assessment: ClusterAssessment): JsonNode =
  ## Serialises one cluster assessment.
  result = newJObject()
  result["namespace"] = %assessment.namespace
  result["name"] = %assessment.name
  result["cluster_uid"] = %assessment.clusterUid
  result["generation"] = %assessment.generation
  result["resource_version"] = %assessment.resourceVersion
  result["operator_version"] = %assessment.operatorVersion
  result["source"] = %($assessment.source)
  result["context"] = %assessment.contextName
  result["observed_at"] = %assessment.observedAt
  result["lifecycle"] = %($assessment.lifecycle)
  result["verdict"] = %assessment.verdict.verdictName
  result["topology_status"] = %assessment.topologyStatus.healthName
  result["replication_status"] = %assessment.replicationStatus.healthName
  result["archive_status"] = %assessment.archiveStatus.healthName
  result["evidence_complete"] = %assessment.evidenceComplete
  result["topology_evidence_complete"] = %assessment.topologyEvidenceComplete
  result["replication_evidence_complete"] = %assessment.replicationEvidenceComplete
  result["archive_evidence_complete"] = %assessment.archiveEvidenceComplete
  result["observation_complete"] = %assessment.observationComplete
  result["desired_instances"] = %assessment.desiredInstances
  result["observed_instances"] = %assessment.observedInstances
  result["ready_instances"] = %assessment.readyInstances
  result["current_primary"] = %assessment.currentPrimary
  result["target_primary"] = %assessment.targetPrimary
  var instances = newJArray()
  for inst in assessment.instances:
    instances.add(inst.instanceJson)
  result["instances"] = instances
  var findings = newJArray()
  for finding in assessment.findings:
    findings.add(%finding)
  result["findings"] = findings
  var warnings = newJArray()
  for warning in assessment.warnings:
    warnings.add(%warning)
  result["warnings"] = warnings

proc diagnosticJson*(assessment: DiagnosticAssessment): JsonNode =
  ## Serialises one diagnostic assessment.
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

proc renderJson*(assessments: seq[ClusterAssessment],
                 warnings: seq[string],
                 errors: seq[string],
                 diagnostics: seq[DiagnosticAssessment] = @[]): string =
  ## Renders the machine readable observation document.
  ##
  ## The output is ONE document. The predecessor wrote the observation
  ## document and then a SEPARATE document per diagnostic assessment, so a
  ## consumer could not parse the output as a single JSON document
  ## (M1-F13).
  ##
  ## The envelope carries the diagnostics INSIDE the document, and it
  ## carries the version of the schema that describes it.
  var root = newJObject()
  root["schema_version"] = %SchemaVersion
  root["tool_version"] = %Version
  var clusters = newJArray()
  for assessment in assessments:
    clusters.add(assessment.clusterJson)
  root["clusters"] = clusters
  var diagnosticsArray = newJArray()
  for diagnostic in diagnostics:
    diagnosticsArray.add(diagnosticJson(diagnostic))
  root["diagnostics"] = diagnosticsArray
  var warnArray = newJArray()
  for warning in warnings:
    warnArray.add(%warning)
  root["warnings"] = warnArray
  var errArray = newJArray()
  for err in errors:
    errArray.add(%err)
  root["errors"] = errArray
  $root

proc renderHuman*(assessments: seq[ClusterAssessment],
                  warnings: seq[string],
                  errors: seq[string]): string =
  ## Renders the human readable observation report.
  var lines: seq[string] = @[]
  lines.add("Elephant Ass Wiper v" & Version)
  lines.add("")
  for assessment in assessments:
    lines.add("Cluster:      " & assessment.namespace & "/" & assessment.name)
    lines.add("Desired:      " & $assessment.desiredInstances & " instances")
    lines.add("Observed:     " & $assessment.observedInstances & " instances")
    lines.add("Ready:        " & $assessment.readyInstances & " instances")
    if assessment.currentPrimary.len > 0:
      lines.add("Primary:      " & assessment.currentPrimary)
    else:
      lines.add("Primary:      UNKNOWN")
    lines.add("Lifecycle:    " & $assessment.lifecycle)
    lines.add("")
    for inst in assessment.instances:
      lines.add(inst.name)
      lines.add("")
      let readiness =
        if not inst.readinessKnown: "UNKNOWN"
        elif inst.ready: "READY"
        else: "NOT READY"
      lines.add($inst.role & " · " & readiness)
      lines.add("")
    lines.add("Topology health:    " & assessment.topologyStatus.healthName.toUpperAscii)
    lines.add("Replication health: " & assessment.replicationStatus.healthName.toUpperAscii)
    lines.add("Archive health:     " & assessment.archiveStatus.healthName.toUpperAscii)
    lines.add("Topology evidence:  " &
      (if assessment.topologyEvidenceComplete: "COMPLETE" else: "PARTIAL"))
    lines.add("Replication evidence: " &
      (if assessment.replicationEvidenceComplete: "COMPLETE" else: "PARTIAL"))
    lines.add("Archive evidence:   " &
      (if assessment.archiveEvidenceComplete: "COMPLETE" else: "PARTIAL"))
    lines.add("Observation:        " &
      (if assessment.observationComplete: "COMPLETE" else: "PARTIAL"))
    lines.add("Verdict:            " & assessment.verdict.verdictName.toUpperAscii)
    lines.add("")
  if warnings.len > 0:
    lines.add("Findings:")
    for warning in warnings:
      lines.add("  - " & warning)
    lines.add("")
  if errors.len > 0:
    lines.add("Errors:")
    for err in errors:
      lines.add("  - " & err)
    lines.add("")
  lines.join("\n")
