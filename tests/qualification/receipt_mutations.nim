## The receipt MUTATIONS of the Elephant Ass Wiper qualification.
##
## The module holds the documented mutations of a VALID receipt and the
## constructor of a valid receipt for the CURRENT checkout. The controls
## that apply the mutations live in the sibling module.
##
## The mutations operate on a COPY of the receipt: a ``JsonNode`` is a
## reference, so a mutation that operated on the shared document would
## contaminate every later control (B-R17).

import std/[os, strutils, json, times, options, tables]

import ../../src/eaw/adapters/digest
import ../../src/eaw/qualification/ci_gate
import ../../src/eaw/qualification/subject
import ../../src/eaw/qualification/platform
import ../../src/eaw/qualification/validation
import ../support/harness
import ../support/registry

proc repoRoot*(): string =
  ## The root of the repository.
  currentSourcePath().parentDir().parentDir().parentDir()

proc syntheticReceipt(): (bool, JsonNode, string) =
  ## Builds a VALID receipt for the CURRENT checkout.
  ##
  ## The controls must not depend on the ORDER of the qualification: the
  ## receipt of the current run does not exist while the qualification
  ## suite executes, and a receipt of a PREDECESSOR amendment describes a
  ## DIFFERENT subject that the gate rejects CORRECTLY.
  ##
  ## The receipt is therefore built from the CANONICAL manifest and from
  ## the CANONICAL registry, and it carries a PASSING execution record for
  ## every mandatory obligation. It is a receipt that the PRODUCTION gate
  ## accepts, so a mutation of it must be rejected.
  let manifest = subjectManifest(repoRoot())
  if manifest.authority != saGit:
    return (false, newJObject(),
      "the checkout carries no Git authority for the subject manifest")
  var document = newJObject()
  document["schema_version"] = %ExpectedReceiptSchema
  document["status"] = %"passed"
  # The receipt is SYNTHETIC. It carries no execution evidence, and the
  # document says so, so that a synthetic receipt can never be mistaken
  # for a receipt of a genuine qualification (B-R03).
  document["synthetic"] = %true
  document["synthetic_reason"] = %("the receipt was constructed by the " &
    "qualification suite, and it carries no execution evidence")
  document["subject_authority"] = %"git"
  document["subject_sha256"] = %subjectDigestOf(manifest)
  document["registry_sha256"] = %registryDigest()
  document["tested_head"] = %(observedGitHead(repoRoot()))
  document["mandatory_witnesses_required"] = %uniqueWitnessIds().len
  document["mandatory_witnesses_executed"] = %uniqueWitnessIds().len
  document["assertions_executed"] = %uniqueWitnessIds().len
  # The PRODUCER platform of the synthetic receipt. It is FIXED, and it
  # is deliberately NOT the platform that executes the controls: the
  # aggregate mode must accept a receipt of a REMOTE producer, and the
  # local mode must reject the same receipt (B-R02).
  document["platform"] = %*({"os": "Darwin", "architecture": "arm64"})
  var manifestArray: JsonNode = newJArray()
  for entry in manifest.entries:
    var item = newJObject()
    item["path"] = %entry.path
    item["mode"] = %entry.mode
    item["digest"] = %entry.digest
    manifestArray.add item
  document["subject_manifest"] = manifestArray
  # The EXECUTION RECORDS: one PASSING record for every mandatory
  # obligation, emitted by its registered suite.
  var records: JsonNode = newJArray()
  var suiteNames: seq[string] = @[]
  for witness in allWitnesses():
    var record = newJObject()
    record["schema_version"] = %WitnessSchemaVersion
    record["suite"] = %witness.suite
    record["witness_id"] = %witness.id
    record["case_id"] = %witness.caseId
    record["status"] = %"passed"
    record["assertions_executed"] = %1
    record["assertions_failed"] = %0
    record["assertion_id"] = %(witness.id & "/" & witness.caseId & "#0")
    records.add record
    if witness.suite notin suiteNames:
      suiteNames.add witness.suite
  document["execution_records"] = records
  # The SUITES.
  var suites: JsonNode = newJArray()
  for name in suiteNames:
    var suite = newJObject()
    suite["suite"] = %name
    suite["exit_code"] = %0
    suite["records"] = %1
    suites.add suite
  document["suites"] = suites
  # The EXECUTABLES.
  var executables: JsonNode = newJArray()
  for binary in ["eaw", "gates", "receipt", "ci_gate", "test_unit",
                 "test_integration", "test_contract", "test_process",
                 "test_telemetry", "test_qualification", "tls_probe"]:
    var executable = newJObject()
    executable["binary"] = %binary
    executable["sha256"] = %("a".repeat(64))
    executables.add executable
  document["executables"] = executables
  (true, document, "")

proc withoutKey(node: JsonNode; key: string): JsonNode =
  ## A copy of a JSON object without one key.
  ##
  ## The standard library has no removal operation for a ``JsonNode``
  ## object, so the object is rebuilt. The copy keeps the committed
  ## evidence untouched (F09).
  var result = newJObject()
  if node.kind != JObject:
    return result
  for field in node.keys:
    if field != key:
      result[field] = node[field]
  result

proc withKey(node: JsonNode; key: string; value: JsonNode): JsonNode =
  ## A copy of a JSON object with one key set.
  var result = newJObject()
  if node.kind != JObject:
    return result
  for field in node.keys:
    result[field] = node[field]
  result[key] = value
  result

proc firstRecord(receipt: JsonNode; suite: string): Option[JsonNode] =
  ## The first execution record of a suite.
  if not receipt.hasKey("execution_records") or
     receipt["execution_records"].kind != JArray:
    return none(JsonNode)
  for record in receipt["execution_records"].items:
    if record.kind == JObject and record.hasKey("suite") and
       record["suite"].getStr == suite:
      return some(record)
  none(JsonNode)

proc mutateManifestPath(receipt: var JsonNode; path: string) =
  ## Replaces the published manifest with ONE unrelated path (RC01).
  var replacement: JsonNode = newJArray()
  var entry = newJObject()
  entry["path"] = %path
  entry["mode"] = %"100644"
  entry["digest"] = %("0".repeat(64))
  replacement.add entry
  receipt["subject_manifest"] = replacement

proc mutateManifestDigest(receipt: var JsonNode) =
  ## Changes the digest of the FIRST manifest entry (RC02).
  if receipt["subject_manifest"].kind != JArray:
    return
  let entry = receipt["subject_manifest"][0]
  if entry.kind == JObject and entry.hasKey("digest"):
    entry["digest"] = %("a".repeat(64))

proc duplicateManifestPath(receipt: var JsonNode) =
  ## Duplicates a manifest path (RC03).
  if receipt["subject_manifest"].kind != JArray:
    return
  let first = receipt["subject_manifest"][0]
  if first.kind == JObject:
    receipt["subject_manifest"].add first

proc mutateWitnessStatus(receipt: var JsonNode) =
  ## Changes a witness status to failed (RC04).
  if receipt["execution_records"].kind != JArray:
    return
  var rebuilt: JsonNode = newJArray()
  var mutated = false
  for record in receipt["execution_records"].items:
    if not mutated and record.kind == JObject and
       record.hasKey("suite") and record["suite"].getStr == "unit":
      rebuilt.add withKey(record, "status", %"failed")
      mutated = true
    else:
      rebuilt.add record
  receipt["execution_records"] = rebuilt

proc mutateWitnessSuite(receipt: var JsonNode) =
  ## Changes the suite of a witness (RC05).
  if receipt["execution_records"].kind != JArray:
    return
  var rebuilt: JsonNode = newJArray()
  var mutated = false
  for record in receipt["execution_records"].items:
    if not mutated and record.kind == JObject and
       record.hasKey("suite") and record["suite"].getStr == "telemetry":
      rebuilt.add withKey(record, "suite", %"contract")
      mutated = true
    else:
      rebuilt.add record
  receipt["execution_records"] = rebuilt

proc removeAssertionIdentity(receipt: var JsonNode) =
  ## Removes the assertion identity of a witness (RC06).
  if receipt["execution_records"].kind != JArray:
    return
  var rebuilt: JsonNode = newJArray()
  var mutated = false
  for record in receipt["execution_records"].items:
    if not mutated and record.kind == JObject and
       record.hasKey("suite") and record["suite"].getStr == "unit":
      rebuilt.add withoutKey(record, "assertion_id")
      mutated = true
    else:
      rebuilt.add record
  receipt["execution_records"] = rebuilt

proc duplicateAssertionIdentity(receipt: var JsonNode) =
  ## Duplicates an assertion identity (RC07).
  if receipt["execution_records"].kind != JArray:
    return
  let first = receipt["execution_records"][0]
  if first.kind == JObject:
    receipt["execution_records"].add first

proc removeSuiteExitStatus(receipt: var JsonNode) =
  ## Removes the exit status of a suite (RC08).
  if receipt["suites"].kind != JArray:
    return
  if receipt["suites"].kind != JArray:
    return
  var rebuilt: JsonNode = newJArray()
  var first = true
  for suite in receipt["suites"].items:
    if first and suite.kind == JObject:
      rebuilt.add withoutKey(suite, "exit_code")
      first = false
    else:
      rebuilt.add suite
  receipt["suites"] = rebuilt

proc removeExecutableIdentity(receipt: var JsonNode) =
  ## Removes the identity of a test executable (RC09).
  if receipt["executables"].kind != JArray:
    return
  var kept: JsonNode = newJArray()
  for executable in receipt["executables"].items:
    if executable.kind == JObject and executable.hasKey("binary") and
       executable["binary"].getStr == "test_unit":
      continue
    kept.add executable
  receipt["executables"] = kept

proc mutateSubjectDigest(receipt: var JsonNode) =
  ## Replaces the subject digest with INVALID HEXADECIMAL (RC10).
  receipt["subject_sha256"] = %("z".repeat(64))

proc mutateTestedHead(receipt: var JsonNode) =
  ## Changes the tested commit (RC11).
  receipt["tested_head"] = %("0".repeat(40))

proc removeSubjectAuthority(receipt: var JsonNode) =
  ## Removes the Git subject authority (RC12).
  receipt["subject_authority"] = %"filesystem"

proc forgeSummaryCounters(receipt: var JsonNode) =
  ## Forges the summary counters (RC13).
  receipt["mandatory_witnesses_executed"] = %9999
  receipt["assertions_executed"] = %9999

proc swapPlatforms(receipt: var JsonNode) =
  ## Swaps the platform of the receipt (RC15).
  ##
  ## The swap produces a DIFFERENT producer, so that the receipt no longer
  ## belongs to the expected producer platform.
  if receipt.hasKey("platform") and receipt["platform"].kind == JObject:
    receipt["platform"]["os"] = %"Linux"
    receipt["platform"]["architecture"] = %"x86_64"
export syntheticReceipt, withKey, withoutKey, firstRecord,
  mutateManifestPath, mutateManifestDigest, duplicateManifestPath,
  mutateWitnessStatus, mutateWitnessSuite, removeAssertionIdentity,
  duplicateAssertionIdentity, removeSuiteExitStatus,
  removeExecutableIdentity, mutateSubjectDigest, mutateTestedHead,
  removeSubjectAuthority, forgeSummaryCounters, swapPlatforms
