## Read-only Kubernetes adapter for Elephant Ass Wiper.
##
## M0 uses a bounded ``kubectl`` subprocess adapter. This is a deliberate
## bootstrap decision, not a permanent architectural dependency.
##
## Guarantees:
##  * subprocesses are launched from an argument vector, never through a
##    shell, so externally supplied values can never be interpolated into a
##    command line (ENG-13);
##  * every subprocess has a deadline, a bounded output capture and child
##    cleanup. The kubectl request timeout alone does not bound the lifetime
##    of the child process (ENG-09);
##  * the adapter never performs a mutating request and never reads Secrets.

import std/[strutils, json]

import ./process_runner
import ../domain/observation

type
  CollectOutcome* = enum
    ## The outcome of a single resource collection.
    ##
    ## ``coAbsent`` is the first member on purpose: a zero-initialised
    ## outcome must never be a successful observation.
    coAbsent
      ## The resource is authoritatively absent.
    coObserved
      ## The resource collection succeeded.
    coForbidden
      ## The API server denied access. Evidence is unavailable.
    coUnavailable
      ## Transport failure. Evidence is unavailable.
    coInvalidJson
      ## The response was not valid JSON. Adapter/protocol failure.
    coUnsupported
      ## The API is not available in this cluster. Compatibility limitation.
    coDeadlineExceeded
      ## The deadline was exceeded. The observation is incomplete.
    coOutputLimitExceeded
      ## The subprocess produced more output than the configured bound.
      ## This is distinct from an ordinary command failure (PROC-09).
    coLaunchFailed
      ## The subprocess could not be started at all.
    coFailed
      ## The subprocess failed for another reason.

  CommandResult* = object
    ## The result of running one bounded subprocess.
    outcome*: CollectOutcome
    stdout*: string
    stderr*: string
    exitCode*: int

  KubectlConfig* = object
    ## Configuration of the bounded kubectl adapter.
    binary*: string
    contextName*: string
    namespace*: string
      ## The explicit namespace scope. Empty means the context namespace.
    allNamespaces*: bool
      ## True when the collection spans every namespace.
    timeoutMs*: int
    maxOutputBytes*: int
    requestTimeoutSeconds*: int

  KubernetesAdapter* = ref object
    ## A read-only Kubernetes adapter.
    config*: KubectlConfig

const
  DefaultTimeoutMs* = 20000
  DefaultMaxOutputBytes* = 8 * 1024 * 1024
  DefaultRequestTimeoutSeconds* = 15

proc newKubernetesAdapter*(config: KubectlConfig): KubernetesAdapter =
  ## Creates an adapter. The binary is resolved without a shell.
  result = KubernetesAdapter(config: config)
  if result.config.binary.len == 0:
    result.config.binary = "kubectl"
  if result.config.timeoutMs <= 0:
    result.config.timeoutMs = DefaultTimeoutMs
  if result.config.maxOutputBytes <= 0:
    result.config.maxOutputBytes = DefaultMaxOutputBytes
  if result.config.requestTimeoutSeconds <= 0:
    result.config.requestTimeoutSeconds = DefaultRequestTimeoutSeconds

proc classifyStderr*(stderrText: string, exitCode: int): CollectOutcome =
  ## Classifies a failed kubectl invocation.
  let lowered = stderrText.toLowerAscii
  if exitCode == 124:
    return coDeadlineExceeded
  if "forbidden" in lowered or "cannot list" in lowered or
     "is not allowed" in lowered:
    return coForbidden
  if "the server doesn't have a resource type" in lowered or
     "no matches for kind" in lowered or "not found the server" in lowered:
    return coUnsupported
  if "unable to connect to the server" in lowered or
     "connection refused" in lowered or
     "context deadline exceeded" in lowered or
     "i/o timeout" in lowered or "no such host" in lowered:
    return coUnavailable
  if "context was canceled" in lowered or "timed out" in lowered:
    return coDeadlineExceeded
  coFailed

proc outcomeOf*(outcome: ProcessOutcome): CollectOutcome =
  ## Maps a bounded subprocess outcome onto a collection outcome.
  case outcome
  of poCompleted: coObserved
  of poDeadlineExceeded: coDeadlineExceeded
  of poOutputLimitExceeded: coOutputLimitExceeded
  of poLaunchFailed: coLaunchFailed
  of poSignalled: coFailed

proc runBounded*(adapter: KubernetesAdapter,
                 args: seq[string]): CommandResult =
  ## Runs kubectl with an argument vector and a hard deadline.
  ##
  ## The bounded POSIX process runner enforces the deadline with a monotonic
  ## clock, bounds the collected output and reaps every owned child. A
  ## descendant that holds the output pipe open cannot block EAW
  ## indefinitely (F06, F17).
  let execution = runBoundedProcess(adapter.config.binary, args,
    adapter.config.timeoutMs, adapter.config.maxOutputBytes)
  var cmdResult: CommandResult
  cmdResult.outcome = outcomeOf(execution.outcome)
  cmdResult.stdout = execution.stdout
  cmdResult.stderr = execution.stderr
  cmdResult.exitCode = execution.exitCode
  if execution.outcome == poOutputLimitExceeded:
    cmdResult.stderr = "kubectl output exceeded the configured bound of " &
      $adapter.config.maxOutputBytes & " bytes"
  elif execution.outcome == poDeadlineExceeded:
    cmdResult.stderr = "kubectl exceeded the " &
      $adapter.config.timeoutMs & "ms deadline"
  elif execution.outcome == poLaunchFailed:
    cmdResult.stderr = "kubectl could not be started"
  elif execution.exitCode != 0:
    cmdResult.outcome = classifyStderr(execution.stdout & execution.stderr,
      execution.exitCode)
  cmdResult

proc evidenceState*(adapter: KubernetesAdapter, outcome: CollectOutcome): EvidenceState =
  ## Maps a collection outcome onto the typed evidence authority.
  ##
  ## Only a successful collection is observed evidence. Every other outcome
  ## keeps its own authority, so an unavailable collection never becomes an
  ## empty collection (F02).
  case outcome
  of coObserved: esObserved
  of coAbsent: esMissing
  of coUnsupported: esUnsupported
  of coForbidden, coUnavailable, coLaunchFailed: esUnavailable
  of coInvalidJson: esInvalid
  of coDeadlineExceeded: esUnavailable
  of coOutputLimitExceeded: esInvalid
  of coFailed: esUnavailable

proc outcomeDetail*(adapter: KubernetesAdapter, outcome: CollectOutcome,
                    label: string): string =
  ## A short, sanitized explanation of a non-observed collection outcome.
  case outcome
  of coObserved: ""
  of coAbsent: "the " & label & " collection is empty"
  of coForbidden: "access to the " & label & " collection was forbidden"
  of coUnsupported: "the " & label & " API is not available"
  of coUnavailable: "the " & label & " collection could not be completed"
  of coInvalidJson: "the " & label & " collection returned a malformed response"
  of coDeadlineExceeded: "the " & label & " collection exceeded the deadline"
  of coOutputLimitExceeded: "the " & label & " collection exceeded the output bound"
  of coLaunchFailed: "the " & label & " collection could not be started"
  of coFailed: "the " & label & " collection failed"

proc baseArgs*(adapter: KubernetesAdapter): seq[string] =
  ## Builds the common argument prefix.
  ##
  ## The request timeout bounds the API server request. It does not bound the
  ## lifetime of the child process, which is bounded separately by the
  ## adapter deadline.
  result = @[]
  result.add("--request-timeout=" & $adapter.config.requestTimeoutSeconds & "s")
  if adapter.config.contextName.len > 0:
    result.add("--context")
    result.add(adapter.config.contextName)

proc getJson*(adapter: KubernetesAdapter,
              args: seq[string]): CommandResult =
  ## Runs a read-only ``kubectl get -o json`` invocation.
  var full = adapter.baseArgs()
  full.add("get")
  for arg in args:
    full.add(arg)
  full.add("-o")
  full.add("json")
  adapter.runBounded(full)

proc parseJson*(commandResult: CommandResult): (bool, JsonNode) =
  ## Parses the JSON payload of a command result.
  if commandResult.outcome != coObserved:
    return (false, newJObject())
  try:
    (true, parseJson(commandResult.stdout))
  except JsonParsingError:
    (false, newJObject())

proc scopeArgs*(adapter: KubernetesAdapter): seq[string] =
  ## Builds the namespace scope arguments of a kubectl invocation.
  ##
  ## ``-A`` spans every namespace, an explicit namespace restricts the scope
  ## and the default resolves to the selected context namespace. The scope is
  ## applied identically to every collection, so the supporting evidence
  ## always matches the cluster scope (F03, C07, C08).
  result = @[]
  if adapter.config.allNamespaces:
    result.add("--all-namespaces")
  elif adapter.config.namespace.len > 0:
    result.add("--namespace")
    result.add(adapter.config.namespace)

proc listClusters*(adapter: KubernetesAdapter): (CollectOutcome, seq[JsonNode]) =
  ## Collects the CNPG Cluster resources visible to the adapter.
  var args = @["clusters.postgresql.cnpg.io"]
  for arg in adapter.scopeArgs():
    args.add(arg)
  let cmd = adapter.getJson(args)
  if cmd.outcome != coObserved:
    return (cmd.outcome, @[])
  let (ok, node) = parseJson(cmd)
  if not ok:
    return (coInvalidJson, @[])
  var items: seq[JsonNode] = @[]
  if node.kind != JObject or not node.hasKey("items"):
    return (coInvalidJson, @[])
  for item in node["items"].items:
    items.add(item)
  (coObserved, items)

proc listNamespaced*(adapter: KubernetesAdapter,
                     resource: string): (CollectOutcome, seq[JsonNode]) =
  ## Collects a namespaced resource collection.
  ##
  ## The scope is identical to the cluster collection scope (F03, C07).
  var args = @[resource]
  for arg in adapter.scopeArgs():
    args.add(arg)
  let cmd = adapter.getJson(args)
  if cmd.outcome != coObserved:
    return (cmd.outcome, @[])
  let (ok, node) = parseJson(cmd)
  if not ok:
    return (coInvalidJson, @[])
  var items: seq[JsonNode] = @[]
  if node.kind != JObject or not node.hasKey("items"):
    return (coInvalidJson, @[])
  for item in node["items"].items:
    items.add(item)
  (coObserved, items)
