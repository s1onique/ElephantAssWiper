## Compatibility authority witnesses for Elephant Ass Wiper.
##
## The compatibility model is an explicit, researched matrix. A version that
## EAW never read yields no positive capability claim (R10).
##
## These witnesses are domain level: they never touch Kubernetes,
## PostgreSQL or the network.

import ../../src/eaw/domain/compatibility
import ../../src/eaw/domain/observation
import ../../src/eaw/domain/lifecycle
import ../support/harness
import ../support/factories

proc runCompatibilityWitnesses*(): int =
  ## Executes the compatibility authority witnesses.
  let harness = newHarness("unit")

  # The exact version strings of the researched release families.
  harness.setCase("compatibility-matrix")
  for version in ["1.27.0", "1.28.0", "1.29.0", "1.30.0", "1.30.1"]:
    let parsed = parseVersion(version)
    harness.check("C27", "the version " & version & " is parsed",
      parsed.valid, "got " & $parsed.valid)

  # The primary Lease arrived in CNPG 1.30.0. Earlier releases do not have
  # it, and they must never claim support for it (R10).
  harness.checkEqual("C27", "1.27 does not support the primary Lease",
    $capabilityForVersion("1.27.0", CapabilityPrimaryLease).support,
    "csUnsupported")
  harness.checkEqual("C27", "1.28 does not support the primary Lease",
    $capabilityForVersion("1.28.0", CapabilityPrimaryLease).support,
    "csUnsupported")
  harness.checkEqual("C27", "1.29 does not support the primary Lease",
    $capabilityForVersion("1.29.0", CapabilityPrimaryLease).support,
    "csUnsupported")
  harness.checkEqual("C27", "1.30 supports the primary Lease",
    $capabilityForVersion("1.30.0", CapabilityPrimaryLease).support,
    "csSupported")
  harness.checkEqual("C27", "1.30.1 supports the primary Lease",
    $capabilityForVersion("1.30.1", CapabilityPrimaryLease).support,
    "csSupported")

  # A release candidate is a specific, immutable version. It is parsed and
  # it carries the capability of its family (R10).
  let rc = parseVersion("1.31.0-rc1")
  harness.check("C27", "a release candidate is parsed", rc.valid)
  harness.check("C27", "a release candidate is marked as a pre-release",
    rc.prerelease)
  harness.checkEqual("C27", "1.31.0-rc1 supports native divergence",
    $capabilityForVersion("1.31.0-rc1", CapabilityDivergence).support,
    "csSupported")

  # The ``v`` prefix is accepted.
  let prefixed = parseVersion("v1.30.1")
  harness.check("C27", "a prefixed version is parsed", prefixed.valid)
  harness.checkEqual("C27", "a prefixed version keeps its components",
    prefixed.minor, 30)

  # An UNRESEARCHED release must never receive a positive claim, however
  # high its number (R10).
  harness.checkEqual("C27", "an unresearched future release is unknown",
    $capabilityForVersion("1.99.0", CapabilityDivergence).support,
    "csUnknown")
  harness.checkEqual("C27", "an unresearched major release is unknown",
    $capabilityForVersion("2.0.0", CapabilityDivergence).support,
    "csUnknown")
  harness.checkEqual("C27", "an unresearched release has no primary Lease",
    $capabilityForVersion("1.99.0", CapabilityPrimaryLease).support,
    "csUnknown")
  harness.checkEqual("C27", "a malformed version is unknown",
    $capabilityForVersion("malformed", CapabilityDivergence).support,
    "csUnknown")
  harness.checkEqual("C27", "an empty version is unknown",
    $capabilityForVersion("", CapabilityDivergence).support, "csUnknown")

  # The bootstrap lifecycle switched in CNPG 1.31 (R10).
  harness.checkEqual("C27", "1.30 uses the bootstrap Job",
    $capabilityForVersion("1.30.1", CapabilityBootstrapJob).support,
    "csSupported")
  harness.checkEqual("C27", "1.31 uses the bootstrap init container",
    $capabilityForVersion("1.31.0", CapabilityBootstrapInitContainer).support,
    "csSupported")
  harness.checkEqual("C27", "1.30 has no bootstrap init container",
    $capabilityForVersion("1.30.1", CapabilityBootstrapInitContainer).support,
    "csUnsupported")

  # The rebuild annotation arrived in CNPG 1.28 (R10).
  harness.checkEqual("C27", "1.27 has no rebuild annotation",
    $capabilityForVersion("1.27.0",
      CapabilityReplicaRebuildAnnotation).support, "csUnsupported")
  harness.checkEqual("C27", "1.28 supports the rebuild annotation",
    $capabilityForVersion("1.28.0",
      CapabilityReplicaRebuildAnnotation).support, "csSupported")

  # An unknown capability is never unsupported (C20).
  harness.checkEqual("C27", "an unknown capability is unknown",
    $capabilityForVersion("1.30.1", "not_a_known_capability").support,
    "csUnknown")

  # The observed operator version drives the cluster observation. An
  # unresearched version yields an unknown divergence capability, never a
  # positive claim (R10).
  harness.setCase("unresearched-operator-version")
  let futureOperator = makeCluster(@[
    makeInstance("elephant-1", role = "primary", nodeName = "node-1")],
    currentPrimary = "elephant-1", desired = 1, operatorVersion = "1.99.0")
  harness.checkEqual("C28", "an unresearched operator has no divergence claim",
    $capabilityLevel(futureOperator, CapabilityDivergence), "csUnknown")
  let malformedOperator = makeCluster(@[
    makeInstance("elephant-1", role = "primary", nodeName = "node-1")],
    currentPrimary = "elephant-1", desired = 1, operatorVersion = "garbage")
  harness.checkEqual("C28", "a malformed operator version has no claim",
    $capabilityLevel(malformedOperator, CapabilityDivergence), "csUnknown")

  let failures = harness.report()
  if failures > 0:
    return 1
  return 0
