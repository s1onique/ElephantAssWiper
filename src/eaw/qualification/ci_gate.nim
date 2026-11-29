## The CI gate rules for Elephant Ass Wiper.
##
## The module holds the rules that the continuous integration applies to a
## qualification run. The rules are HERE, in the production tree, so that
## the negative controls can qualify the very same logic that the workflow
## applies. A second implementation of the gate rules would be a defect,
## not a convenience (R04, R05).
##
## The rules are:
##
##  * the platform must be the expected one;
##  * the qualification must have covered every mandatory witness;
##  * the receipt must be a valid, passing receipt;
##  * the receipt must belong to the subject that was tested;
##  * an ordinary run must never modify the committed historical evidence.
##
## The module is pure: it reads no file and consults no clock. The caller
## supplies the observed facts.

import std/[strutils, tables]

type
  PublishedManifestEntry* = object
    ## One entry of a published subject manifest.
    path*: string
      ## The repository-relative path.
    mode*: string
      ## The executable bit, ``"100644"`` or ``"100755"``.
    digest*: string
      ## The SHA-256 digest of the content.

  CiValidationMode* = enum
    ## The authority of the platform of a validated receipt.
    ##
    ## The two modes answer DIFFERENT questions, and conflating them makes
    ## the aggregate reconciliation impossible (B-R02):
    ##
    ##  * ``cvmLocal`` asks whether the receipt was produced ON THE HOST
    ##    that validates it. The expected host and the actual host and the
    ##    receipt host must agree.
    ##  * ``cvmAggregate`` asks whether the receipt was produced BY THE
    ##    EXPECTED PRODUCER. The host that validates the receipt is
    ##    irrelevant: a Darwin receipt is valid on a Linux aggregate.
    cvmLocal
      ## The local qualification: the receipt must belong to this host.
    cvmAggregate
      ## The aggregate reconciliation: the receipt must belong to the
      ## expected producer.

  CiPlatform* = object
    ## The platform that a qualification run was executed on.
    expectedOs*: string
    expectedArch*: string
    actualOs*: string
    actualArch*: string

  CiGateInput* = object
    ## The observed facts of one qualification run.
    platform*: CiPlatform
    receiptStatus*: string
      ## The status that the receipt reported.
    mandatoryRequired*: int
      ## The number of mandatory obligations that the registry declares.
    mandatoryExecuted*: int
      ## The number of mandatory obligations that the receipt reports.
    mandatoryMissing*: seq[string]
      ## The mandatory obligations that the receipt does not cover.
    receiptSubject*: string
      ## The subject identity that the receipt carries.
    expectedSubject*: string
      ## The subject identity that the caller expected.
    assertionCount*: int
      ## The number of assertions that the receipt reports.
    suiteFailures*: seq[string]
      ## The suites that the receipt reports as failed.
    committedEvidenceModified*: bool
      ## Whether the committed historical evidence was modified.
    missingSuites*: seq[string]
      ## The mandatory suites that the receipt does not report.
    missingRegistries*: seq[string]
      ## The mandatory identities that the registry declares more than
      ## once. A duplicated registry is an invalid registry.
    missingExecutables*: seq[string]
      ## The executables whose identity the receipt does not carry.
    absentExecutables*: seq[string]
      ## The REQUIRED executables whose identity the receipt does not
      ## carry.
    requiredExecutables*: seq[string]
      ## The executables whose identity the receipt MUST carry.
      ##
      ## The list covers the production executables AND the test
      ## executables. The predecessor required only the four production
      ## binaries, so a receipt that carried no identity of a test
      ## executable satisfied the gate (B-R17).
    missingRecords*: seq[string]
      ## The mandatory suites whose execution records the receipt does not
      ## carry.
    registryIdentity*: string
      ## The registry identity that the receipt carries.
    expectedRegistry*: string
      ## The registry identity that the caller expected.
    receiptSchema*: string
      ## The schema version that the receipt carries.
    receiptPlatform*: string
      ## The platform that the receipt carries, as the receipt reports it.
    subjectManifestEntries*: int
      ## The number of entries in the published subject manifest.
    subjectManifestMissing*: seq[string]
      ## The tracked qualification inputs that the published subject
      ## manifest does not cover.
    publishedManifest*: seq[PublishedManifestEntry]
      ## The subject manifest that the receipt publishes.
      ##
      ## The published entries are compared with the CANONICAL manifest of
      ## the checkout, entry by entry. The predecessor reconciled the
      ## checkout with ITSELF, so a receipt that published an unrelated
      ## path satisfied the manifest check (B-R16).
    canonicalManifest*: seq[PublishedManifestEntry]
      ## The canonical subject manifest of the checkout.
    mode*: CiValidationMode
      ## The validation mode of the gate.
    expectedTestedHead*: string
      ## The commit that the caller expects the receipt to have tested.
    receiptTestedHead*: string
      ## The commit that the receipt reports as tested.
    receiptSubjectAuthority*: string
      ## The authority that the receipt reports for its subject identity.
      ##
      ## A receipt whose subject was derived from a filesystem walk is NOT
      ## authoritative, and the gate rejects it: the qualification of a
      ## tracked subject requires the Git manifest (B-R16).

  CiGateResult* = object
    ## The result of the gate evaluation.
    ok*: bool
    problems*: seq[string]
      ## The human readable reasons of the rejection.

const
  ExpectedReceiptSchema* = "eaw.receipt/v2"
    ## The schema version of the qualification receipt.
    ##
    ## An unknown schema is a rejection, never a bypass: a receipt of an
    ## unknown shape cannot be validated by rules that were written for
    ## another shape (M1-F19, W6A).

proc isHexadecimal*(text: string): bool =
  ## True when the text is a lowercase hexadecimal digest.
  ##
  ## A LENGTH check alone accepts 64 arbitrary characters, and a forged
  ## digest must not satisfy the gate (B-R17).
  if text.len != 64:
    return false
  for ch in text:
    if not (ch in {'0' .. '9'} or ch in {'a' .. 'f'}):
      return false
  true

proc evaluateCiGate*(input: CiGateInput): CiGateResult =
  ## Evaluates one qualification run against the CI gate rules.
  ##
  ## The result reports whether the run may count as a qualification. Every
  ## rejection is reported, so that a reader sees why the gate failed.
  ## A MISSING mandatory identity is a REJECTION CONDITION, never a
  ## bypass. The predecessor compared the declared counters and skipped
  ## every identity check whose input was empty, so a document that carried
  ## nothing at all satisfied the gate (M1-F19, W6A).
  # The platform of the RUN. The local mode requires the run to happen on
  # the EXPECTED host. The aggregate mode does NOT: the aggregate gate
  # runs on a DIFFERENT host than the producer, and the host that
  # reconciles the receipts is irrelevant to the validity of a receipt
  # (B-R02).
  if input.mode == cvmLocal:
    if input.platform.actualOs.len > 0 and
       input.platform.actualOs != input.platform.expectedOs:
      result.problems.add "the operating system of the run is not the " &
        "expected one"
    if input.platform.actualArch.len > 0 and
       input.platform.actualArch != input.platform.expectedArch:
      result.problems.add "the architecture of the run is not the expected one"
  if input.receiptStatus != "passed":
    result.problems.add "the qualification receipt does not report a pass"
  if input.mandatoryMissing.len > 0:
    result.problems.add "the mandatory witnesses are not all covered: " &
      input.mandatoryMissing.join(", ")
  if input.mandatoryRequired != input.mandatoryExecuted:
    result.problems.add "the mandatory witness count does not match"
  if input.assertionCount < 1:
    result.problems.add "the qualification receipt reports no assertion"
  for failure in input.suiteFailures:
    result.problems.add "the suite did not pass: " & failure

  # The receipt schema. An unknown or a missing schema is a rejection.
  if input.receiptSchema.len == 0:
    result.problems.add "the qualification receipt carries no schema version"
  elif input.receiptSchema != ExpectedReceiptSchema:
    result.problems.add "the qualification receipt carries an unknown " &
      "schema version '" & input.receiptSchema & "'"

  # The platform identity of the receipt. It must be present, and it must
  # agree with the platform that PRODUCED it.
  #
  # The authority depends on the validation mode (B-R02). The local mode
  # compares the receipt with the host that validates it. The aggregate
  # mode compares the receipt with the EXPECTED PRODUCER, because the host
  # that reconciles the receipts is a different host entirely.
  if input.receiptPlatform.len == 0:
    result.problems.add "the qualification receipt carries no platform identity"
  elif input.mode == cvmLocal:
    if input.receiptPlatform != input.platform.actualOs & "/" &
       input.platform.actualArch:
      result.problems.add "the platform of the receipt is not the platform of the run"
  else:
    if input.receiptPlatform != input.platform.expectedOs & "/" &
       input.platform.expectedArch:
      result.problems.add "the platform of the receipt is not the expected " &
        "producer platform"

  # The AUTHORITY of the subject identity. A receipt whose subject was
  # derived from a filesystem walk carries no authority, and the gate
  # rejects it (B-R16).
  if input.receiptSubjectAuthority.len == 0:
    result.problems.add "the qualification receipt carries no subject authority"
  elif input.receiptSubjectAuthority != "git":
    result.problems.add "the qualification receipt carries a non-authoritative " &
      "subject authority"

  # The tested commit. The receipt must have tested the commit that the
  # caller expects. A receipt of another commit does not qualify this
  # commit, even when its subject identity agrees (B-R16).
  if input.expectedTestedHead.len > 0 and input.receiptTestedHead.len == 0:
    result.problems.add "the qualification receipt carries no tested commit"
  if input.expectedTestedHead.len > 0 and input.receiptTestedHead.len > 0 and
     input.receiptTestedHead != input.expectedTestedHead:
    result.problems.add "the receipt tested a different commit"

  # The subject identity. The EXPECTED subject must be present: a gate
  # that compares a receipt with ITSELF establishes nothing (M1-F10).
  if input.expectedSubject.len == 0:
    result.problems.add "the gate has no expected subject identity"
  if input.receiptSubject.len == 0:
    result.problems.add "the qualification receipt carries no subject identity"
  if input.receiptSubject.len > 0 and input.expectedSubject.len > 0 and
     input.receiptSubject != input.expectedSubject:
    result.problems.add "the receipt belongs to a different source subject"

  # The registry identity. A receipt of another registry does not qualify
  # this registry (M1-F19).
  if input.expectedRegistry.len == 0:
    result.problems.add "the gate has no expected registry identity"
  if input.registryIdentity.len == 0:
    result.problems.add "the qualification receipt carries no registry identity"
  if input.registryIdentity.len > 0 and input.expectedRegistry.len > 0 and
     input.registryIdentity != input.expectedRegistry:
    result.problems.add "the receipt belongs to a different witness registry"

  # The duplicated mandatory identities. A duplicated registry is an
  # INVALID registry, not additional coverage (M1-F17, W6A).
  if input.missingRegistries.len > 0:
    result.problems.add "the mandatory registry registers the same " &
      "obligations more than once: " & input.missingRegistries.join(", ")

  # The mandatory suites. A receipt that omits a mandatory suite does not
  # qualify the whole qualification.
  if input.missingSuites.len > 0:
    result.problems.add "the mandatory suites are not all covered: " &
      input.missingSuites.join(", ")

  # The execution records. A receipt that declares counters without
  # carrying the records establishes nothing (M1-F19, W6A).
  if input.missingRecords.len > 0:
    result.problems.add "the mandatory suites carry no execution records: " &
      input.missingRecords.join(", ")

  # The executable identities. A receipt that does not carry the identity
  # of the executables it ran cannot establish what it ran (M1-F19).
  if input.missingExecutables.len > 0:
    result.problems.add "the qualification receipt carries no identity for " &
      "the executables: " & input.missingExecutables.join(", ")
  # The REQUIRED executables. Every one of them must be covered by the
  # identities that the receipt carries. The predecessor required only the
  # four production binaries, so a receipt that carried no identity of a
  # TEST executable satisfied the gate (B-R17).
  if input.absentExecutables.len > 0:
    result.problems.add "the qualification receipt carries no identity for " &
      "the required executables: " & input.absentExecutables.join(", ")

  # The published subject manifest. The coverage of the subject must be
  # verifiable, not merely a cardinality (M1-F16, W6A).
  if input.subjectManifestEntries < 1:
    result.problems.add "the qualification receipt publishes no subject manifest"
  if input.subjectManifestMissing.len > 0:
    result.problems.add "the published subject manifest omits the tracked " &
      "qualification inputs: " & input.subjectManifestMissing.join(", ")

  # The published manifest is compared with the CANONICAL manifest. The
  # comparison is by PATH, MODE and DIGEST, and it is a SET comparison: a
  # published entry that the canonical manifest does not carry is a
  # REJECTION, and a canonical entry that the receipt does not publish is
  # a REJECTION as well (B-R16).
  #
  # The predecessor reconciled the checkout with ITSELF, so a receipt
  # whose manifest held ONE unrelated path satisfied the check.
  if input.publishedManifest.len > 0 or input.canonicalManifest.len > 0:
    var canonical = initTable[string, PublishedManifestEntry]()
    for entry in input.canonicalManifest:
      canonical[entry.path] = entry
    var seen: seq[string] = @[]
    for entry in input.publishedManifest:
      if entry.path in seen:
        result.problems.add "the published subject manifest duplicates the " &
          "path '" & entry.path & "'"
        continue
      seen.add entry.path
      if entry.path notin canonical:
        result.problems.add "the published subject manifest carries the " &
          "untracked path '" & entry.path & "'"
        continue
      let expected = canonical[entry.path]
      if entry.mode != expected.mode:
        result.problems.add "the published subject manifest carries the " &
          "wrong mode for '" & entry.path & "'"
      if entry.digest != expected.digest:
        result.problems.add "the published subject manifest carries the " &
          "wrong digest for '" & entry.path & "'"
    for entry in input.canonicalManifest:
      if entry.path notin seen:
        result.problems.add "the published subject manifest omits the " &
          "tracked input '" & entry.path & "'"
    # A digest that is not a lowercase hexadecimal SHA-256 digest is not a
    # digest (B-R17).
    for entry in input.publishedManifest:
      if entry.digest.len != 64 or not isHexadecimal(entry.digest):
        result.problems.add "the published subject manifest carries a " &
          "malformed digest for '" & entry.path & "'"
        break

  if input.committedEvidenceModified:
    result.problems.add "the committed historical evidence was modified"
  result.ok = result.problems.len == 0
