## The canonical mandatory witness registry for Elephant Ass Wiper.
##
## This module is the single source of truth for the qualification
## obligations. Source-code presence is NOT execution evidence: the
## qualification gate compares the registry against the structured execution
## records that the suites actually produced (F08, Addendum A2).
##
## The registry is deliberately data only. It contains no test logic and no
## filesystem access, so it can be read by the gate, by the receipt generator
## and by the tests themselves.

import ./witness
import ./registry_m1
import ../../src/eaw/adapters/digest

export MandatoryWitness, WitnessSchemaVersion

const
  OriginalWitnesses* = [
    MandatoryWitness(id: "T01", suite: "unit",
      description: "a healthy three instance topology is healthy",
      caseId: "healthy-topology"),
    MandatoryWitness(id: "T02", suite: "unit",
      description: "an unready replica degrades the topology",
      caseId: "degraded-topology"),
    MandatoryWitness(id: "T03", suite: "unit",
      description: "a missing primary identity yields unknown",
      caseId: "unknown-primary"),
    MandatoryWitness(id: "T04", suite: "unit",
      description: "differing current and target primaries yield a transition",
      caseId: "transitioning-primary"),
    MandatoryWitness(id: "T05", suite: "unit",
      description: "an active bootstrap Job yields bootstrapping",
      caseId: "bootstrap-job"),
    MandatoryWitness(id: "T06", suite: "unit",
      description: "an active bootstrap init container yields bootstrapping",
      caseId: "bootstrap-init"),
    MandatoryWitness(id: "T07", suite: "unit",
      description: "an upgrade phase yields updating",
      caseId: "updating"),
    MandatoryWitness(id: "T08", suite: "unit",
      description: "a topology smaller than the desired count yields scaling",
      caseId: "scaling"),
    MandatoryWitness(id: "T09", suite: "unit",
      description: "a fenced instance yields maintenance",
      caseId: "maintenance"),
    MandatoryWitness(id: "T10", suite: "unit",
      description: "a hibernated cluster yields hibernated",
      caseId: "hibernated"),
    MandatoryWitness(id: "T11", suite: "unit",
      description: "missing optional status fields never yield healthy",
      caseId: "missing-fields"),
    MandatoryWitness(id: "T12", suite: "unit",
      description: "an unrecognised operator phase yields unknown",
      caseId: "unknown-phase"),
    MandatoryWitness(id: "T13", suite: "unit",
      description: "conflicting role evidence yields unknown",
      caseId: "conflicting-role"),
    MandatoryWitness(id: "T14", suite: "unit",
      description: "a foreign pod yields unknown",
      caseId: "ownership-mismatch"),
    MandatoryWitness(id: "T15", suite: "unit",
      description: "a duplicated instance name never yields healthy",
      caseId: "duplicate-pod-name"),
    MandatoryWitness(id: "T16", suite: "integration",
      description: "a forbidden collection is not an empty collection",
      caseId: "forbidden-collection"),
    MandatoryWitness(id: "T17", suite: "integration",
      description: "a transport failure is distinguished from an empty result",
      caseId: "transport-failure"),
    MandatoryWitness(id: "T18", suite: "integration",
      description: "malformed JSON is rejected",
      caseId: "malformed-json"),
    MandatoryWitness(id: "T19", suite: "integration",
      description: "a subprocess that exceeds the deadline is reported",
      caseId: "subprocess-timeout"),
    MandatoryWitness(id: "T20", suite: "integration",
      description: "output beyond the configured bound is rejected",
      caseId: "subprocess-output-overflow"),
    MandatoryWitness(id: "T21", suite: "integration",
      description: "external input cannot inject shell commands",
      caseId: "no-shell-interpolation"),
    MandatoryWitness(id: "T22", suite: "integration",
      description: "the CNPG mapping preserves the observed semantics",
      caseId: "cnpg-mapping"),
    MandatoryWitness(id: "T23", suite: "contract",
      description: "the machine readable output is stable",
      caseId: "machine-readable-output"),
    MandatoryWitness(id: "T24", suite: "contract",
      description: "the documented exit codes are honoured",
      caseId: "exit-codes"),
    MandatoryWitness(id: "T25", suite: "integration",
      description: "missing telemetry can never produce a healthy assessment",
      caseId: "telemetry-absence"),
    MandatoryWitness(id: "T26", suite: "contract",
      description: "no mutation command is reachable",
      caseId: "no-mutation-path"),
    MandatoryWitness(id: "T27", suite: "contract",
      description: "the source length gate rejects an oversized file",
      caseId: "source-length-gate"),
    MandatoryWitness(id: "T28", suite: "contract",
      description: "the mandatory witness gate fails when a witness is missing",
      caseId: "witness-gate"),
    MandatoryWitness(id: "T29", suite: "integration",
      description: "the fixture scenarios load offline",
      caseId: "fixture-scenarios"),
    MandatoryWitness(id: "T30", suite: "contract",
      description: "the machine readable output carries no sensitive content",
      caseId: "no-sensitive-output")
  ]

  CorrectionWitnesses* = [
    MandatoryWitness(id: "C01", suite: "unit",
      description: "the default evidence state is unobserved",
      caseId: "default-evidence"),
    MandatoryWitness(id: "C02", suite: "unit",
      description: "the default boolean is not an observed negative",
      caseId: "default-boolean"),
    MandatoryWitness(id: "C03", suite: "unit",
      description: "a missing fixture file is not an empty collection",
      caseId: "missing-fixture"),
    MandatoryWitness(id: "C04", suite: "unit",
      description: "a forbidden supporting collection remains unavailable",
      caseId: "forbidden-collection-evidence"),
    MandatoryWitness(id: "C05", suite: "unit",
      description: "a malformed collection shape cannot become observed",
      caseId: "malformed-shape"),
    MandatoryWitness(id: "C06", suite: "integration",
      description: "same name clusters in different namespaces remain isolated",
      caseId: "namespace-isolation"),
    MandatoryWitness(id: "C07", suite: "unit",
      description: "the all namespace flag applies to every collection",
      caseId: "all-namespaces-scope"),
    MandatoryWitness(id: "C08", suite: "unit",
      description: "an explicit namespace prevents scope expansion",
      caseId: "explicit-namespace-scope"),
    MandatoryWitness(id: "C09", suite: "unit",
      description: "a claimed primary absent from the Pods yields unknown",
      caseId: "primary-unassociated"),
    MandatoryWitness(id: "C10", suite: "unit",
      description: "conflicting primary roles yield unknown",
      caseId: "conflicting-primary-roles"),
    MandatoryWitness(id: "C11", suite: "unit",
      description: "current and target primary memberships coexist",
      caseId: "primary-memberships"),
    MandatoryWitness(id: "C12", suite: "unit",
      description: "a completed bootstrap Job does not imply an active bootstrap",
      caseId: "completed-bootstrap-job"),
    MandatoryWitness(id: "C13", suite: "integration",
      description: "an active bootstrap Job does not become an instance Pod",
      caseId: "bootstrap-job-identity"),
    MandatoryWitness(id: "C14", suite: "unit",
      description: "a completed init container does not imply an active bootstrap",
      caseId: "completed-init-container"),
    MandatoryWitness(id: "C15", suite: "unit",
      description: "the actual CNPG bootstrap representation is understood",
      caseId: "cnpg-bootstrap-representation"),
    MandatoryWitness(id: "C16", suite: "unit",
      description: "a malformed fencing annotation cannot mean unfenced",
      caseId: "malformed-fencing"),
    MandatoryWitness(id: "C17", suite: "unit",
      description: "wildcard fencing applies to every affected instance",
      caseId: "wildcard-fencing"),
    MandatoryWitness(id: "C18", suite: "unit",
      description: "a terminating instance is not a healthy stable instance",
      caseId: "terminating-instance"),
    MandatoryWitness(id: "C19", suite: "unit",
      description: "a lease and primary conflict is preserved",
      caseId: "lease-primary-conflict"),
    MandatoryWitness(id: "C20", suite: "unit",
      description: "unsupported divergence detection is not an observed absence",
      caseId: "divergence-capability"),
    MandatoryWitness(id: "C21", suite: "unit",
      description: "missing telemetry prevents the overall evidence completeness",
      caseId: "completeness-dimensions"),
    MandatoryWitness(id: "C22", suite: "contract",
      description: "the live observation includes an acquisition timestamp",
      caseId: "observation-timestamp"),
    MandatoryWitness(id: "C23", suite: "contract",
      description: "an unsupported API preserves the documented CLI outcome",
      caseId: "unsupported-exit-code"),
    MandatoryWitness(id: "C24", suite: "integration",
      description: "the live and the fixture path use identical production logic",
      caseId: "shared-normalization"),
    MandatoryWitness(id: "C25", suite: "contract",
      description: "no automatic mutation path exists",
      caseId: "no-automatic-mutation"),
    MandatoryWitness(id: "C26", suite: "contract",
      description: "every documented build target works from clean prerequisites",
      caseId: "build-targets"),
    MandatoryWitness(id: "C27", suite: "unit",
      description: "the compatibility matrix is bounded to researched releases",
      caseId: "compatibility-matrix"),
    MandatoryWitness(id: "C28", suite: "unit",
      description: "an unresearched operator version yields no capability claim",
      caseId: "unresearched-operator-version"),
    MandatoryWitness(id: "C29", suite: "unit",
      description: "the Pod volume-claim reference is the storage authority",
      caseId: "pvc-identity-by-volume-reference"),
    MandatoryWitness(id: "C30", suite: "unit",
      description: "the CNPG ownership contract requires a controlling owner",
      caseId: "ownership-contract"),
    MandatoryWitness(id: "C31", suite: "unit",
      description: "a cardinality mismatch is not an active scale operation",
      caseId: "cardinality-is-not-an-operation"),
    MandatoryWitness(id: "C32", suite: "unit",
      description: "the primary Lease is reconciled with the observed primary",
      caseId: "lease-primary-reconciliation"),
    MandatoryWitness(id: "C33", suite: "unit",
      description: "a retrying bootstrap Job is still active",
      caseId: "retrying-bootstrap-job"),
    MandatoryWitness(id: "C34", suite: "unit",
      description: "an unknown bootstrap state is consumed by the classification",
      caseId: "unknown-bootstrap-state"),
    MandatoryWitness(id: "C35", suite: "unit",
      description: "missing telemetry can never produce a healthy assessment",
      caseId: "telemetry-absence-domain"),
    MandatoryWitness(id: "C36", suite: "contract",
      description: "the SHA-256 implementation matches the published vectors",
      caseId: "sha256-known-answers")
  ]

  ProcessWitnesses* = [
    MandatoryWitness(id: "P01", suite: "process",
      description: "a normal bounded output is collected",
      caseId: "normal-output"),
    MandatoryWitness(id: "P02", suite: "process",
      description: "a silent child that exceeds the deadline is terminated",
      caseId: "silent-timeout"),
    MandatoryWitness(id: "P03", suite: "process",
      description: "a child that ignores SIGTERM is still terminated",
      caseId: "ignore-sigterm"),
    MandatoryWitness(id: "P04", suite: "process",
      description: "a child that produces unbounded output is bounded",
      caseId: "output-overflow"),
    MandatoryWitness(id: "P05", suite: "process",
      description: "a descendant holding stdout open cannot block EAW",
      caseId: "descendant-holds-pipe"),
    MandatoryWitness(id: "P06", suite: "process",
      description: "a parent that exits while a descendant retains the pipe",
      caseId: "parent-exits-first"),
    MandatoryWitness(id: "P07", suite: "process",
      description: "large simultaneous stdout and stderr are bounded",
      caseId: "large-dual-output"),
    MandatoryWitness(id: "P08", suite: "process",
      description: "a nonzero exit carries bounded diagnostics",
      caseId: "nonzero-exit"),
    MandatoryWitness(id: "P09", suite: "process",
      description: "an invalid executable is reported as a launch failure",
      caseId: "invalid-executable"),
    MandatoryWitness(id: "P10", suite: "process",
      description: "repeated execution does not leak descriptors",
      caseId: "repeated-execution")
  ]

  QualificationWitnesses* = [
    MandatoryWitness(id: "Q01", suite: "qualification",
      description: "a mandatory witness that is present but not invoked is rejected",
      caseId: "witness-not-invoked"),
    MandatoryWitness(id: "Q02", suite: "qualification",
      description: "an omitted mandatory suite is rejected",
      caseId: "suite-omitted"),
    MandatoryWitness(id: "Q03", suite: "qualification",
      description: "an explicitly skipped mandatory witness is rejected",
      caseId: "witness-skipped"),
    MandatoryWitness(id: "Q04", suite: "qualification",
      description: "a failed witness with a successful suite exit is rejected",
      caseId: "failed-witness-zero-exit"),
    MandatoryWitness(id: "Q05", suite: "qualification",
      description: "a malformed execution record is rejected",
      caseId: "malformed-record"),
    MandatoryWitness(id: "Q06", suite: "qualification",
      description: "an empty execution receipt is rejected",
      caseId: "empty-receipt"),
    MandatoryWitness(id: "Q07", suite: "qualification",
      description: "a source file with 501 physical lines is rejected",
      caseId: "source-length-501"),
    MandatoryWitness(id: "Q08", suite: "qualification",
      description: "a qualification input changed after the receipt is rejected",
      caseId: "subject-changed"),
    MandatoryWitness(id: "Q09", suite: "qualification",
      description: "a stale receipt reused for a different source tree is rejected",
      caseId: "stale-receipt")
  ]

  AddendumWitnesses* = [
    MandatoryWitness(id: "A01", suite: "process",
      description: "a genuine output overflow is distinguished from a failure",
      caseId: "overflow-distinguished"),
    MandatoryWitness(id: "A02", suite: "process",
      description: "invalid subprocess arguments cannot satisfy an overflow witness",
      caseId: "invalid-args-overflow"),
    MandatoryWitness(id: "A03", suite: "qualification",
      description: "disabling the output bound causes the qualification to fail",
      caseId: "output-bound-disabled"),
    MandatoryWitness(id: "A04", suite: "qualification",
      description: "a successful empty suite is rejected",
      caseId: "empty-suite"),
    MandatoryWitness(id: "A05", suite: "qualification",
      description: "a failed witness with a suite exit of 0 is rejected",
      caseId: "failed-witness"),
    MandatoryWitness(id: "A06", suite: "qualification",
      description: "a missing mandatory witness with a suite exit of 0 is rejected",
      caseId: "missing-witness"),
    MandatoryWitness(id: "A07", suite: "qualification",
      description: "an unknown witness identity cannot satisfy the coverage",
      caseId: "unknown-witness"),
    MandatoryWitness(id: "A08", suite: "qualification",
      description: "a duplicate execution record cannot inflate the coverage",
      caseId: "duplicate-record"),
    MandatoryWitness(id: "A09", suite: "qualification",
      description: "a false caller supplied subject identity is rejected",
      caseId: "false-subject"),
    MandatoryWitness(id: "A10", suite: "qualification",
      description: "a stale executable reuse is rejected",
      caseId: "stale-executable"),
    MandatoryWitness(id: "A11", suite: "qualification",
      description: "a subject change during the qualification is detected",
      caseId: "subject-changed-during"),
    MandatoryWitness(id: "A12", suite: "qualification",
      description: "an independent supervisor interrupts a hung runner",
      caseId: "independent-watchdog"),
    MandatoryWitness(id: "A13", suite: "qualification",
      description: "an excessive test suite output is bounded",
      caseId: "excessive-suite-output"),
    MandatoryWitness(id: "A14", suite: "process",
      description: "repeated process execution does not leak descriptors",
      caseId: "descriptor-leak-repeated"),
    MandatoryWitness(id: "A15", suite: "qualification",
      description: "an unreadable mandatory source causes the gate to fail",
      caseId: "unreadable-source"),
    MandatoryWitness(id: "A16", suite: "qualification",
      description: "a missing mandatory source root causes the gate to fail",
      caseId: "missing-source-root"),
    MandatoryWitness(id: "A17", suite: "qualification",
      description: "an altered license content is detected",
      caseId: "altered-license"),
    MandatoryWitness(id: "A18", suite: "qualification",
      description: "a structured witness record survives a JSON round trip",
      caseId: "record-round-trip"),
    MandatoryWitness(id: "A19", suite: "unit",
      description: "malformed fencing evidence cannot mean unfenced",
      caseId: "malformed-fencing-evidence"),
    MandatoryWitness(id: "A20", suite: "qualification",
      description: "a forced termination of a negative control leaves the source unchanged",
      caseId: "isolated-negative-control"),
    MandatoryWitness(id: "A21", suite: "qualification",
      description: "a JSON fixture is a mandatory qualification input",
      caseId: "fixture-is-a-subject-input"),
    MandatoryWitness(id: "A22", suite: "qualification",
      description: "the subject identity is independent of the checkout location",
      caseId: "checkout-independence"),
    MandatoryWitness(id: "A23", suite: "qualification",
      description: "an unreadable mandatory input fails the qualification closed",
      caseId: "unreadable-subject-input"),
    MandatoryWitness(id: "A24", suite: "qualification",
      description: "the production validator rejects a malformed witness record",
      caseId: "malformed-witness-rejected"),
    MandatoryWitness(id: "A25", suite: "qualification",
      description: "a mandatory case identity emitted by the wrong suite is rejected",
      caseId: "wrong-suite-placement")
  ]

proc allWitnesses*(): seq[MandatoryWitness] =
  ## Every mandatory qualification obligation.
  ##
  ## The families are concatenated at runtime, so a new family can be added
  ## without touching the concatenation itself.
  ##
  ## Every family is added EXACTLY ONCE. A repeated registration of the same
  ## obligations is an invalid registry, not additional coverage: it inflates
  ## the mandatory count and hides a genuine coverage gap (F17).
  for witness in OriginalWitnesses:
    result.add(witness)
  for witness in CorrectionWitnesses:
    result.add(witness)
  for witness in ProcessWitnesses:
    result.add(witness)
  for witness in QualificationWitnesses:
    result.add(witness)
  for witness in AddendumWitnesses:
    result.add(witness)
  for witness in M1Witnesses:
    result.add(witness)

proc duplicateWitnessIds*(): seq[string] =
  ## The mandatory obligation identities that are registered MORE THAN ONCE.
  ##
  ## A duplicated identity is an invalid registry. The qualification rejects
  ## it before it begins, so a duplicated registration can never inflate the
  ## mandatory count (F17, W0C).
  var seen: seq[string] = @[]
  var duplicates: seq[string] = @[]
  for witness in allWitnesses():
    if witness.id in seen:
      if witness.id notin duplicates:
        duplicates.add witness.id
    else:
      seen.add witness.id
  duplicates

proc uniqueWitnessIds*(): seq[string] =
  ## The DISTINCT mandatory obligation identities of the registry.
  ##
  ## The count is the number of obligations, not the number of registration
  ## entries (F17, W0C).
  var seen: seq[string] = @[]
  for witness in allWitnesses():
    if witness.id notin seen:
      seen.add witness.id
  seen

proc registryDigest*(): string =
  ## The canonical digest of the mandatory witness registry.
  ##
  ## The digest binds a qualification receipt to the EXACT registry that was
  ## qualified. It covers the identity, the suite and the case identity of
  ## every DISTINCT mandatory obligation, so a registry that changed its
  ## obligations cannot reuse the digest of its predecessor (F17, F19).
  var accumulator = ""
  var seen: seq[string] = @[]
  for witness in allWitnesses():
    if witness.id in seen:
      continue
    seen.add witness.id
    accumulator.add witness.id & "\x00" & witness.suite & "\x00" &
      witness.caseId & "\x00" & witness.description & "\n"
  sha256(accumulator)

proc witnessById*(id: string): MandatoryWitness =
  ## Looks up one mandatory obligation.
  for witness in allWitnesses():
    if witness.id == id:
      return witness
  MandatoryWitness(id: id, suite: "", description: "", caseId: "")
