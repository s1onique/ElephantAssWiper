## Bounded POSIX process runner for Elephant Ass Wiper.
##
## This module replaces the previous thread-based implementation. The
## previous implementation joined a reader thread without a deadline, closed
## a stream owned by the process API from another thread, and measured its
## deadline with wall-clock time. None of those guarantees was actually
## provided (F06, F17).
##
## The runner uses:
##  * an argument vector, never a command string (PROC-01);
##  * a monotonic deadline (PROC-02);
##  * bounded stdout and stderr collection (PROC-03);
##  * nonblocking pipe reads driven by ``poll`` (PROC-04);
##  * an output drain that continues after the parent exits (PROC-05);
##  * an owned process group, so that a descendant holding the pipe open
##    cannot block EAW indefinitely (PROC-06, PROC-07);
##  * explicit reaping of every owned child (PROC-08);
##  * a distinct outcome for output overflow (PROC-09);
##  * explicit descriptor cleanup on every path (PROC-10).

import std/[os, monotimes]

when defined(posix):
  import posix

type
  ProcessOutcome* = enum
    ## The outcome of one bounded subprocess execution.
    ##
    ## ``poLaunchFailed`` is the first member on purpose: a zero-initialised
    ## result must never be reported as a successful execution.
    poLaunchFailed
      ## The executable could not be started.
    poCompleted
      ## The child ran to completion and its exit code was captured.
    poDeadlineExceeded
      ## The child outlived the deadline and was terminated.
    poOutputLimitExceeded
      ## The child produced more output than the configured bound (PROC-09).
    poSignalled
      ## The child was terminated by a signal.

  ProcessResult* = object
    ## The result of one bounded subprocess execution.
    outcome*: ProcessOutcome
    stdout*: string
    stderr*: string
    exitCode*: int
    signalled*: bool
    durationMs*: int

const
  DefaultOutputLimit* = 1024 * 1024
    ## The default bound of the collected output, per stream.

proc monotonicMillis(): int64 =
  ## A monotonic clock reading in milliseconds.
  ##
  ## The wall clock may jump backwards, so it can never bound a deadline
  ## (PROC-02). The monotonic clock is unaffected by clock adjustments.
  getMonoTime().ticks.int64 div 1_000_000

when defined(posix):
  proc setNonBlocking(fd: int) =
    ## Puts a descriptor into nonblocking mode.
    ##
    ## Nonblocking reads guarantee that the parent never blocks on a full
    ## pipe, which is what makes the output drain deadline enforceable
    ## (PROC-04).
    let flags = posix.fcntl(fd.cint, F_GETFL, 0.cint)
    if flags < 0:
      return
    discard posix.fcntl(fd.cint, F_SETFL, flags or O_NONBLOCK)

  proc closeIfOpen(fd: var cint) =
    ## Closes a descriptor exactly once (PROC-10).
    if fd >= 0:
      discard posix.close(fd)
      fd = -1

  proc terminateGroup(pgid: Pid, sig: cint) =
    ## Signals the owned process group only.
    ##
    ## Only the process group created by this invocation is signalled, so no
    ## unrelated process is ever terminated (PROC-07, PROC-11).
    if pgid > 0:
      discard posix.kill(-pgid, sig.cint)

  proc drainFd(fd: cint, sink: var string, limit: int, overflow: var bool): bool =
    ## Reads one nonblocking descriptor into a bounded buffer.
    ##
    ## Returns false when the descriptor reached end of file and was closed.
    if fd < 0:
      return true
    var buffer = newString(65536)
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

  proc spawnChild(executable: string; args: seq[string];
                  outPipe, errPipe: array[0..1, cint];
                  workingDir: string): Pid =
    ## Forks the child and wires the pipes.
    ##
    ## The child is placed in its own process group so that the whole group
    ## can be terminated without touching an unrelated process (PROC-07).
    let pid = posix.fork()
    if pid < 0:
      return -1
    if pid == 0:
      discard posix.close(outPipe[0])
      discard posix.close(errPipe[0])
      discard posix.dup2(outPipe[1], 1)
      discard posix.dup2(errPipe[1], 2)
      discard posix.close(outPipe[1])
      discard posix.close(errPipe[1])
      discard posix.setpgid(0, 0)
      if workingDir.len > 0:
        discard posix.chdir(workingDir.cstring)
      # The argument vector is built as a NULL terminated C array, so no
      # value is ever interpolated into a command string (PROC-01).
      var cargs = newSeq[string](args.len + 1)
      cargs[0] = executable
      for i, arg in args:
        cargs[i + 1] = arg
      var argv = newSeq[cstring](cargs.len + 1)
      for i, arg in cargs:
        argv[i] = arg.cstring
      argv[cargs.len] = nil
      discard execvp(executable.cstring, cast[cstringArray](addr argv[0]))
      # execvpe only returns on failure.
      quit(127)
    # The parent also sets the process group, so the race with the child is
    # harmless.
    discard posix.setpgid(pid, pid)
    pid

  proc reapChild(child: Pid): (bool, int, bool) =
    ## Reaps the child and returns (reaped, exitCode, signalled).
    var status: cint = 0
    if posix.waitpid(child, status, WNOHANG.cint) == child:
      if posix.WIFEXITED(status):
        return (true, posix.WEXITSTATUS(status), false)
      if posix.WIFSIGNALED(status):
        return (true, 128 + posix.WTERMSIG(status), true)
    (false, -1, false)

  proc runBoundedProcess*(executable: string; args: seq[string];
                          timeoutMs: int;
                          outputLimit: int = DefaultOutputLimit;
                          workingDir: string = ""): ProcessResult =
    ## Runs one bounded subprocess.
    ##
    ## The child is executed from an argument vector. The output is bounded,
    ## the deadline is monotonic and every owned child is reaped.
    var res: ProcessResult
    res.outcome = poLaunchFailed
    res.exitCode = -1
    let started = monotonicMillis()

    var outPipe: array[0..1, cint]
    var errPipe: array[0..1, cint]
    if posix.pipe(outPipe) != 0:
      return res
    if posix.pipe(errPipe) != 0:
      discard posix.close(outPipe[0])
      discard posix.close(outPipe[1])
      return res

    var resolvedDir = workingDir
    if resolvedDir.len > 0 and not isAbsolute(resolvedDir):
      resolvedDir = getCurrentDir() / resolvedDir
    let child = spawnChild(executable, args, outPipe, errPipe, resolvedDir)
    if child < 0:
      discard posix.close(outPipe[0])
      discard posix.close(outPipe[1])
      discard posix.close(errPipe[0])
      discard posix.close(errPipe[1])
      return res

    discard posix.close(outPipe[1])
    discard posix.close(errPipe[1])
    var outFd: cint = outPipe[0]
    var errFd: cint = errPipe[0]
    # Nonblocking reads: the parent never blocks on a full pipe.
    setNonBlocking(outFd)
    setNonBlocking(errFd)

    var stdout = ""
    var stderr = ""
    var overflow = false
    let deadline = monotonicMillis() + int64(max(timeoutMs, 1))
    var finished = false
    var exitCode = -1
    var signalled = false

    while true:
      var fds = newSeq[TPollfd](2)
      fds[0] = TPollfd(fd: outFd, events: POLLIN, revents: 0)
      fds[1] = TPollfd(fd: errFd, events: POLLIN, revents: 0)
      let ready = posix.poll(addr fds[0], Tnfds(fds.len), 50.cint)
      if ready < 0:
        if errno == EINTR:
          continue
        break
      for index in 0 .. 1:
        if fds[index].revents == 0:
          continue
        if index == 0:
          if not drainFd(outFd, stdout, outputLimit, overflow):
            outFd = -1
        else:
          if not drainFd(errFd, stderr, outputLimit, overflow):
            errFd = -1

      if not finished:
        let (reaped, code, wasSignalled) = reapChild(child)
        if reaped:
          finished = true
          exitCode = code
          signalled = wasSignalled

      if overflow:
        # The output bound was exceeded. The child is stopped immediately:
        # the outcome is an output overflow, not a deadline (PROC-09).
        terminateGroup(child, SIGTERM.cint)
        sleep(60)
        terminateGroup(child, SIGKILL.cint)
        var status: cint = 0
        if posix.waitpid(child, status, 0.cint) == child:
          finished = true
        break

      if finished and outFd < 0 and errFd < 0:
        break
      if monotonicMillis() > deadline:
        break

    if not finished:
      # The deadline is enforced against the owned process group, and the
      # output drain continues for a bounded grace period. A descendant that
      # holds the pipe open therefore cannot block EAW (PROC-05, PROC-06).
      terminateGroup(child, SIGTERM.cint)
      sleep(60)
      terminateGroup(child, SIGKILL.cint)
      var status: cint = 0
      if posix.waitpid(child, status, 0.cint) == child:
        finished = true
        if posix.WIFEXITED(status):
          exitCode = posix.WEXITSTATUS(status)
        elif posix.WIFSIGNALED(status):
          signalled = true
          exitCode = 128 + posix.WTERMSIG(status)
      var graceDeadline = monotonicMillis() + 500
      while monotonicMillis() < graceDeadline and (outFd >= 0 or errFd >= 0):
        var fds = newSeq[TPollfd]()
        if outFd >= 0: fds.add TPollfd(fd: outFd, events: POLLIN, revents: 0)
        if errFd >= 0: fds.add TPollfd(fd: errFd, events: POLLIN, revents: 0)
        if fds.len == 0:
          break
        if posix.poll(addr fds[0], Tnfds(fds.len), 50.cint) > 0:
          for entry in fds:
            var buffer = newString(65536)
            let read = posix.read(entry.fd.cint, addr buffer[0], buffer.len)
            if read > 0:
              if entry.fd == outFd:
                stdout.add buffer[0 ..< read]
              else:
                stderr.add buffer[0 ..< read]
            elif read == 0:
              if entry.fd == outFd:
                discard posix.close(outFd)
                outFd = -1
              else:
                discard posix.close(errFd)
                errFd = -1
      res.outcome = poDeadlineExceeded
      res.stdout = stdout
      res.stderr = stderr
      res.exitCode = exitCode
      res.signalled = signalled
      res.durationMs = int(monotonicMillis() - started)
      closeIfOpen(outFd)
      closeIfOpen(errFd)
      return res

    # Every owned child is reaped (PROC-08).
    if not finished:
      var status: cint = 0
      if posix.waitpid(child, status, 0.cint) == child:
        if posix.WIFEXITED(status):
          exitCode = posix.WEXITSTATUS(status)
        elif posix.WIFSIGNALED(status):
          signalled = true
          exitCode = 128 + posix.WTERMSIG(status)
    closeIfOpen(outFd)
    closeIfOpen(errFd)

    res.stdout = stdout
    res.stderr = stderr
    res.exitCode = exitCode
    res.signalled = signalled
    res.durationMs = int(monotonicMillis() - started)
    if overflow:
      # Output overflow is distinguishable from an ordinary failure (PROC-09).
      res.outcome = poOutputLimitExceeded
    elif signalled:
      res.outcome = poSignalled
    elif exitCode == 127 and stdout.len == 0 and stderr.len == 0:
      # The child could not be executed at all. The exit status alone is not
      # a reliable signal, because a real command may also exit with 127.
      res.outcome = poLaunchFailed
    else:
      res.outcome = poCompleted
    res
