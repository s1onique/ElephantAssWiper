## The observed platform identity of a qualification run.
##
## The platform is OBSERVED, never declared. A gate that compares a declared
## platform with an observed one must be able to obtain the observed values
## from ONE place, so that the receipt generator, the CI gate and the
## negative controls never disagree about what "Linux x86_64" means
## (F18, F19, W0D).
##
## The module is deliberately tiny: it observes, and it names.

import std/[os, strutils, times]

import ../adapters/digest
import ../adapters/process_runner

proc observedOperatingSystem*(): string =
  ## The operating system of the running system.
  ##
  ## The name is normalised, so that the comparison with the expected
  ## operating system does not depend on the spelling of the platform.
  when defined(macosx):
    "Darwin"
  elif defined(linux):
    "Linux"
  elif defined(windows):
    "Windows"
  else:
    ""

proc observedArchitecture*(): string =
  ## The architecture of the running system.
  ##
  ## The name is normalised, so that the comparison with the expected
  ## architecture does not depend on the spelling of the platform.
  when defined(arm64):
    "arm64"
  elif defined(aarch64):
    "arm64"
  elif defined(amd64):
    "x86_64"
  elif defined(x86_64):
    "x86_64"
  else:
    ""

proc observedNimVersion*(): string =
  ## The version of the compiler that is running the qualification.
  ##
  ## The version is read from the COMPILER ITSELF and never from a constant:
  ## a receipt that declares a version it did not run under is a false
  ## identity (F18, W0D).
  let executable = findExe("nim")
  if executable.len == 0:
    return ""
  let execution = runBoundedProcess(executable, @["--version"], 10000,
    256 * 1024)
  if execution.outcome != poCompleted or execution.exitCode != 0:
    return ""
  for line in execution.stdout.splitLines():
    let trimmed = line.strip()
    if trimmed.len == 0:
      continue
    # The version line reads "Nim Compiler Version 2.2.4 [MacOSX: arm64]".
    let marker = trimmed.find("Version ")
    if marker < 0:
      continue
    var rest = trimmed[marker + "Version ".len .. ^1]
    let bracket = rest.find('[')
    if bracket >= 0:
      rest = rest[0 ..< bracket]
    return rest.strip()
  ""

proc observedGitHead*(root: string): string =
  ## The commit that is checked out at the root.
  ##
  ## An empty result means that the commit could not be established. The
  ## receipt records the absence rather than inventing an identity
  ## (F18, W0D).
  let executable = findExe("git")
  if executable.len == 0:
    return ""
  let execution = runBoundedProcess(executable, @["rev-parse", "HEAD"], 10000,
    256 * 1024, root)
  if execution.outcome != poCompleted or execution.exitCode != 0:
    return ""
  execution.stdout.strip()

proc qualificationRunId*(subject: string): string =
  ## The identity of ONE qualification run.
  ##
  ## The run identity binds the subject, the platform and the moment of the
  ## run. It is deliberately NOT the tested commit: the receipt is published
  ## in a later, evidence-only commit, and a self-referential commit
  ## identity would be unsatisfiable (F18, W0D).
  var accumulator = subject & "\x00" & observedOperatingSystem() & "\x00" &
    observedArchitecture() & "\x00" & observedNimVersion() & "\x00" &
    $now().toTime.toUnix & "\x00" & $getCurrentProcessId()
  sha256(accumulator)
