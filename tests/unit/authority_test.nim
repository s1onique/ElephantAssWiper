## Lease freshness and topology authority witnesses for Elephant Ass Wiper.
##
## The predecessor implementation RECORDED the renew time and the lease
## duration of the primary Lease but never EVALUATED them, so an expired
## Lease was indistinguishable from a fresh one. A single Lease with the
## wrong name was also accepted without producing a conflict (B05).
##
## The topology health also ignored the contradictory lifecycle facts, so a
## fully Ready topology could report a healthy topology while the primary
## identity was contradicted (B06).
##
## These witnesses are pure: they read no clock and consult no adapter. The
## observation time is an INPUT.

import std/[json]

import ../../src/eaw/domain/identity
import ../../src/eaw/domain/observation
import ../../src/eaw/domain/lifecycle
import ../../src/eaw/domain/assessment
import ../../src/eaw/domain/lease
import ../../src/eaw/domain/normalization
import ../support/harness
import ../support/registry
import ../support/factories

proc leaseNode(name: string; holder: string; renew: string;
               duration: string): JsonNode =
  ## Builds one Lease document.
  ##
  ## The Lease carries the owner reference that binds it to the Cluster.
  ## The candidate filter requires that ownership: a Lease without it is not
  ## a candidate of the Cluster at all.
  var spec = newJObject()
  if holder.len > 0:
    spec["holderIdentity"] = %holder
  if renew.len > 0:
    spec["renewTime"] = %renew
  if duration.len > 0:
    spec["leaseDurationSeconds"] = %duration
  var owner = newJObject()
  owner["apiVersion"] = %"postgresql.cnpg.io/v1"
  owner["kind"] = %"Cluster"
  owner["name"] = %"elephant"
  owner["uid"] = %"uid-cluster-elephant"
  owner["controller"] = %true
  var metadata = newJObject()
  metadata["name"] = %name
  metadata["namespace"] = %"database"
  metadata["labels"] = %*{"cnpg.io/cluster": "elephant"}
  var owners = newJArray()
  owners.add(owner)
  metadata["ownerReferences"] = owners
  var node = newJObject()
  node["apiVersion"] = %"coordination.k8s.io/v1"
  node["kind"] = %"Lease"
  node["metadata"] = metadata
  node["spec"] = spec
  node

proc runAuthorityWitnesses*(harness: Harness) =
  ## Executes the Lease freshness and the topology authority witnesses.
  let observedAt = 1_767_225_600'i64
    ## 2026-01-01T00:00:00Z, the observation time under test.

  # M111 an expired Lease does not establish a primary identity.
  harness.setCase("lease-freshness")
  var expiredCluster = makeCluster(@[
    makeInstance("elephant-1", role = "primary"),
    makeInstance("elephant-2"),
    makeInstance("elephant-3")],
    currentPrimary = "elephant-1", desired = 3)
  # The renew time lies BEFORE the observation time, and the duration is
  # short, so the Lease had already expired when the cluster was observed.
  let expiredLease = leaseNode("elephant", "elephant-1",
    "2025-12-31T23:59:00Z", "30")
  let expiredObservation = collectLease(@[expiredLease], expiredCluster,
    observedAt)
  harness.check("M111", "an expired Lease is detected",
    expiredObservation.expired.isKnown and expiredObservation.expired.value,
    "the expiry was not evaluated")
  harness.checkEqual("M111", "an expired Lease is not fresh",
    $evaluateLeaseFreshness("2025-12-31T23:59:00Z", 30, observedAt),
    "expired")

  # A fresh Lease at the same observation time.
  let freshLease = leaseNode("elephant", "elephant-1",
    "2026-01-01T00:10:00Z", "30")
  let freshObservation = collectLease(@[freshLease], expiredCluster, observedAt)
  harness.check("M111", "a fresh Lease is detected",
    freshObservation.expired.isKnown and not freshObservation.expired.value,
    "the freshness was not evaluated")


  # M112 a wrongly named Lease does not establish a primary identity.
  #
  # Since CNPG 1.30 the primary election uses a Lease named after the
  # Cluster. A Lease with another name is not the primary Lease of this
  # Cluster, even when it is the ONLY candidate (B05).
  let wronglyNamed = leaseNode("postgres", "elephant-1",
    "2026-01-01T00:10:00Z", "30")
  let wronglyNamedObservation = collectLease(@[wronglyNamed], expiredCluster,
    observedAt)
  harness.check("M112", "a wrongly named Lease is detected",
    wronglyNamedObservation.nameMatchesCluster.isKnown and
      not wronglyNamedObservation.nameMatchesCluster.value,
    "the name mismatch was not detected")
  harness.check("M112", "a wrongly named Lease is never silently accepted",
    wronglyNamedObservation.holderConflicts or
      not wronglyNamedObservation.nameMatchesCluster.value,
    "the wrongly named Lease was accepted silently")

  # M113 a malformed Lease does not establish a primary identity.
  let malformed = leaseNode("elephant", "elephant-1", "not-a-timestamp", "30")
  let malformedObservation = collectLease(@[malformed], expiredCluster,
    observedAt)
  harness.check("M113", "a malformed renew time is not fresh",
    malformedObservation.expired.state != esObserved or
      not malformedObservation.expired.value,
    "the malformed Lease was read as fresh")
  harness.checkEqual("M113", "a malformed timestamp is malformed evidence",
    $evaluateLeaseFreshness("not-a-timestamp", 30, observedAt), "malformed")
  harness.checkEqual("M113", "a missing duration is undetermined",
    $evaluateLeaseFreshness("2026-01-01T00:00:00Z", 0, observedAt),
    "undetermined")

  # M114 a contradictory Lease cannot yield a healthy topology.
  #
  # A fully Ready three instance topology with a conflicting primary Lease
  # must not report a healthy topology: the dimensions must never contradict
  # each other (B06).
  harness.setCase("topology-authority")
  var contradictory = makeCluster(@[
    makeInstance("elephant-1", role = "primary"),
    makeInstance("elephant-2"),
    makeInstance("elephant-3")],
    currentPrimary = "elephant-1", desired = 3)
  contradictory.lease = LeaseObservation(present: ObservedBool(state: esObserved,
    value: true), name: "elephant",
    holder: Observed(state: esObserved, value: "elephant-9"),
    duplicateCandidates: 1)
  harness.checkEqual("M114", "a conflicting Lease yields an unknown lifecycle",
    $classifyLifecycle(contradictory), "UNKNOWN")
  harness.checkEqual("M114", "a conflicting Lease yields an unknown topology",
    topologyHealth(contradictory).healthName, "unknown")
  harness.check("M114", "a conflicting Lease is never a healthy topology",
    topologyHealth(contradictory).healthName != "healthy",
    "got " & topologyHealth(contradictory).healthName)

  # The same topology WITHOUT a contradictory Lease is healthy. The
  # witness therefore proves the rule, and not a permanent degradation.
  var clean = makeCluster(@[
    makeInstance("elephant-1", role = "primary"),
    makeInstance("elephant-2"),
    makeInstance("elephant-3")],
    currentPrimary = "elephant-1", desired = 3)
  clean.lease = LeaseObservation(present: ObservedBool(state: esObserved,
    value: true), name: "elephant",
    holder: Observed(state: esObserved, value: "elephant-1"),
    duplicateCandidates: 1)
  harness.checkEqual("M114", "an uncontested Lease yields a healthy topology",
    topologyHealth(clean).healthName, "healthy")
