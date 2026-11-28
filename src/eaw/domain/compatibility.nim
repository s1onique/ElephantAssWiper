## CNPG compatibility contract for Elephant Ass Wiper.
##
## Pure domain module: it contains no clock, no adapter and no network access.
##
## The operator changes its semantics between releases. EAW must therefore
## never hardcode an assumption about a CNPG internal that has not been
## verified against the deployed version.
##
## The model is a small, EXPLICIT compatibility matrix. Every entry names a
## release family that the project's own research actually read. A release
## that is not in the matrix yields ``csUnknown`` for every capability: a
## numerically higher version is NOT evidence that a behaviour is known
## (R10).
##
## The three notions of version stay distinct: the DOCUMENTED version
## family that EAW read, the OBSERVED version that the operator reports, and
## the QUALIFIED version that the offline fixtures were verified against
## (R10).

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
  CapabilityReplicaRebuildAnnotation* = "replica_rebuild_annotation"
    ## The ``alpha.cnpg.io/unrecoverable`` annotation was introduced in
    ## CNPG 1.28.0.

  BootstrapInitContainerName* = "bootstrap-instance"
    ## The documented CNPG 1.31+ bootstrap init container name.
  AnnotationBootstrapPending* = "cnpg.io/bootstrapPending"
    ## The CNPG 1.31+ bootstrap pending annotation.

  # The researched release families. The matrix in
  # ``docs/cnpg-compatibility.md`` names the upstream source of each one.
  ResearchedVersions* = ["1.27", "1.28", "1.29", "1.30", "1.31"]
    ## The release families that EAW actually read.
  MinVersionWithDivergence* = "1.31.0"
    ## The first release that reports divergence natively.
  MinVersionWithBootstrapInitContainer* = "1.31.0"
    ## The first release that bootstraps through an init container.
  MinVersionWithPrimaryLease* = "1.30.0"
    ## The first release that introduces the primary Lease.
  MinVersionWithReplicaRebuildAnnotation* = "1.28.0"
    ## The first release that supports the rebuild annotation.

type
  Version* = object
    ## A parsed semantic version.
    major*: int
    minor*: int
    patch*: int
    valid*: bool
      ## False when the version string could not be parsed.
    prerelease*: bool
      ## True for a release candidate or another pre-release.

proc parseVersion*(value: string): Version =
  ## Parses a semantic version string into its numeric components.
  ##
  ## The parser accepts an optional ``v`` prefix, an optional pre-release
  ## suffix and an optional build suffix. An unparsable version yields an
  ## invalid result, which the caller must treat as an unknown version,
  ## never as a positive compatibility claim (R10).
  var text = value.strip()
  if text.len == 0:
    return Version()
  if text[0] == 'v' or text[0] == 'V':
    text = text[1 .. ^1]
  # The build metadata never changes the precedence.
  let plus = text.find('+')
  if plus >= 0:
    text = text[0 ..< plus]
  var prerelease = false
  let dash = text.find('-')
  if dash >= 0:
    prerelease = true
    text = text[0 ..< dash]
  let parts = text.split('.')
  if parts.len < 2 or parts.len > 3:
    return Version()
  try:
    var major = parseInt(parts[0])
    var minor = parseInt(parts[1])
    var patch = 0
    if parts.len == 3:
      patch = parseInt(parts[2])
    if major < 0 or minor < 0 or patch < 0:
      return Version()
    return Version(major: major, minor: minor, patch: patch, valid: true,
      prerelease: prerelease)
  except ValueError:
    Version()

proc isResearched*(version: Version): bool =
  ## True when the version belongs to a release family that EAW read.
  ##
  ## A pre-release of a researched family is researched as well: the
  ## research read the release candidate explicitly.
  if not version.valid:
    return false
  for family in ResearchedVersions:
    let parts = family.split('.')
    try:
      if version.major == parseInt(parts[0]) and version.minor == parseInt(parts[1]):
        return true
    except ValueError:
      discard
  false

proc versionAtLeast*(value: string, major, minor, patch: int): bool =
  ## True when the version string is at least the given release.
  let parsed = parseVersion(value)
  if not parsed.valid:
    return false
  if parsed.major != major:
    return parsed.major > major
  if parsed.minor != minor:
    return parsed.minor > minor
  parsed.patch >= patch

proc capabilityForVersion*(operatorVersion: string,
                            capability: string): CapabilitySupport =
  ## Selects the support level of a capability for an operator version.
  ##
  ## The matrix is explicit. An unresearched release yields ``csUnknown``
  ## for every capability: EAW may then still observe conservatively, but it
  ## must not claim that a capability is present (F07, R10).
  let parsed = parseVersion(operatorVersion)
  if not parsed.valid:
    return CapabilitySupport(capability: capability, support: csUnknown,
      detail: "the deployed operator version is unknown")
  if not parsed.isResearched:
    return CapabilitySupport(capability: capability, support: csUnknown,
      detail: "the deployed operator version was not researched")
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
    if versionAtLeast(operatorVersion, 1, 30, 0):
      CapabilitySupport(capability: capability, support: csSupported)
    else:
      CapabilitySupport(capability: capability, support: csUnsupported,
        detail: "the deployed operator predates the primary Lease")
  of CapabilityBootstrapJob:
    if versionAtLeast(operatorVersion, 1, 31, 0):
      CapabilitySupport(capability: capability, support: csUnsupported,
        detail: "the deployed operator uses the bootstrap init container")
    else:
      CapabilitySupport(capability: capability, support: csSupported)
  of CapabilityReplicaRebuildAnnotation:
    if versionAtLeast(operatorVersion, 1, 28, 0):
      CapabilitySupport(capability: capability, support: csSupported)
    else:
      CapabilitySupport(capability: capability, support: csUnsupported,
        detail: "the deployed operator predates the rebuild annotation")
  else:
    CapabilitySupport(capability: capability, support: csUnknown,
      detail: "the capability is not part of the known compatibility contract")
