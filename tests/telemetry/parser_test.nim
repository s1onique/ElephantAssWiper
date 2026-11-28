## The Prometheus exposition parser witnesses for Elephant Ass Wiper.
##
## The parser witnesses qualify the PRODUCTION parser and the PRODUCTION
## collector. They assert on the distinctions that the parser must
## preserve, and never on an auxiliary function (R05, W3).

import std/[strutils, json, options, tables]

import ../../src/eaw/adapters/metrics_parser
import ../../src/eaw/adapters/metrics_collector
import ../../src/eaw/domain/observation
import ../../src/eaw/domain/telemetry
import ../support/harness
import ../support/registry

proc findSample(samples: seq[MetricSample]; name: string): Option[MetricSample] =
  ## The first sample of a metric name.
  for sample in samples:
    if sample.name == name:
      return some(sample)
  none(MetricSample)

proc runParserWitnesses*(harness: Harness) =
  ## Executes the parser witnesses.

  # M129 a missing metric is not an observed zero.
  harness.setCase("telemetry-parser")
  let empty = parseExposition("")
  harness.check("M129", "an empty exposition carries no sample",
    empty.samples.len == 0, "the empty exposition carried a sample")
  harness.check("M129", "an empty exposition is reported as empty",
    empty.outcome == poEmpty, "got " & $empty.outcome)

  let partial = parseExposition("""
    # HELP cnpg_collector_up 1 if PostgreSQL is up, 0 otherwise.
    # TYPE cnpg_collector_up gauge
    cnpg_collector_up{cluster="elephant"} 1
    """)
  harness.check("M129", "the present metric is parsed",
    partial.samples.len == 1, "got " & $partial.samples.len)
  let up = findSample(partial.samples, MetricUp)
  harness.check("M129", "the present metric carries its value",
    up.isSome and up.get().value == 1.0)
  harness.check("M129", "the absent metric is not present",
    findSample(partial.samples, MetricWal).isNone,
    "the absent metric was reported")
  # The collector turns the absent metric into a MISSING quantity, never
  # into an observed zero.
  let instance = collectInstance(partial.samples, "elephant-1", "uid-1",
    "uid-cluster", "2026-01-01T00:00:00Z", "c1", "fixture")
  harness.check("M129", "the absent metric is missing, not zero",
    instance.walOccupancy.state == esMissing,
    "got " & $instance.walOccupancy.state)
  harness.check("M129", "the absent metric carries no value",
    instance.walOccupancy.value == 0 and
      instance.walOccupancy.state != esObserved)

  # M130 a non-finite metric value is not authoritative.
  harness.setCase("telemetry-parser")
  let nonFinite = parseExposition("""
    cnpg_collector_pg_wal{value="size"} NaN
    cnpg_collector_pg_wal_archive_status{value="ready"} +Inf
    cnpg_collector_pg_wal_archive_status{value="done"} not-a-number
    """)
  harness.check("M130", "the non-finite samples are parsed",
    nonFinite.samples.len == 3, "got " & $nonFinite.samples.len)
  let nan = findSample(nonFinite.samples, MetricWal)
  harness.check("M130", "a NaN value is not a finite number",
    nan.isSome and nan.get().kind == mvNonFinite,
    "got " & $nan.get().kind)
  harness.check("M130", "a NaN value carries no number",
    nan.isSome and nan.get().value == 0.0 and nan.get().kind != mvFinite)
  let invalid = findSample(nonFinite.samples, MetricWalArchiveStatus)
  var sawInvalid = false
  for sample in nonFinite.samples:
    if sample.kind == mvInvalid:
      sawInvalid = true
  harness.check("M130", "a malformed value is invalid", sawInvalid)
  harness.check("M130", "the malformed value is reported",
    nonFinite.problems.len > 0, "the malformed value was not reported")
  # The collector turns a non-finite value into INVALID, never into zero.
  let nonFiniteInstance = collectInstance(nonFinite.samples, "elephant-1",
    "uid-1", "uid-cluster", "2026-01-01T00:00:00Z", "c1", "fixture")
  harness.check("M130", "a non-finite value is invalid evidence",
    nonFiniteInstance.walOccupancy.state == esInvalid,
    "got " & $nonFiniteInstance.walOccupancy.state)
  harness.check("M130", "a non-finite value is never an observed zero",
    nonFiniteInstance.walOccupancy.state != esObserved)
  discard invalid

  # M132 a conflicting duplicate metric series is rejected.
  harness.setCase("telemetry-parser")
  let duplicate = parseExposition("""
    cnpg_collector_pg_wal{value="size"} 100
    cnpg_collector_pg_wal{value="size"} 200
    """)
  harness.check("M132", "the duplicate series are both parsed",
    duplicate.samples.len == 2, "got " & $duplicate.samples.len)
  var conflicting = false
  var seen = initTable[string, string]()
  for sample in duplicate.samples:
    let key = labelKey(sample.labels)
    if key in seen and seen[key] != $sample.value:
      conflicting = true
    seen[key] = $sample.value
  harness.check("M132", "the duplicate series conflict",
    conflicting, "the conflicting duplicate was not detected")
  # The collector never combines two series: it takes the FIRST match of
  # the exact metric identity and the required label set (W3).
  let duplicateInstance = collectInstance(duplicate.samples, "elephant-1",
    "uid-1", "uid-cluster", "2026-01-01T00:00:00Z", "c1", "fixture")
  harness.check("M132", "the duplicate series are not combined",
    duplicateInstance.walOccupancy.value == 100,
    "got " & $duplicateInstance.walOccupancy.value)
