## Canonical qualification subject identity for Elephant Ass Wiper.
##
## The subject identity answers one question: *which inputs produced this
## qualification?* It must therefore be a function of the content of the
## tracked qualification inputs and of nothing else (R01, R02).
##
## Two properties follow, and both are exercised by the qualification
## witnesses:
##
##  * every tracked input participates, including the JSON fixtures, because
##    a fixture change can change the meaning of a test (R01);
##  * the identity is independent of the checkout location, because two
##    identical checkouts are the same subject (R02).
##
## The manifest is derived from Git when a repository is available, because
## Git is the only authority on what is *tracked*. A working tree without a
## Git repository falls back to a filesystem walk, which is the honest
## behaviour for an exported source tree.

import std/[os, strutils, algorithm]

import ../adapters/digest
import ../adapters/process_runner

type
  SubjectEntry* = object
    ## One tracked qualification input.
    path*: string
      ## The repository-relative path. Always uses ``/`` separators.
    mode*: string
      ## The executable bit, ``"100644"`` or ``"100755"``.
    digest*: string
      ## The SHA-256 digest of the content.

  SubjectAuthority* = enum
    ## How the canonical subject was derived.
    saGit
      ## The subject was derived from the Git manifest. This is the only
      ## authoritative mode (B04).
    saFilesystem
      ## The subject was derived from a filesystem walk, because the tree
      ## carries no Git repository at all. This is the explicit, separate,
      ## non-Git qualification mode (B04).
    saUnavailable
      ## The authority could not be established. The subject is NOT
      ## authoritative, and the qualification must fail (B04).

  SubjectManifest* = object
    ## The complete, canonical qualification subject.
    entries*: seq[SubjectEntry]
      ## The tracked inputs, sorted by path.
    excluded*: seq[string]
      ## The documented exclusion rules, as repository-relative prefixes.
    authority*: SubjectAuthority
      ## How the subject was derived.
    detail*: string
      ## A short, sanitized explanation of a non-authoritative subject.

const
  SubjectRoots* = ["src", "tests", "tools"]
    ## The tracked source roots that always participate.
  SubjectFiles* = ["Makefile", "eaw.nimble", "LICENSE", "AGENTS.md", "README.md",
                   "CONTRIBUTING.md"]
    ## The tracked top-level files that always participate.
  SubjectWorkflowDir* = ".github/workflows"
    ## The tracked CI definition, which participates.
  SubjectToolchainDir* = "ci"
    ## The tracked toolchain digests, which participate.
    ##
    ## The digests of the pinned compiler are a QUALIFICATION INPUT: the
    ## compiler that produces the qualification is the compiler that the
    ## digests describe, and a change of the digests changes what the
    ## qualification actually ran (B-R01).

  SubjectExclusions* = [
    ".factory/evidence",
    "bin",
    ".nimcache"]
    ## The documented exclusions.
    ##
    ## The evidence directory is excluded because committing a receipt must
    ## not invalidate its own subject. The build outputs are excluded because
    ## they are derived, not inputs.

proc relativePath*(root: string, path: string): string =
  ## The repository-relative path of an absolute path.
  ##
  ## The separators are always ``/``, so the identity does not depend on the
  ## platform of the checkout (R02).
  let prefix = root / ""
  if path.startsWith(prefix):
    var relative = path[prefix.len .. ^1]
    relative = relative.replace("\\", "/")
    while relative.len > 0 and relative[0] == '/':
      relative = relative[1 .. ^1]
    return relative
  path.replace("\\", "/")

proc isExcluded*(relative: string): bool =
  ## True when a repository-relative path is excluded from the subject.
  for rule in SubjectExclusions:
    if relative == rule or relative.startsWith(rule & "/"):
      return true
  false

proc modeOf(path: string): string =
  ## The mode of a file, reduced to the executable bit.
  try:
    let permissions = getFilePermissions(path)
    if fpUserExec in permissions:
      return "100755"
  except IOError, OSError:
    discard
  "100644"

proc walkSubject(root: string): seq[SubjectEntry] =
  ## Collects the subject entries from the filesystem.
  ##
  ## This is the fallback for a tree without a Git index. It covers exactly
  ## the documented roots, so it cannot silently widen the subject.
  for name in SubjectFiles:
    let candidate = root / name
    if fileExists(candidate):
      result.add(SubjectEntry(path: relativePath(root, candidate),
        mode: modeOf(candidate), digest: sha256File(candidate)))
  for rootDir in SubjectRoots:
    let candidate = root / rootDir
    if not dirExists(candidate):
      continue
    for path in walkDirRec(candidate):
      if not fileExists(path):
        continue
      let relative = relativePath(root, path)
      if isExcluded(relative):
        continue
      result.add(SubjectEntry(path: relative, mode: modeOf(path),
        digest: sha256File(path)))
  let workflow = root / SubjectWorkflowDir
  if dirExists(workflow):
    for path in walkDirRec(workflow):
      if not fileExists(path):
        continue
      let relative = relativePath(root, path)
      if isExcluded(relative):
        continue
      result.add(SubjectEntry(path: relative, mode: modeOf(path),
        digest: sha256File(path)))

proc gitRecords(root: string; args: seq[string]): (seq[string], bool) =
  ## Runs a read-only Git command and returns its NUL delimited records.
  ##
  ## Git is consulted through the bounded process runner, so a hanging Git
  ## cannot block the qualification. The argument vector is never a command
  ## string (PROC-01).
  ##
  ## The second result reports whether the command SUCCEEDED. A Git command
  ## that fails is never treated as an empty result: an empty result and a
  ## failed command are different facts (B04).
  ##
  ## The output is split on the NUL byte and NEVER on a newline. A Git
  ## listing is NUL delimited, and a path that contains a newline is a
  ## legitimate path: splitting the producer's delimiter on a different
  ## delimiter collapses the whole listing into one record (F16).
  let executable = findExe("git")
  if executable.len == 0:
    return (@[], false)
  let execution = runBoundedProcess(executable, args, 10000, 8 * 1024 * 1024,
    root)
  if execution.outcome != poCompleted:
    return (@[], false)
  if execution.exitCode != 0:
    return (@[], false)
  var records: seq[string] = @[]
  for record in execution.stdout.split('\x00'):
    if record.len > 0:
      records.add(record)
  (records, true)

proc isGitRepository*(root: string): bool =
  ## True when the root carries a Git repository.
  ##
  ## The presence of the repository is checked BEFORE Git is consulted, so
  ## that a tree without Git can be qualified in the explicit non-Git mode
  ## while a tree WITH Git that cannot be consulted fails closed (B04).
  let listing = root / ".git"
  dirExists(listing) or fileExists(listing)

proc gitManifest*(root: string): (seq[SubjectEntry], bool) =
  ## Reads the tracked subject from the Git index of a repository.
  ##
  ## The result is (entries, ok). The second result is false when the tree
  ## is not a Git repository, or when Git cannot be consulted. In that case
  ## the caller falls back to the filesystem walk.
  ##
  ## Git is the authority on what is tracked. A file that is not tracked is
  ## not a qualification input, even when it exists in the working tree.
  let listing = root / ".git"
  if not dirExists(listing) and not fileExists(listing):
    return (@[], false)
  # The NUL delimited output is used: a newline delimited listing cannot
  # represent a path that contains a newline (B04).
  let (records, ok) = gitRecords(root, @["ls-files", "--stage", "-z"])
  if not ok:
    # The Git command FAILED. That is not an empty manifest: it is a
    # failure of the authority, and the caller must not silently downgrade
    # to a weaker, filesystem-derived subject (B04).
    return (@[], false)
  if records.len == 0:
    # The manifest is genuinely empty: the repository tracks no file at all.
    return (@[], true)
  var entries: seq[SubjectEntry] = @[]
  var seen: seq[string] = @[]
  for record in records:
    # The format is "<mode> <sha> <stage>\t<path>", NUL delimited.
    let tab = record.find('\t')
    if tab < 0:
      # A malformed record is REJECTED. Skipping it would let the subject
      # silently omit a tracked input (F16).
      return (@[], false)
    let meta = record[0 ..< tab]
    let path = record[tab + 1 .. ^1]
    if path.len == 0:
      return (@[], false)
    let parts = meta.split(' ')
    if parts.len != 3:
      return (@[], false)
    # The stage must be resolved. A conflicted index carries stages 1, 2
    # and 3 and therefore has no single authoritative content, so the
    # qualification fails closed on it (F16, W0B).
    if parts[2] != "0":
      return (@[], false)
    if parts[0].len != 6:
      return (@[], false)
    let relative = path.replace("\\", "/")
    if relative in seen:
      # A duplicated path is a malformed index, not a second subject entry.
      return (@[], false)
    seen.add(relative)
    if isExcluded(relative):
      continue
    let absolute = root / relative
    if not fileExists(absolute):
      # A tracked file that is missing from the working tree cannot be
      # hashed. The caller fails closed on the unreadable input.
      return (@[], false)
    entries.add(SubjectEntry(path: relative, mode: parts[0],
      digest: sha256File(absolute)))
  (entries, true)

proc subjectManifest*(root: string): SubjectManifest =
  ## The canonical qualification subject of a repository root.
  ##
  ## The manifest is sorted by the repository-relative path, so the identity
  ## is a pure function of the content (R02).
  ##
  ## The authority is NEVER silently downgraded (B04):
  ##
  ##  * a Git checkout yields the Git manifest;
  ##  * a tree WITHOUT Git yields the explicit non-Git filesystem mode;
  ##  * a tree WITH Git that cannot be consulted yields NO authoritative
  ##    subject at all, and the qualification fails.
  if isGitRepository(root):
    let (entries, ok) = gitManifest(root)
    if ok:
      result.entries = entries
      result.authority = saGit
    else:
      # The Git authority exists but could not be acquired. The subject is
      # NOT authoritative (B04).
      result.entries = @[]
      result.authority = saUnavailable
      result.detail = "the Git manifest could not be acquired"
  else:
    # The explicit, separate, non-Git qualification mode (B04).
    result.entries = walkSubject(root)
    result.authority = saFilesystem
    result.detail = "the tree carries no Git repository"
  result.entries.sort(proc(a, b: SubjectEntry): int = cmp(a.path, b.path))
  for rule in SubjectExclusions:
    result.excluded.add rule

proc reconcileSubjectPaths*(root: string; manifest: SubjectManifest):
                           seq[string] =
  ## The tracked paths that the subject FAILED to cover.
  ##
  ## The conservation invariant of the subject is a set EQUALITY:
  ##
  ##   expected tracked qualification paths
  ##     = successfully parsed Git index paths
  ##     = successfully hashed subject paths
  ##     = published manifest paths
  ##
  ## This procedure reports every eligible tracked path that the published
  ## manifest does not cover. An EMPTY result is the proof of the
  ## invariant; a non-empty result is a subject that shrank (F16, W0B).
  ##
  ## The comparison is against the Git index itself, so an omitted path is
  ## detected even when the whole subject is wrong.
  if manifest.authority != saGit:
    return @[]
  let (records, ok) = gitRecords(root, @["ls-files", "--stage", "-z"])
  if not ok:
    return @["the Git index could not be acquired"]
  var published: seq[string] = @[]
  for entry in manifest.entries:
    published.add entry.path
  var missing: seq[string] = @[]
  for record in records:
    let tab = record.find('\t')
    if tab < 0:
      missing.add "a malformed Git index record"
      continue
    let relative = record[tab + 1 .. ^1].replace("\\", "/")
    if isExcluded(relative):
      continue
    if relative notin published:
      missing.add relative
  missing

proc untrackedSubjectInputs*(root: string): seq[string] =
  ## The ELIGIBLE files that the Git index does not track.
  ##
  ## The subject covers the TRACKED qualification inputs. An UNTRACKED
  ## file that lives under an eligible root is a file that the compiler
  ## may consume and that the qualification may consume, and it does not
  ## participate in the subject identity. Such a tree therefore executes
  ## code that the published subject does not cover (W0).
  ##
  ## The result is the list of the untracked paths. A non-empty result
  ## invalidates the subject qualification: the inputs must be committed
  ## before the subject is qualified.
  if not isGitRepository(root):
    # The explicit, separate, non-Git qualification mode has no notion of
    # tracking, and therefore no untracked input (B04).
    return @[]
  let (records, ok) = gitRecords(root, @["ls-files", "--others",
    "--exclude-standard", "-z"])
  if not ok:
    # The Git command FAILED. That is not an empty listing: the authority
    # could not be acquired, and the caller must not treat the failure as
    # a clean tree.
    return @["the untracked files of the working tree could not be acquired"]
  var untracked: seq[string] = @[]
  for record in records:
    let relative = record.replace("\\", "/")
    if relative.len == 0:
      continue
    if isExcluded(relative):
      continue
    # Only the ELIGIBLE roots participate in the subject. A file outside
    # them is not a qualification input, and its presence is not a defect
    # of the subject.
    var eligible = false
    for rootDir in SubjectRoots:
      if relative == rootDir or relative.startsWith(rootDir & "/"):
        eligible = true
        break
    if eligible:
      untracked.add relative
  untracked

proc trackedSubjectInputCount*(root: string): int =
  ## The number of ELIGIBLE inputs that the Git index tracks.
  ##
  ## The count is the EXPECTED size of the subject. It is acquired from
  ## the Git index itself, and it is never hardcoded, so that the
  ## conservation invariant of the subject is VERIFIABLE (W0).
  ##
  ## The result is the count of the tracked paths that are not excluded by
  ## the documented exclusion rules. A tree without a Git repository has no
  ## tracked input, because the non-Git mode is a separate, explicit mode
  ## (B04).
  if not isGitRepository(root):
    return 0
  let (records, ok) = gitRecords(root, @["ls-files", "--stage", "-z"])
  if not ok:
    return 0
  var count = 0
  for record in records:
    let tab = record.find('\t')
    if tab < 0:
      continue
    let relative = record[tab + 1 .. ^1].replace("\\", "/")
    if relative.len == 0:
      continue
    if isExcluded(relative):
      continue
    inc count
  count

proc `$`*(authority: SubjectAuthority): string =
  case authority
  of saGit: "git"
  of saFilesystem: "filesystem"
  of saUnavailable: "unavailable"

proc subjectDigestOf*(manifest: SubjectManifest): string =
  ## The SHA-256 content digest of a subject manifest.
  ##
  ## The accumulator binds the repository-relative path, the mode and the
  ## content digest of every entry. The absolute path of the checkout never
  ## participates, so moving a checkout does not change the identity (R02).
  var accumulator = ""
  for entry in manifest.entries:
    accumulator.add entry.path & "\x00" & entry.mode & "\x00" &
      entry.digest & "\n"
  sha256(accumulator)

proc subjectDigest*(root: string): string =
  ## The SHA-256 content digest of the qualification subject of a root.
  subjectDigestOf(subjectManifest(root))

proc subjectFileCount*(root: string): int =
  subjectManifest(root).entries.len

proc unreadableSubjectInputs*(manifest: SubjectManifest): seq[string] =
  ## The mandatory inputs whose content could not be read.
  ##
  ## An unreadable mandatory input is a failure of the qualification, never
  ## an empty content digest (W1, subject contract).
  for entry in manifest.entries:
    if entry.digest.len != 64:
      result.add entry.path
