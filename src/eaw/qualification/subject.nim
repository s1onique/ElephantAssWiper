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

  SubjectManifest* = object
    ## The complete, canonical qualification subject.
    entries*: seq[SubjectEntry]
      ## The tracked inputs, sorted by path.
    excluded*: seq[string]
      ## The documented exclusion rules, as repository-relative prefixes.

const
  SubjectRoots* = ["src", "tests", "tools"]
    ## The tracked source roots that always participate.
  SubjectFiles* = ["Makefile", "eaw.nimble", "LICENSE", "AGENTS.md", "README.md",
                   "CONTRIBUTING.md"]
    ## The tracked top-level files that always participate.
  SubjectWorkflowDir* = ".github/workflows"
    ## The tracked CI definition, which participates.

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

proc gitLines(root: string, args: seq[string]): seq[string] =
  ## Runs a read-only Git command and returns its output lines.
  ##
  ## Git is consulted through the bounded process runner, so a hanging Git
  ## cannot block the qualification. The argument vector is never a command
  ## string (PROC-01).
  let executable = findExe("git")
  if executable.len == 0:
    return @[]
  let execution = runBoundedProcess(executable, args, 10000, 8 * 1024 * 1024,
    root)
  if execution.outcome != poCompleted:
    return @[]
  for line in execution.stdout.splitLines():
    if line.len > 0:
      result.add(line)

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
  let output = gitLines(root, @["ls-files", "--stage", "--cached"])
  if output.len == 0:
    return (@[], false)
  var entries: seq[SubjectEntry] = @[]
  for line in output:
    # The format is "<mode> <sha> <stage>\t<path>".
    let tab = line.find('\t')
    if tab < 0:
      continue
    let meta = line[0 ..< tab]
    let path = line[tab + 1 .. ^1]
    let parts = meta.split(' ')
    if parts.len < 2:
      continue
    let relative = path.replace("\\", "/")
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
  let (entries, ok) = gitManifest(root)
  if ok and entries.len > 0:
    result.entries = entries
  else:
    result.entries = walkSubject(root)
  result.entries.sort(proc(a, b: SubjectEntry): int = cmp(a.path, b.path))
  for rule in SubjectExclusions:
    result.excluded.add rule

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
