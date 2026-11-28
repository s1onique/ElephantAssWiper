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

import std/[os, osproc, strutils, json, streams, times]

type
  CollectOutcome* = enum
    ## The outcome of a single resource collection.
    coObserved
      ## The resource collection succeeded.
    coAbsent
      ## The resource is authoritatively absent.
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
    coFailed
      ## The subprocess failed for another reason.

  CommandResult* = object
    ## The result of running one bounded subprocess.
    outcome*: CollectOutcome
    stdout*: string
    stderr*: string
    exitCode*: int

  DrainState* = ref object
    ## The shared state of the output draining thread.
    ## The stream is held separately from the process so that no reference
    ## cycle is created between the thread state and the process.
    stream*: Stream
    output*: string
    truncated*: bool
    maxBytes*: int

  KubectlConfig* = object
    ## Configuration of the bounded kubectl adapter.
    binary*: string
    contextName*: string
    namespace*: string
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

proc drainOutput(state: DrainState) {.thread, nimcall.} =
  ## Drains the child output into a bounded buffer.
  ##
  ## The thread stops as soon as the child closes its output stream, so the
  ## caller can join it after the child has been reaped.
  var collected = ""
  var truncated = false
  var buffer = newString(65536)
  while true:
    let read = state.stream.readDataStr(buffer, 0 ..< buffer.len)
    if read <= 0:
      break
    let chunk = buffer[0 ..< read]
    if collected.len + chunk.len > state.maxBytes:
      let room = state.maxBytes - collected.len
      if room > 0:
        collected.add chunk[0 ..< room]
      truncated = true
      break
    collected.add chunk
  state.output = collected
  state.truncated = truncated

proc runBounded*(adapter: KubernetesAdapter,
                 args: seq[string]): CommandResult =
  ## Runs kubectl with an argument vector and a hard deadline.
  ##
  ## The child is killed if it outlives the deadline, and its output is
  ## truncated once it exceeds the configured bound. The output is drained by
  ## a dedicated thread, so that a chatty child can never block the parent
  ## and the deadline is always honoured.
  var argv = newSeq[string](1 + args.len)
  argv[0] = adapter.config.binary
  for i, arg in args:
    argv[1 + i] = arg

  var process: Process
  try:
    process = startProcess(argv[0], args = argv[1..^1],
                           options = {poUsePath, poStdErrToStdOut})
  except IOError, OSError:
    return CommandResult(outcome: coUnavailable,
                          stderr: "kubectl could not be started")

  let state = DrainState(stream: process.outputStream, output: "",
                         truncated: false,
                         maxBytes: adapter.config.maxOutputBytes)
  var reader: Thread[DrainState]
  createThread(reader, drainOutput, state)

  let deadline = epochTime() + adapter.config.timeoutMs.float / 1000.0
  var timedOut = false
  while process.running:
    if epochTime() > deadline:
      timedOut = true
      break
    sleep(20)

  if timedOut:
    # The request timeout alone does not bound the child lifetime, so the
    # child is terminated and then killed if it refuses to exit.
    if process.running:
      process.terminate()
      sleep(50)
    if process.running:
      process.kill()
    discard process.waitForExit()
    # Closing the stream releases the reader thread even when a grandchild
    # of the child still holds the write end of the pipe open.
    try:
      state.stream.close()
    except IOError, OSError:
      discard
    joinThread(reader)
    var bounded = state.output
    if bounded.len > adapter.config.maxOutputBytes:
      bounded = bounded[0 ..< adapter.config.maxOutputBytes]
    return CommandResult(outcome: coDeadlineExceeded,
                          stdout: bounded,
                          stderr: "kubectl exceeded the " &
                            $adapter.config.timeoutMs & "ms deadline")

  let code = process.waitForExit()
  joinThread(reader)
  let text = state.output
  if state.truncated:
    return CommandResult(outcome: coFailed, stdout: text,
      stderr: "kubectl output exceeded the configured bound of " &
        $adapter.config.maxOutputBytes & " bytes")
  if code == 0:
    return CommandResult(outcome: coObserved, stdout: text, exitCode: code)
  CommandResult(outcome: classifyStderr(text, code), stdout: text, exitCode: code)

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

proc listClusters*(adapter: KubernetesAdapter): (CollectOutcome, seq[JsonNode]) =
  ## Collects the CNPG Cluster resources visible to the adapter.
  var args = @["clusters.postgresql.cnpg.io"]
  if adapter.config.namespace.len > 0:
    args.add("--namespace")
    args.add(adapter.config.namespace)
  else:
    args.add("--all-namespaces")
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
  var args = @[resource]
  if adapter.config.namespace.len > 0:
    args.add("--namespace")
    args.add(adapter.config.namespace)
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
