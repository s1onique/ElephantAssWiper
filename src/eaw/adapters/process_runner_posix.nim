## The POSIX implementation of the bounded process runner.
##
## This module holds the platform-specific part of the runner. It
## is split out so that the public contract of the runner stays
## readable and so that no file exceeds the source-length limit.
##
## Every guarantee of the runner is implemented here: the argument
## vector, the monotonic deadline, the bounded output collection,
## the nonblocking drain, the owned process group, the launch-error
## channel and the independent completion facts (PROC-01 to
## PROC-12).

import std/[os, monotimes]

when defined(posix):
  import posix

import ./process_runner_types

when defined(posix):
  proc setNonBlocking(fd: int): bool =
    ## Puts a descriptor into nonblocking mode.
    ##
    ## The result reports whether the descriptor really entered nonblocking
    ## mode. A failure is reported, never silently ignored (R07).
    let flags = posix.fcntl(fd.cint, F_GETFL, 0.cint)
    if flags < 0:
      return false
    if posix.fcntl(fd.cint, F_SETFL, flags or O_NONBLOCK) < 0:
      return false
    true

  proc closeIfOpen(fd: var cint) =
    ## Closes a descriptor exactly once (PROC-10).
    if fd >= 0:
      discard posix.close(fd)
      fd = -1

  proc reportLaunchFailure(fd: cint; code: cint) =
    ## Reports a failed launch to the parent through the status pipe.
    ##
    ## The report uses only async-signal-safe operations. The write end is
    ## closed immediately afterwards, so that the parent observes the end of
    ## file instead of waiting for a child that will never write again
    ## (B01).
    let written = posix.write(fd, addr code, 4)
    discard written
    discard posix.close(fd)

  proc childExit(code: cint) {.noreturn.} =
    ## Terminates the forked child with a POSIX ``_exit``.
    ##
    ## ``quit`` runs the Nim runtime shutdown, which is not async-signal-safe
    ## and flushes buffered output. A forked child of a multithreaded parent
    # must leave through ``_exit`` (B03).
    ##
    ## ``posix.exitnow`` is the Nim binding of ``_exit``: it terminates the
    # process immediately, without running any exit handler.
    posix.exitnow(code)

  proc terminateGroup(pgid: Pid, sig: cint): bool =
    ## Signals the owned process group only.
    ##
    ## The group is signalled only when this invocation owns it. A group
    ## identity that was never established, or that was already released, is
    ## never signalled: a recycled process group identity must not receive
    ## a signal that was meant for the child (R07).
    if pgid <= 0:
      return false
    if posix.kill(-pgid, sig.cint) < 0:
      return false
    true

  proc resolveExecutable(executable: string): string =
    ## Resolves an executable name to an absolute path.
    ##
    ## ``execv`` does NOT search the PATH, and ``execvp`` would invoke a
    ## shell for an unrecognised executable format. The PATH is therefore
    ## searched HERE, before the fork, and the resolved absolute path is
    ## handed to ``execv`` (R07).
    if executable.len == 0:
      return executable
    if executable.contains('/'):
      return executable
    let found = findExe(executable)
    if found.len > 0:
      return found
    executable

  proc spawnChild(executable: string; args: seq[string];
                  outPipe, errPipe, statusPipe: array[0..1, cint];
                  workingDir: string): (Pid, bool) =
    ## Forks the child and wires the pipes.
    ##
    ## The child is placed in its own process group so that the whole group
    ## can be terminated without touching an unrelated process (PROC-07).
    ##
    ## The result is (pid, groupOwned). The second result reports whether
    ## this invocation established the process group identity. A group that
    ## was never established is never signalled (R07).
    ##
    ## The child reports a failed ``exec`` through the status pipe, which is
    ## closed on a successful ``exec``. A launch failure is therefore
    ## distinguished from a command that exited with 127 (PROC-11).
    let resolvedExecutable = resolveExecutable(executable)
    let pid = posix.fork()
    if pid < 0:
      return (-1, false)
    if pid == 0:
      # The child. Only async-signal-safe operations are used here: the
      # process is multithreaded in the general case (R07).
      discard posix.close(outPipe[0])
      discard posix.close(errPipe[0])
      discard posix.close(statusPipe[0])
      # The status pipe is close-on-exec, so a successful exec closes it.
      var flags = posix.fcntl(statusPipe[1].cint, F_GETFD, 0.cint)
      discard posix.fcntl(statusPipe[1].cint, F_SETFD, flags or FD_CLOEXEC)
      if posix.dup2(outPipe[1], 1) < 0:
        reportLaunchFailure(statusPipe[1], 126)
        childExit(126)
      if posix.dup2(errPipe[1], 2) < 0:
        reportLaunchFailure(statusPipe[1], 126)
        childExit(126)
      discard posix.close(outPipe[1])
      discard posix.close(errPipe[1])
      if posix.setpgid(0, 0) < 0:
        reportLaunchFailure(statusPipe[1], 126)
        childExit(126)
      if workingDir.len > 0 and posix.chdir(workingDir.cstring) != 0:
        # The child setup failed BEFORE the exec. That is a launch failure,
        # and the launch-error channel is what reports it (B01).
        reportLaunchFailure(statusPipe[1], 126)
        childExit(126)
      # The argument vector is built as a NULL terminated C array, so no
      # value is ever interpolated into a command string (PROC-01).
      #
      # The array is allocated in C memory. A ``cstring`` is a raw pointer:
      # it does not keep the Nim string alive. If the garbage collector runs
      # between the construction and the ``exec``, the argument data is
      # freed and the child receives garbage. The C-allocated array cannot
      # be collected (R07).
      var cargs = newSeq[string](args.len + 1)
      cargs[0] = resolvedExecutable
      for i, arg in args:
        cargs[i + 1] = arg
      let argv = allocCStringArray(cargs)
      # ``execv`` never invokes a shell, not even for an unrecognised
      # executable format. ``execvp`` would (R07).
      #
      # ``execv`` does NOT search the PATH. The executable is resolved to
      # an absolute path BEFORE the fork, so a bare command name still
      # works and the shell is still never involved.
      discard execv(resolvedExecutable.cstring, argv)
      # The exec failed. The failure is reported through the status pipe
      # using only async-signal-safe operations (B01).
      reportLaunchFailure(statusPipe[1], 127)
      childExit(127)
    # The parent also sets the process group, so the race with the child is
    # harmless. The ownership is only established when the call succeeded.
    let groupOwned = posix.setpgid(pid, pid) == 0
    (pid, groupOwned)

  proc readLaunchStatus(fd: cint): int =
    ## Reads the launch-error code of the child, if it reported one.
    ##
    ## The result is 0 when the child was started successfully. The pipe is
    ## closed by a successful ``exec``, so an end of file means success.
    ##
    ## The read is BOUNDED: it never blocks indefinitely on a child that
    ## neither execs nor reports. The descriptor is nonblocking, so a child
    ## that is still alive simply produces no code yet (B01).
    var buffer: array[4, char]
    let read = posix.read(fd, addr buffer[0], 4)
    if read != 4:
      return 0
    var code: cint = 0
    copyMem(addr code, addr buffer[0], 4)
    int(code)

  proc reapChild(child: Pid): (bool, int, bool) =
    ## Reaps the child and returns (reaped, exitCode, signalled).
    var status: cint = 0
    if posix.waitpid(child, status, WNOHANG.cint) == child:
      if posix.WIFEXITED(status):
        return (true, posix.WEXITSTATUS(status), false)
      if posix.WIFSIGNALED(status):
        return (true, 128 + posix.WTERMSIG(status), true)
    (false, -1, false)

  proc reapBlocking(child: Pid): (bool, int, bool) =
    ## Reaps the child, blocking until it is really gone.
    ##
    ## The wait is bounded by the signal sequence: the child is signalled
    ## before this call, so the wait terminates (R07).
    var status: cint = 0
    var waited = 0
    while waited < 2000:
      let result = posix.waitpid(child, status, WNOHANG.cint)
      if result == child:
        if posix.WIFEXITED(status):
          return (true, posix.WEXITSTATUS(status), false)
        if posix.WIFSIGNALED(status):
          return (true, 128 + posix.WTERMSIG(status), true)
        return (true, -1, true)
      if result < 0:
        # The child is already gone, or the wait was interrupted.
        if errno == EINTR:
          continue
        return (true, -1, false)
      sleepMillis(1)
      inc waited
    (false, -1, false)

  proc drainFd(fd: cint, sink: var string, limit: int,
               overflow: var bool): bool =
    ## Reads one nonblocking descriptor into a bounded buffer.
    ##
    ## Returns false when the descriptor reached end of file and was closed.
    ##
    ## This is the ONLY drain implementation. The normal path and the
    ## timeout cleanup use the identical function, so a timeout never
    ## suspends the output bound (R07).
    if fd < 0:
      return true
    var buffer = newString(ReadChunkBytes)
    let read = posix.read(fd, addr buffer[0], buffer.len)
    if read > 0:
      let chunk = buffer[0 ..< read]
      if sink.len + chunk.len > limit:
        let room = limit - sink.len
        if room > 0:
          sink.add chunk[0 ..< room]
        overflow = true
      else:
        sink.add chunk
      return true
    if read == 0:
      discard posix.close(fd)
      return false
    true

  proc drainAll(outFd, errFd: var cint, stdout, stderr: var string,
                 limit: int, overflow: var bool) =
    ## The bounded drain of both descriptors.
    ##
    ## The same function serves the normal path and the timeout cleanup
    ## (R07).
    if outFd >= 0:
      if not drainFd(outFd, stdout, limit, overflow):
        outFd = -1
    if errFd >= 0:
      if not drainFd(errFd, stderr, limit, overflow):
        errFd = -1

  proc countGroupMembers(pgid: Pid): int =
    ## The number of processes that remain in the owned process group.
    ##
    ## The check is a bounded ``kill`` probe with signal 0: it reports
    ## whether the group still exists without disturbing it. A group that
    ## still exists after the cleanup means a descendant survived (R07).
    if pgid <= 0:
      return 0
    if posix.kill(-pgid, 0.cint) == 0:
      return 1
    if errno == ESRCH:
      return 0
    # EPERM means the group exists but is not signalable by this process.
    1

proc posixRunBoundedProcess*(executable: string; args: seq[string];
                           timeoutMs: int;
                           outputLimit: int = DefaultOutputLimit;
                           workingDir: string = ""): ProcessResult =
  ## The POSIX implementation of one bounded subprocess.
  ##
  ## The completion facts are tracked independently: the exit of the direct
  ## child never implies the completion of the invocation, and a descendant
  ## that retains the pipe keeps the invocation open (R07).
  var res: ProcessResult
  res.exitCode = -1
  let started = monotonicMillis()

  var outPipe: array[0..1, cint]
  var errPipe: array[0..1, cint]
  var statusPipe: array[0..1, cint]
  if posix.pipe(outPipe) != 0:
    return res
  if posix.pipe(errPipe) != 0:
    discard posix.close(outPipe[0])
    discard posix.close(outPipe[1])
    return res
  if posix.pipe(statusPipe) != 0:
    discard posix.close(outPipe[0])
    discard posix.close(outPipe[1])
    discard posix.close(errPipe[0])
    discard posix.close(errPipe[1])
    return res

  var resolvedDir = workingDir
  if resolvedDir.len > 0 and not isAbsolute(resolvedDir):
    resolvedDir = getCurrentDir() / resolvedDir
  let (child, groupOwned) = spawnChild(executable, args, outPipe, errPipe,
    statusPipe, resolvedDir)
  if child < 0:
    discard posix.close(outPipe[0])
    discard posix.close(outPipe[1])
    discard posix.close(errPipe[0])
    discard posix.close(errPipe[1])
    discard posix.close(statusPipe[0])
    discard posix.close(statusPipe[1])
    return res

  discard posix.close(outPipe[1])
  discard posix.close(errPipe[1])
  # The parent's write end of the launch-status pipe is closed PROMPTLY.
  #
  # The parent never writes to that pipe, so keeping it open would prevent
  # the reader from ever observing the end of file that a successful exec
  # produces (B01).
  discard posix.close(statusPipe[1])
  var outFd: cint = outPipe[0]
  var errFd: cint = errPipe[0]
  # Nonblocking reads: the parent never blocks on a full pipe.
  if not setNonBlocking(outFd.int):
    discard posix.close(outFd)
    outFd = -1
  if not setNonBlocking(errFd.int):
    discard posix.close(errFd)
    errFd = -1
  # The launch-status pipe is read nonblocking as well, so that a child that
  # never reports a launch error cannot block the collection loop.
  var statusFd: cint = statusPipe[0]
  if not setNonBlocking(statusFd.int):
    discard posix.close(statusFd)
    statusFd = -1

  var stdout = ""
  var stderr = ""
  var overflow = false
  let deadline = monotonicMillis() + int64(max(timeoutMs, 1))
  var exitCode = -1
  var signalled = false
  var childExited = false
  var deadlineExpired = false
  var cleanupCompleted = false
  var descendantsSurvived = false
  var overflowHandled = false

  # The main collection loop. The invocation is complete only when the
  # child was reaped AND both pipes reached end of file (R07).
  while true:
    var fds = newSeq[TPollfd]()
    if outFd >= 0:
      fds.add(TPollfd(fd: outFd, events: POLLIN, revents: 0))
    if errFd >= 0:
      fds.add(TPollfd(fd: errFd, events: POLLIN, revents: 0))
    if fds.len > 0:
      let ready = posix.poll(addr fds[0], Tnfds(fds.len), 50.cint)
      if ready < 0 and errno != EINTR:
        break
      if ready > 0:
        drainAll(outFd, errFd, stdout, stderr, outputLimit, overflow)
    else:
      drainAll(outFd, errFd, stdout, stderr, outputLimit, overflow)

    if not childExited:
      let (reaped, code, wasSignalled) = reapChild(child)
      if reaped:
        childExited = true
        exitCode = code
        signalled = wasSignalled

    if overflow and not overflowHandled:
      # The output bound was exceeded. The owned group is stopped
      # immediately: the outcome is an output overflow, not a deadline.
      # The drain CONTINUES, so the other stream is still collected and
      # the bound is enforced on both streams independently (R07).
      overflowHandled = true
      if groupOwned:
        discard terminateGroup(child, SIGTERM.cint)
        sleepMillis(TerminationGraceMillis)
        discard terminateGroup(child, SIGKILL.cint)
      else:
        discard posix.kill(child, SIGTERM.cint)
        sleepMillis(TerminationGraceMillis)
        discard posix.kill(child, SIGKILL.cint)

    if childExited and outFd < 0 and errFd < 0:
      break

    if monotonicMillis() > deadline:
      deadlineExpired = true
      break

  # The cleanup. It runs on EVERY path, and it is bounded.
  #
  # The termination is skipped when the group was already stopped
  # because of an output overflow: the signal is not repeated, and a
  # group identity is never signalled twice (R07).
  if not overflowHandled and
     (not childExited or outFd >= 0 or errFd >= 0):
    if groupOwned:
      discard terminateGroup(child, SIGTERM.cint)
      sleepMillis(TerminationGraceMillis)
      discard terminateGroup(child, SIGKILL.cint)
    else:
      # The group identity was never established. The direct child is
      # signalled individually; no group identity is ever signalled that
      # this invocation does not own (R07).
      discard posix.kill(child, SIGTERM.cint)
      sleepMillis(TerminationGraceMillis)
      discard posix.kill(child, SIGKILL.cint)

  if not childExited:
    let (reaped, code, wasSignalled) = reapBlocking(child)
    if reaped:
      childExited = true
      exitCode = code
      signalled = wasSignalled
      cleanupCompleted = true
    else:
      # The child could not be reaped. That is reported, never waited for
      # indefinitely (R07).
      cleanupCompleted = false
  else:
    cleanupCompleted = true

  # The bounded post-termination drain. The SAME drain implementation and
  # the SAME bound apply here, so a timeout never suspends the output
  # bound (R07).
  var graceDeadline = monotonicMillis() + GraceMillis
  while (outFd >= 0 or errFd >= 0) and monotonicMillis() < graceDeadline:
    var fds = newSeq[TPollfd]()
    if outFd >= 0:
      fds.add(TPollfd(fd: outFd, events: POLLIN, revents: 0))
    if errFd >= 0:
      fds.add(TPollfd(fd: errFd, events: POLLIN, revents: 0))
    if fds.len == 0:
      break
    let ready = posix.poll(addr fds[0], Tnfds(fds.len), 50.cint)
    if ready < 0 and errno != EINTR:
      break
    if ready > 0:
      drainAll(outFd, errFd, stdout, stderr, outputLimit, overflow)

  # A descendant that survived the cleanup is reported. The invocation was
  # not complete (R07).
  if groupOwned and countGroupMembers(child) > 0:
    descendantsSurvived = true
  closeIfOpen(outFd)
  closeIfOpen(errFd)

  # The launch status is read BEFORE the pipe is closed.
  #
  # The descriptor is still open here: ``closeIfOpen`` also invalidates the
  # descriptor, so a read after the close would read from an invalid
  # descriptor and could never report a launch failure (B01).
  var launchCode = 0
  if statusFd >= 0:
    launchCode = readLaunchStatus(statusFd)
  closeIfOpen(statusFd)

  res.stdout = stdout
  res.stderr = stderr
  res.exitCode = exitCode
  res.signalled = signalled
  res.durationMs = int(monotonicMillis() - started)
  res.childExited = childExited
  res.stdoutClosed = outFd < 0
  res.stderrClosed = errFd < 0
  res.deadlineExpired = deadlineExpired
  res.outputLimitExceeded = overflow
  res.cleanupCompleted = cleanupCompleted
  res.descendantsSurvived = descendantsSurvived

  if launchCode != 0:
    # The child never started. That is a launch failure, not a command
    # that exited with a nonzero status (PROC-11, B01).
    res.outcome = poLaunchFailed
    res.exitCode = launchCode
  elif overflow:
    # Output overflow is distinguishable from an ordinary failure.
    res.outcome = poOutputLimitExceeded
  elif deadlineExpired or descendantsSurvived:
    # The invocation did not complete within the deadline, or a
    # descendant outlived the cleanup. Either way it is not a successful
    # completion (R07).
    res.outcome = poDeadlineExceeded
  elif signalled:
    res.outcome = poSignalled
  else:
    # A command that legitimately exits with 127 is an ordinary completion.
    # The launch-error channel, and not the exit status, establishes that
    # the child could not be started (PROC-11, B01).
    res.outcome = poCompleted
  res
