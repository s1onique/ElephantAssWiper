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

import std/[json, strutils]

type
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

  CiGateResult* = object
    ## The result of the gate evaluation.
    ok*: bool
    problems*: seq[string]
      ## The human readable reasons of the rejection.

proc evaluateCiGate*(input: CiGateInput): CiGateResult =
  ## Evaluates one qualification run against the CI gate rules.
  ##
  ## The result reports whether the run may count as a qualification. Every
  ## rejection is reported, so that a reader sees why the gate failed.
  if input.platform.actualOs.len > 0 and
     input.platform.actualOs != input.platform.expectedOs:
    result.problems.add "the operating system of the run is not the expected one"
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
  if input.receiptSubject.len > 0 and input.expectedSubject.len > 0 and
     input.receiptSubject != input.expectedSubject:
    result.problems.add "the receipt belongs to a different source subject"
  if input.committedEvidenceModified:
    result.problems.add "the committed historical evidence was modified"
  result.ok = result.problems.len == 0
