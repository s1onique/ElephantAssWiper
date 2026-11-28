## The Prometheus exposition parser for Elephant Ass Wiper.
##
## Only the exposition format of the VERIFIED exporters is supported. This
## module is not a Prometheus server and it does not implement the whole
## exposition format: it implements exactly the parts that the CloudNativePG
## instance manager emits, and it reports every other construct explicitly.
##
## The parser distinguishes, and never collapses:
##
##  * a metric that reports zero (an OBSERVED zero);
##  * a metric that is absent (MISSING);
##  * a metric whose value is not a number (INVALID);
##  * a metric whose value is not finite (NON-AUTHORITATIVE);
##  * two series that share a metric name and a label set but disagree
##    (CONFLICTING).
##
## The parser is BOUNDED. The number of series, the number of samples and
## the size of the input are all bounded, so a hostile or broken exporter
## cannot exhaust the memory of EAW.

import std/[strutils, tables, algorithm]

type
  MetricValueKind* = enum
    ## The kind of a parsed sample value.
    mvFinite
      ## An ordinary finite number.
    mvNonFinite
      ## A value that is not a number: ``NaN``, ``+Inf`` or ``-Inf``.
      ## Such a value is NOT authoritative numeric evidence.
    mvInvalid
      ## The value could not be interpreted at all.

  MetricSample* = object
    ## One parsed sample.
    name*: string
      ## The metric name, without the label set.
    labels*: Table[string, string]
      ## The label set of the series.
    value*: float64
      ## The numeric value. Meaningful only for a finite value.
    kind*: MetricValueKind
      ## The kind of the parsed value.
    raw*: string
      ## The raw value text, for the non-finite and invalid cases.

  ParseOutcome* = enum
    ## The result of one parse.
    poParsed
      ## The body was parsed.
    poEmpty
      ## The body carried no sample at all.
    poMalformed
      ## The body was not a valid exposition.

  ParseResult* = object
    ## The result of parsing one exposition body.
    outcome*: ParseOutcome
    samples*: seq[MetricSample]
    problems*: seq[string]
      ## The human readable reasons of a partial or failed parse.
    truncated*: bool
      ## The body exceeded the configured bound and was cut short.

const
  MaxSamples* = 20000
    ## The maximum number of samples in one exposition body.
  MaxLineLength* = 8192
    ## The maximum length of one exposition line.
  MaxLabelCount* = 64
    ## The maximum number of labels in one series.

proc parseValue*(text: string): (MetricValueKind, float64, string) =
  ## Parses one sample value.
  ##
  ## The three results are (kind, value, raw). A non-finite value is
  ## reported as such and never as a number: a ``NaN`` sample is
  ## NON-AUTHORITATIVE numeric evidence, not a zero (W3).
  let trimmed = text.strip()
  if trimmed.len == 0:
    return (mvInvalid, 0.0, trimmed)
  let lowered = trimmed.toLowerAscii
  if lowered == "nan" or lowered == "+nan" or lowered == "-nan":
    return (mvNonFinite, 0.0, trimmed)
  if lowered == "inf" or lowered == "+inf" or lowered == "-inf" or
     lowered == "infinity" or lowered == "+infinity" or
     lowered == "-infinity":
    return (mvNonFinite, 0.0, trimmed)
  try:
    let value = parseFloat(trimmed)
    if value != value or value == Inf or value == -Inf:
      # A value that parses but is not finite stays non-authoritative.
      return (mvNonFinite, 0.0, trimmed)
    (mvFinite, value, trimmed)
  except ValueError:
    (mvInvalid, 0.0, trimmed)

proc parseLabels*(text: string; labels: var Table[string, string];
                  problem: var string): bool =
  ## Parses a Prometheus label set.
  ##
  ## The result reports whether the label set was valid. A malformed label
  ## set is never silently accepted: the caller records it as a problem and
  ## the sample is INVALID (W3).
  ##
  ## The supported escapes are the ones the Prometheus text format defines:
  ## a backslash before a backslash, a quote or an ``n``, and a backslash
  ## before any other character, which stands for that character itself.
  if text.len == 0:
    return true
  if text[0] != '{' or text[^1] != '}':
    problem = "the label set is not enclosed in braces"
    return false
  let inner = text[1 .. ^2]
  var index = 0
  var count = 0
  while index < inner.len:
    # The name.
    let nameStart = index
    while index < inner.len and inner[index] != '=':
      inc index
    if index >= inner.len:
      problem = "the label set has a label without a value"
      return false
    let name = inner[nameStart ..< index].strip()
    if name.len == 0:
      problem = "the label set has an empty label name"
      return false
    inc index
    # The value.
    if index >= inner.len or inner[index] != '"':
      problem = "the label '" & name & "' has an unquoted value"
      return false
    inc index
    var value = ""
    var closed = false
    while index < inner.len:
      let ch = inner[index]
      if ch == '\\':
        if index + 1 >= inner.len:
          problem = "the label '" & name & "' ends with a dangling escape"
          return false
        inc index
        let escaped = inner[index]
        case escaped
        of 'n': value.add '\n'
        of '\\': value.add '\\'
        of '"': value.add '"'
        else: value.add escaped
        inc index
        continue
      if ch == '"':
        inc index
        closed = true
        break
      value.add ch
      inc index
    if not closed:
      problem = "the label '" & name & "' has an unterminated value"
      return false
    if name in labels:
      problem = "the label '" & name & "' appears twice"
      return false
    labels[name] = value
    inc count
    if count > MaxLabelCount:
      problem = "the label set carries more than " & $MaxLabelCount & " labels"
      return false
    # The separator. A comma MAY follow the value, and it is consumed
    # together with the whitespace around it.
    while index < inner.len and inner[index] == ' ':
      inc index
    if index < inner.len and inner[index] == ',':
      inc index
      while index < inner.len and inner[index] == ' ':
        inc index
      continue
    if index < inner.len:
      problem = "the label set has an unexpected character"
      return false
  true

proc parseExposition*(body: string): ParseResult =
  ## Parses one Prometheus exposition body.
  ##
  ## The parser accepts the exposition format of the verified exporter:
  ## comment lines, an optional ``# HELP`` and ``# TYPE`` header, a metric
  ## name, an optional label set, a value and an optional timestamp.
  ##
  ## A line that is not a sample is a comment or a header, and it is
  ## skipped. A line that LOOKS like a sample but cannot be parsed is a
  ## problem, and the parse reports it (W3).
  var result: ParseResult
  for rawLine in body.splitLines():
    if result.samples.len >= MaxSamples:
      result.truncated = true
      result.problems.add "the exposition carries more than " &
        $MaxSamples & " samples and was cut short"
      break
    if rawLine.len > MaxLineLength:
      result.truncated = true
      result.problems.add "the exposition carries a line longer than " &
        $MaxLineLength & " bytes and was cut short"
      continue
    let line = rawLine.strip()
    if line.len == 0:
      continue
    if line.startsWith("#"):
      continue
    # The name, and then either a label set or the value.
    var name = ""
    var index = 0
    while index < line.len and line[index] notin {' ', '\t', '{'}:
      inc index
    name = line[0 ..< index]
    if name.len == 0:
      result.problems.add "an exposition line does not start with a metric name"
      continue
    var labels: Table[string, string] = initTable[string, string]()
    if index < line.len and line[index] == '{':
      let braceStart = index
      # The label set ends at the closing brace. A quoted value may carry a
      # brace, so the scan tracks the quotes.
      var inQuotes = false
      var escaped = false
      var braceEnd = -1
      while index < line.len:
        let ch = line[index]
        if escaped:
          escaped = false
          inc index
          continue
        if ch == '\\' and inQuotes:
          escaped = true
          inc index
          continue
        if ch == '"':
          inQuotes = not inQuotes
          inc index
          continue
        if ch == '}' and not inQuotes:
          braceEnd = index
          break
        inc index
      if braceEnd < 0:
        result.problems.add "the label set of '" & name & "' is not terminated"
        continue
      let labelText = line[braceStart .. braceEnd]
      var problem = ""
      if not parseLabels(labelText, labels, problem):
        result.problems.add "the label set of '" & name & "' is malformed: " &
          problem
        continue
      index = braceEnd + 1
    # The value, and then the optional timestamp.
    let remainder = line[index .. ^1].strip()
    if remainder.len == 0:
      result.problems.add "the sample '" & name & "' carries no value"
      continue
    var parts = remainder.splitWhitespace()
    if parts.len == 0:
      result.problems.add "the sample '" & name & "' carries no value"
      continue
    let (kind, value, rawValue) = parseValue(parts[0])
    var sample: MetricSample
    sample.name = name
    sample.labels = labels
    sample.value = value
    sample.kind = kind
    sample.raw = rawValue
    if kind == mvInvalid:
      result.problems.add "the sample '" & name & "' carries an invalid value"
    if parts.len > 2:
      result.problems.add "the sample '" & name & "' carries too many fields"
    result.samples.add(sample)
  if result.samples.len == 0 and result.problems.len == 0:
    result.outcome = poEmpty
  elif result.problems.len > 0 and result.samples.len == 0:
    result.outcome = poMalformed
  else:
    result.outcome = poParsed
  result

proc labelKey*(labels: Table[string, string]): string =
  ## The stable identity of a label set.
  ##
  ## The labels are sorted by name, so the identity does not depend on the
  ## order in which the exporter emitted them. The identity is used to
  ## detect two series that share a metric name and a label set (W3).
  var names: seq[string] = @[]
  for name in labels.keys:
    names.add name
  names.sort()
  var key = ""
  for name in names:
    key.add name & "\x00" & labels[name] & "\x01"
  key

