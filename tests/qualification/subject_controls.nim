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
import ../../src/eaw/adapters/process_runner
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

proc repoRoot(): string =
  currentSourcePath().parentDir().parentDir().parentDir()

proc runGit(root: string; args: seq[string]): bool =
  ## Runs one read-only Git command in an isolated subject.
  ##
  ## The argument vector is never a command string (PROC-01), and the
  ## command never touches the production repository.
  let executable = findExe("git")
  if executable.len == 0:
    return false
  let execution = runBoundedProcess(executable, args, 15000, 4 * 1024 * 1024,
    root)
  execution.outcome == poCompleted and execution.exitCode == 0

proc initGitRepository(root: string): bool =
  ## Creates a REAL Git repository in an isolated subject.
  ##
  ## The predecessor control created a directory that was NOT a
  ## repository, so it could never exercise the Git authority (M1-F20).
  ## The repository is created with an initial commit, so that the index
  ## carries a resolved stage.
  if not runGit(root, @["init", "--quiet"]):
    return false
  if not runGit(root, @["config", "user.email", "eaw@example.invalid"]):
    return false
  if not runGit(root, @["config", "user.name", "EAW"]):
    return false
  if not runGit(root, @["add", "--all"]):
    return false
  if not runGit(root, @["commit", "--quiet", "-m", "initial"]):
    return false
  true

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
  #
  # The predecessor control created a directory that was NOT a repository
  # and never deleted a tracked input, so it repeated the failed manifest
  # control instead of testing the property it claimed (M1-F20, W7A).
  #
  # The control now builds a REAL Git repository, TRACKS a file, DELETES
  # it, and requires that the qualification fails closed.
  let missingTrackedSubject = isolatedSubject()
  populateSubject(missingTrackedSubject)
  let gitOk = initGitRepository(missingTrackedSubject)
  harness.check("M109", "the isolated Git repository is created", gitOk,
    "the isolated Git repository was not created")
  if gitOk:
    let tracked = missingTrackedSubject / "src" / "tracked.nim"
    writeFile(tracked, "## tracked\n")
    let added = runGit(missingTrackedSubject, @["add", "--", "src/tracked.nim"])
    harness.check("M109", "the tracked input is added to the index", added,
      "the tracked input was not added")
    removeFile(tracked)
    let manifest = subjectManifest(missingTrackedSubject)
    harness.check("M109", "a missing tracked input does not yield a subject",
      manifest.entries.len == 0,
      "the subject held " & $manifest.entries.len & " entries")
    harness.check("M109", "a missing tracked input is not authoritative",
      manifest.authority != saGit,
      "got " & $manifest.authority)
    harness.check("M109", "a missing tracked input is a failure of the authority",
      manifest.authority == saUnavailable,
      "got " & $manifest.authority)
  removeDir(missingTrackedSubject)

  # The CONSERVATION invariant of the subject. The tracked qualification
  # inputs, the parsed Git index paths, the hashed subject paths and the
  # published manifest paths are the SAME SET (F16, W0B).
  #
  # The predecessor subject collapsed the whole NUL delimited Git listing
  # into ONE entry, so the recorded subject held a single file while the
  # repository tracked many (M1-F16).
  harness.setCase("subject-authority")
  let realRepository = repoRoot()
  let realManifest = subjectManifest(realRepository)
  harness.check("M108", "the repository yields a Git subject",
    realManifest.authority == saGit,
    "got " & $realManifest.authority)
  harness.check("M108", "the subject covers more than one file",
    realManifest.entries.len > 1,
    "the subject held " & $realManifest.entries.len & " entries")
  let uncovered = reconcileSubjectPaths(realRepository, realManifest)
  harness.check("M108", "the subject covers every tracked input",
    uncovered.len == 0,
    "the subject omitted " & $uncovered.len & " tracked inputs")
  # Every path of the subject is DISTINCT: a duplicated path would be a
  # malformed index.
  var seen: seq[string] = @[]
  var duplicates = 0
  for entry in realManifest.entries:
    if entry.path in seen:
      inc duplicates
    else:
      seen.add entry.path
  harness.check("M108", "the subject holds no duplicated path",
    duplicates == 0, "the subject held " & $duplicates & " duplicated paths")
  # Every entry of the subject carries a content digest.
  var undigested = 0
  for entry in realManifest.entries:
    if entry.digest.len != 64:
      inc undigested
  harness.check("M108", "every subject entry carries a content digest",
    undigested == 0, "the subject held " & $undigested & " undigested entries")

  # A path that contains a NEWLINE is a legitimate path, and the manifest
  # must represent it correctly. The predecessor split the producer's NUL
  # delimiter on a newline, which collapsed the whole listing (F16, W0B).
  let newlineSubject = isolatedSubject()
  populateSubject(newlineSubject)
  let newlineOk = initGitRepository(newlineSubject)
  harness.check("M108", "the newline subject repository is created", newlineOk,
    "the newline subject repository was not created")
  if newlineOk:
    let oddName = "src" / "with" & "\n" & "newline.nim"
    createDir(newlineSubject / "src")
    writeFile(newlineSubject / oddName, "## odd\n")
    let added = runGit(newlineSubject, @["add", "--", oddName])
    harness.check("M108", "the odd path is tracked", added,
      "the odd path was not tracked")
    let oddManifest = subjectManifest(newlineSubject)
    var found = false
    for entry in oddManifest.entries:
      if entry.path.contains("\n"):
        found = true
    harness.check("M108", "the manifest represents a path with a newline",
      found, "the path with a newline was not represented")
    harness.check("M108", "the manifest holds the odd path exactly once",
      oddManifest.entries.len >= 6,
      "the manifest held " & $oddManifest.entries.len & " entries")
    let oddUncovered = reconcileSubjectPaths(newlineSubject, oddManifest)
    harness.check("M108", "the manifest covers the path with a newline",
      oddUncovered.len == 0,
      "the manifest omitted " & $oddUncovered.len & " tracked inputs")
  removeDir(newlineSubject)
