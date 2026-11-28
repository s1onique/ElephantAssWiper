## CNPG compatibility contract for Elephant Ass Wiper.
##
## Pure domain module: it contains no clock, no adapter and no network access.
##
## The operator changes its semantics between releases. EAW must therefore
## never hardcode an assumption about a CNPG internal that has not been
## verified against the deployed version.
##
## The model is deliberately conservative: an unknown operator version stays
## eligible for conservative observation, but it never yields a positive
## compatibility claim (F07).

import std/strutils

import ./observation

const
  CapabilityDivergence* = "native_divergence_detection"
    ## CNPG 1.31.0 and later report diverged instances natively.
  CapabilityPrimaryLease* = "primary_lease"
    ## The primary Lease is a coordination primitive of the operator.
  CapabilityBootstrapInitContainer* = "bootstrap_init_container"
    ## CNPG 1.31.0 and later bootstrap a replica with an init container
    ## named ``bootstrap-instance`` plus the ``cnpg.io/bootstrapPending``
    ## annotation.
  CapabilityBootstrapJob* = "bootstrap_job"
    ## Earlier releases bootstrap a replica with a traditional Job.

  MinVersionWithDivergence* = "1.31.0"
    ## The first release that reports divergence natively.
  MinVersionWithBootstrapInitContainer* = "1.31.0"
    ## The first release that bootstraps through an init container.

  BootstrapInitContainerName* = "bootstrap-instance"
    ## The documented CNPG 1.31+ bootstrap init container name.
  AnnotationBootstrapPending* = "cnpg.io/bootstrapPending"
    ## The CNPG 1.31+ bootstrap pending annotation.

proc parseVersion*(value: string): (int, int, int) =
  ## Parses a semantic version string into its numeric components.
  ##
  ## An unparsable version yields ``(0, 0, 0)``, which is older than every
  ## known release. The caller must treat that as an unknown version, never
  ## as a positive compatibility claim.
  var parts = value.split(".")
  if parts.len < 2:
    return (0, 0, 0)
  try:
    let major = parseInt(parts[0])
    let minor = parseInt(parts[1])
    var patch = 0
    if parts.len >= 3:
      patch = parseInt(parts[2])
    (major, minor, patch)
  except ValueError:
    (0, 0, 0)

proc versionAtLeast*(value: string, major, minor, patch: int): bool =
  ## True when the version string is at least the given release.
  let (vmaj, vmin, vpat) = parseVersion(value)
  if vmaj == 0 and vmin == 0 and vpat == 0:
    return false
  if vmaj != major:
    return vmaj > major
  if vmin != minor:
    return vmin > minor
  vpat >= patch

proc capabilityForVersion*(operatorVersion: string,
                            capability: string): CapabilitySupport =
  ## Selects the support level of a capability for an operator version.
  ##
  ## An unknown or unparsable operator version yields ``csUnknown`` for every
  ## capability. EAW may then still observe conservatively, but it must not
  ## claim that a capability is present (F07).
  let known = parseVersion(operatorVersion) != (0, 0, 0)
  if not known:
    return CapabilitySupport(capability: capability, support: csUnknown,
      detail: "the deployed operator version is unknown")
  case capability
  of CapabilityDivergence:
    if versionAtLeast(operatorVersion, 1, 31, 0):
      CapabilitySupport(capability: capability, support: csSupported)
    else:
      CapabilitySupport(capability: capability, support: csUnsupported,
        detail: "the deployed operator predates native divergence reporting")
  of CapabilityBootstrapInitContainer:
    if versionAtLeast(operatorVersion, 1, 31, 0):
      CapabilitySupport(capability: capability, support: csSupported)
    else:
      CapabilitySupport(capability: capability, support: csUnsupported,
        detail: "the deployed operator predates the bootstrap init container")
  of CapabilityPrimaryLease:
    CapabilitySupport(capability: capability, support: csSupported)
  of CapabilityBootstrapJob:
    if versionAtLeast(operatorVersion, 1, 31, 0):
      CapabilitySupport(capability: capability, support: csUnsupported,
        detail: "the deployed operator uses the bootstrap init container")
    else:
      CapabilitySupport(capability: capability, support: csSupported)
  else:
    CapabilitySupport(capability: capability, support: csUnknown,
      detail: "the capability is not part of the known compatibility contract")