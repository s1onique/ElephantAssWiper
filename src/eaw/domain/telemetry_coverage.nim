## The instance coverage of a telemetry collection for Elephant Ass Wiper.
##
## The coverage of a collection is decided by the SET EQUALITY between the
## Pod UIDs that the OBSERVED topology owns and the Pod UIDs that the
## telemetry describes authoritatively.
##
## The predecessor counted the instances: it incremented a counter for every
## accepted telemetry instance, and it incremented the counter BEFORE the
## duplicate check. A collection that described the same Pod twice therefore
## satisfied the coverage of a cluster whose other Pods were never observed
## (D-R05).
##
## The module is PURE: it reads no clock, consults no adapter and performs
## no I/O. The observed facts are INPUTS.

import std/sets

import ./observation
import ./telemetry

proc expectedPodUids*(cluster: ClusterObservation): HashSet[string] =
  ## The Pod UIDs that the OBSERVED topology owns.
  ##
  ## An instance that the topology does not positively own, and an instance
  ## whose Pod carries no UID, contribute NO expected identity: a foreign or
  ## unidentified Pod can never satisfy the coverage (D-R05).
  for observed in cluster.instances:
    if observed.ownedByCluster.state != esObserved:
      continue
    if not observed.ownedByCluster.value:
      continue
    if observed.identity.podRef.uid.len == 0:
      continue
    result.incl observed.identity.podRef.uid

proc topologyIsComplete*(cluster: ClusterObservation): bool =
  ## Whether the topology positively identifies EVERY instance of the
  ## cluster.
  ##
  ## A topology instance that the cluster does not positively own, or whose
  ## Pod carries no UID, cannot be covered by any telemetry, and it must
  ## therefore leave the coverage INCOMPLETE (D-R05).
  ##
  ## The result is false for an EMPTY cluster: an empty topology has no
  ## instance to cover, and a coverage over nothing is not a proof of a
  ## complete coverage.
  if cluster.instances.len == 0:
    return false
  for observed in cluster.instances:
    if observed.ownedByCluster.state != esObserved:
      return false
    if not observed.ownedByCluster.value:
      return false
    if observed.identity.podRef.uid.len == 0:
      return false
  true

proc coverageIsComplete*(cluster: ClusterObservation;
                         authoritative: HashSet[string]): bool =
  ## Whether the telemetry covers EXACTLY the owned instances of the
  ## topology.
  ##
  ## The comparison is a SET EQUALITY. A missing Pod leaves the coverage
  ## incomplete, and an EXTRA Pod leaves it incomplete as well (D-R05).
  ##
  ## The set equality ALONE is not sufficient. The predecessor discarded
  ## every topology instance whose ownership or UID was unknown, and then
  ## compared the remaining sets: two EMPTY sets therefore satisfied the
  ## coverage, and an unidentified expected instance could make an
  ## incomplete coverage appear complete (D-R05).
  ##
  ## The coverage is therefore established only when BOTH hold:
  ##
  ##   * the telemetry covers EXACTLY the owned instances, AND
  ##   * the topology itself is COMPLETE, that is, every instance of the
  ##     cluster is positively owned by the cluster and carries a Pod UID.
  ##
  ## An INCOMPLETE topology can never establish a complete coverage.
  if not topologyIsComplete(cluster):
    return false
  authoritative == expectedPodUids(cluster)

proc coverageDetail*(cluster: ClusterObservation;
                     authoritative: HashSet[string]): string =
  ## The human readable coverage report.
  ##
  ## The report names the number of covered and expected instances, and the
  ## number of the expected instances that the telemetry does not describe.
  let expected = expectedPodUids(cluster)
  var missing = 0
  for uid in expected:
    if uid notin authoritative:
      inc missing
  var extra = 0
  for uid in authoritative:
    if uid notin expected:
      inc extra
  var report = "the telemetry covers " & $authoritative.len & " of " &
    $expected.len & " observed instances, and " & $missing &
    " of them are not described"
  if extra > 0:
    report.add ", and " & $extra & " described instances are not owned"
  if not topologyIsComplete(cluster):
    report.add ", and the observed topology does not identify every instance"
  report
