## The findings that the acquisition identity produces.
##
## The validity of an acquisition round is an AUTHORITY in its own right.
## The predecessor represented it with a single ``topologyChanged`` boolean
## whose default was FALSE, and a default of FALSE cannot distinguish "the
## topology did not change" from "the second observation never happened"
## (B-R05).
##
## The findings live in their own module so that the assessment module
## stays within the source length limit. The module is PURE: it reads no
## clock and consults no adapter.

import ./observation
import ./telemetry
import ./telemetry_vocabulary
import ./acquisition_identity

proc acquisitionFindings*(identity: AcquisitionIdentity): seq[DiagnosticDetail] =
  ## The findings that the acquisition identity produces.
  ##
  ## The result is EMPTY when the acquisition is established and
  ## consistent. An EMPTY result is the proof of a consistent acquisition,
  ## and it is never the proof of an incomplete one: the caller decides
  ## what an EMPTY result means (B-R05).
  if identity.validity == avConflicting or identity.topologyChanged:
    for name in identity.replacedPods:
      result.add(DiagnosticDetail(
        finding: dfTelemetryIdentityConflict,
        severity: fsIncomplete,
        instance: name,
        detail: "the Pod of the instance was replaced during the acquisition"))
    if identity.primaryChanged:
      result.add(DiagnosticDetail(
        finding: dfTelemetryIdentityConflict,
        severity: fsIncomplete,
        detail: "the primary of the cluster changed during the acquisition"))
    if identity.clusterChanged:
      result.add(DiagnosticDetail(
        finding: dfTelemetryIdentityConflict,
        severity: fsIncomplete,
        detail: "the identity of the cluster changed during the acquisition"))
  elif identity.validity == avUnavailable:
    # The SECOND observation FAILED. The acquisition was never bounded by a
    # before and an after observation, so the evidence is incomplete
    # (B-R05).
    result.add(DiagnosticDetail(
      finding: dfTelemetryIdentityConflict,
      severity: fsIncomplete,
      detail: "the topology could not be observed again, so the acquisition " &
        "identity is unavailable"))
  elif identity.validity == avUnobserved:
    # The second observation was NEVER PERFORMED. The acquisition carries
    # no identity at all, and it is never a healthy acquisition (B-R05).
    result.add(DiagnosticDetail(
      finding: dfTelemetryIdentityConflict,
      severity: fsIncomplete,
      detail: "the acquisition was not bounded by a second topology " &
        "observation, so its identity is unobserved"))
