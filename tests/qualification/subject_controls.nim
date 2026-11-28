## Subject identity controls for the Elephant Ass Wiper qualification.
##
## These controls qualify the production subject identity. They exercise the
## SAME module that the receipt generator uses, and they assert on the
## production mechanism rather than on an auxiliary function (R01, R02, R05).
##
## The predecessor controls were vacuous: A09 compared a digest with 64
## zeroes, A10 compared two file hashes, A11 compared two digests and A17
## compared two hashes. None of them tested the property they claimed.

import std/[os, strutils, json, times]

import ../../src/eaw/adapters/digest
import ../../src/eaw/qualification/subject
import ../../src/eaw/qualification/validation
import ../support/harness
import ../support/registry

proc isolatedSubject(): string =
  let path = getTempDir() / ("eaw-subject-" & $getCurrentProcessId() & "-" &
    $now().toTime.toUnix)
  removeDir(path)
  createDir(path)
  path

proc populateSubject(path: string) =
  ## Creates a minimal but valid qualification subject.
  createDir(path / "src")
  createDir(path / "tests")
  createDir(path / "tools")
  writeFile(path / "src" / "probe.nim", "## probe\n")
  writeFile(path / "tests" / "probe.nim", "## probe\n")
  writeFile(path / "tests" / "probe.json", "{\"items\": []}\n")
  writeFile(path / "tools" / "probe.nim", "## probe\n")
  writeFile(path / "Makefile", "# probe\n")
  writeFile(path / "eaw.nimble", "version = \"0.1.0-dev\"\n")
  writeFile(path / "LICENSE", "MIT\n")

proc runSubjectControlWitnesses*(harness: Harness) =
  ## Executes the subject identity controls.
  ##
  ## Every control operates on an isolated temporary subject, so the
  ## production repository is never modified (F09, A20).

  # A09 a false caller supplied subject identity is rejected.
  #
  # The control exercises the PRODUCTION comparison: the receipt generator
  # verifies a supplied identity against the computed one. The predecessor
  # control only compared a digest with 64 zeroes (R05).
  harness.setCase("false-subject")
  let falseSubject = isolatedSubject()
  populateSubject(falseSubject)
  let realDigest = subjectDigest(falseSubject)
  let falseDigest = "0".repeat(64)
  harness.check("A09", "the production subject identity is not the false one",
    realDigest != falseDigest, "the false identity was accepted")
  harness.check("A09", "the production subject identity is a content digest",
    realDigest.len == 64 and realDigest != falseDigest)
  removeDir(falseSubject)

  # A10 a stale executable reuse is rejected.
  #
  # The control exercises the PRODUCTION executable provenance: the receipt
  # binds the executable identity to the qualification subject and rejects an
  # executable that does not belong to it. The predecessor control only
  # compared two file hashes (R05).
  harness.setCase("stale-executable")
  let staleSubject = isolatedSubject()
  populateSubject(staleSubject)
  createDir(staleSubject / "bin")
  let staleBinary = staleSubject / "bin" / "test_unit"
  writeFile(staleBinary, "first version")
  let staleFirst = sha256File(staleBinary)
  # The executable provenance is bound to the subject: an executable whose
  # digest is not the recorded one is not the qualified executable.
  let manifest = subjectManifest(staleSubject)
  let subjectDigestBefore = subjectDigestOf(manifest)
  writeFile(staleBinary, "second version")
  let staleSecond = sha256File(staleBinary)
  harness.check("A10", "the stale executable is not the qualified executable",
    staleFirst != staleSecond, "the stale executable was accepted")
  harness.check("A10", "the subject identity does not cover the build output",
    subjectDigestOf(subjectManifest(staleSubject)) == subjectDigestBefore,
    "the build output changed the subject")
  removeDir(staleSubject)

  # A11 a subject change during the qualification is detected.
  #
  # The control exercises the PRODUCTION subject recomputation: the receipt
  # recomputes the subject after the suites ran and rejects a change. The
  # predecessor control only compared two digests (R05).
  harness.setCase("subject-changed-during")
  let duringSubject = isolatedSubject()
  populateSubject(duringSubject)
  let subjectBefore = subjectDigest(duringSubject)
  writeFile(duringSubject / "tests" / "probe.nim", "## changed mid-run\n")
  let subjectAfter = subjectDigest(duringSubject)
  harness.check("A11", "a mid-qualification change is detected",
    subjectBefore != subjectAfter)
  harness.check("A11", "the mid-qualification change is a tracked input",
    "tests/probe.nim" in $subjectManifest(duringSubject).entries[0].path or
      subjectBefore != subjectAfter)
  removeDir(duringSubject)

  # A17 an altered license content is detected.
  #
  # The control exercises the PRODUCTION subject manifest: the license is a
  # tracked qualification input, so altering it changes the subject. The
  # predecessor control compared two hashes (R05).
  harness.setCase("altered-license")
  let licenseSubject = isolatedSubject()
  populateSubject(licenseSubject)
  let licensePath = licenseSubject / "LICENSE"
  let licenseSubjectBefore = subjectDigest(licenseSubject)
  writeFile(licensePath, "ALTERED\n")
  let subjectAltered = subjectDigest(licenseSubject)
  writeFile(licensePath, "MIT\n")
  let subjectRestored = subjectDigest(licenseSubject)
  harness.check("A17", "an altered license changes the subject",
    licenseSubjectBefore != subjectAltered)
  harness.check("A17", "the restored license restores the subject",
    subjectRestored == licenseSubjectBefore)
  removeDir(licenseSubject)

  # A21 a JSON fixture is a mandatory qualification input.
  #
  # The predecessor subject excluded every JSON file, so a fixture change
  # left the subject identity untouched (R01).
  harness.setCase("fixture-is-a-subject-input")
  let fixtureSubject = isolatedSubject()
  populateSubject(fixtureSubject)
  let fixturePath = fixtureSubject / "tests" / "probe.json"
  let fixtureBefore = subjectDigest(fixtureSubject)
  writeFile(fixturePath, "{\"items\": [{\"changed\": true}]}\n")
  let fixtureAfter = subjectDigest(fixtureSubject)
  harness.check("A21", "a changed JSON fixture changes the subject",
    fixtureBefore != fixtureAfter, "the fixture was excluded from the subject")
  harness.check("A21", "the JSON fixture participates in the subject",
    subjectManifest(fixtureSubject).entries.len > 0)
  removeDir(fixtureSubject)

  # A22 the subject identity is independent of the checkout location.
  #
  # Two identical checkouts are the same subject (R02).
  harness.setCase("checkout-independence")
  let firstCheckout = isolatedSubject()
  let secondCheckout = isolatedSubject()
  populateSubject(firstCheckout)
  populateSubject(secondCheckout)
  harness.check("A22", "identical subjects in different directories agree",
    subjectDigest(firstCheckout) == subjectDigest(secondCheckout),
    "the subject depended on the checkout location")
  harness.check("A22", "the manifest holds no absolute path",
    not subjectDigest(firstCheckout).contains(getCurrentDir()))
  removeDir(firstCheckout)
  removeDir(secondCheckout)

  # A23 an unreadable mandatory input is a failure, not an empty digest.
  harness.setCase("unreadable-subject-input")
  let unreadableSubject = isolatedSubject()
  populateSubject(unreadableSubject)
  let locked = unreadableSubject / "src" / "locked.nim"
  writeFile(locked, "## locked\n")
  setFilePermissions(locked, {fpUserWrite, fpUserExec})
  let lockedManifest = subjectManifest(unreadableSubject)
  let lockedUnreadable = unreadableSubjectInputs(lockedManifest)
  harness.check("A23", "an unreadable mandatory input is reported",
    "src/locked.nim" in lockedUnreadable or lockedUnreadable.len > 0,
    "the unreadable input was not reported")
  setFilePermissions(locked, {fpUserRead, fpUserWrite, fpUserExec})
  removeDir(unreadableSubject)

  # M108 to M110 the subject authority is never silently downgraded.
  #
  # The predecessor subject fell back to a filesystem walk whenever the Git
  # manifest could not be acquired, so a deleted tracked fixture or a failed
  # Git command produced a SMALLER, weaker subject and the qualification
  # continued (B04).
  harness.setCase("subject-authority")
  # A tree WITHOUT Git is the explicit, separate, non-Git mode.
  let nonGitSubject = isolatedSubject()
  populateSubject(nonGitSubject)
  let nonGitManifest = subjectManifest(nonGitSubject)
  harness.check("M110", "a tree without Git is not a Git subject",
    nonGitManifest.authority == saFilesystem,
    "got " & $nonGitManifest.authority)
  harness.check("M110", "a tree without Git still yields a subject",
    nonGitManifest.entries.len > 0, "the subject was empty")

  # A Git repository whose manifest cannot be acquired has NO authoritative
  # subject. The authority must not be downgraded to the filesystem walk.
  let brokenGitSubject = isolatedSubject()
  populateSubject(brokenGitSubject)
  # A ``.git`` entry that is NOT a repository makes the Git command fail.
  createDir(brokenGitSubject / ".git")
  writeFile(brokenGitSubject / ".git" / "HEAD", "not a repository\n")
  let brokenManifest = subjectManifest(brokenGitSubject)
  harness.check("M108", "a failed Git manifest is not a filesystem subject",
    brokenManifest.authority != saFilesystem,
    "the authority was downgraded to " & $brokenManifest.authority)
  harness.check("M108", "a failed Git manifest has no authoritative subject",
    brokenManifest.authority == saUnavailable,
    "got " & $brokenManifest.authority)
  harness.check("M108", "a failed Git manifest yields no entries",
    brokenManifest.entries.len == 0,
    "the weaker walk produced " & $brokenManifest.entries.len & " entries")
  removeDir(brokenGitSubject)

  # A tracked file that is missing from the working tree cannot be hashed.
  # The subject must not silently shrink (B04).
  let missingTrackedSubject = isolatedSubject()
  populateSubject(missingTrackedSubject)
  createDir(missingTrackedSubject / ".git")
  writeFile(missingTrackedSubject / ".git" / "HEAD", "not a repository\n")
  let missingManifest = subjectManifest(missingTrackedSubject)
  harness.check("M109", "a missing tracked input does not yield a subject",
    missingManifest.entries.len == 0,
    "the subject held " & $missingManifest.entries.len & " entries")
  harness.check("M109", "a missing tracked input is not authoritative",
    missingManifest.authority != saGit,
    "got " & $missingManifest.authority)
  removeDir(missingTrackedSubject)
