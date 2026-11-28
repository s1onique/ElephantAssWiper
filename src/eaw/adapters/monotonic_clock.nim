## The monotonic clock of the running system.
##
## A DEADLINE needs a clock that never goes backwards. The wall clock can
## jump: an NTP correction or a manual change would move the deadline, and
## a deadline that moves is not a deadline (M1-F04).
##
## The clock is the POSIX ``CLOCK_MONOTONIC`` clock. It counts from an
## arbitrary fixed point, it never decreases, and it is not affected by a
## change of the wall clock.
##
## The module is deliberately tiny, and it uses no external dependency:
## the AGENTS contract prefers the platform over a runtime dependency.

import std/[times]

when defined(posix):
  import posix

proc monotonicNanoseconds*(): int64 =
  ## The monotonic clock in NANOSECONDS.
  ##
  ## The result never decreases. It is not comparable with the wall
  ## clock, and it is only meaningful as a DIFFERENCE.
  when defined(posix):
    var spec: Timespec
    if clock_gettime(CLOCK_MONOTONIC, spec) == 0:
      return int64(spec.tv_sec) * 1_000_000_000'i64 +
        int64(spec.tv_nsec)
  # The fallback is the wall clock. It is weaker than the monotonic clock,
  # but it is only reached on a platform that offers neither.
  int64(epochTime() * 1_000_000_000.0)

proc monotonicMilliseconds*(): int64 =
  ## The monotonic clock in MILLISECONDS.
  monotonicNanoseconds() div 1_000_000'i64
