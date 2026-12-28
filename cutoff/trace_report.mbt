// The sweep's own trace, exported.
//
// Every number the console shows already comes from `RecalcReport`: four
// counters, the cells whose value changed, and one entry per visited cell with
// the reason it was visited. This file turns that report into a file a reviewer
// can keep next to the sheet — the same rows the propagation graph draws, in an
// order that is stable across runs.
//
// It is deliberately *not* a second traversal. Asking the graph again would
// make the export a reconstruction that can disagree with the engine; reading
// `report.trace` cannot.
//
// The `changed` column is what makes an early cutoff legible: a cell with
// `input_changed` and `changed=no` recomputed and landed on the same value, and
// the cells below it are `cutoff` because of that one row.
//
// The file carries no extra rows when the trace was truncated; `trace_truncated`
// and `trace_rows` say that, and every caller that shows the file shows the count
// next to it.

///|
/// How many cells this report kept. The sweep writes one entry per visited
/// cell until the trace reaches `TRACE_CAP`.
pub fn trace_rows(report : RecalcReport) -> Int32 {
  report.trace.length()
}

///|
/// Whether the trace is only a prefix of the sweep.
///
/// Every visited cell gets exactly one entry (cutoff, cycle, root or input) until
/// the cap, and `visited` counts the cells the sweep looked at, so a trace shorter
/// than `visited` can only mean the cap was reached. The exports say so instead of
/// letting a 512-row file pass for a 2040-cell sweep.
pub fn trace_truncated(report : RecalcReport) -> Bool {
  report.trace_on && report.visited > report.trace.length()
}

///|
/// One CSV row per cell the sweep visited, sorted by address.
///
/// Columns: `cell,why,value,text,changed,stopped_by`. `why` is the same stable
/// name the JSON API uses (`root`, `input_changed`, `cutoff`, `cycle`); `value`
/// is the value the cell holds now; `text` is its source, so a formula keeps its
/// `=`; `changed` says whether this sweep wrote a new value into the cell;
/// `stopped_by` names the upstream cell that stopped the wave (itself, on a
/// stop row), and is empty where nothing stopped.
///
/// Like the other engine CSV exports, the default carries a header line; use
/// `trace_csv_with` with `CsvOptions::with_header(false)` to omit it. The trace
/// is capped at 512 entries (`TRACE_CAP`), which is the same list the page
/// draws. `report` has to be one this sheet returned; it is read, never
/// recomputed.
pub fn trace_csv(sheet : Sheet, report : RecalcReport) -> String {
  trace_csv_with(sheet, report, CsvOptions::default())
}

///|
/// Trace CSV with explicit header options.
pub fn trace_csv_with(
  sheet : Sheet,
  report : RecalcReport,
  opts : CsvOptions,
) -> String {
  let trace = report.trace
  let n = trace.length()
  let order : Array[Int32] = Array::make(n, 0)
  let mut sorted = true
  let mut prev_cell = -1
  for i in 0..<n {
    order[i] = i
    let c = trace[i].cell
    if c < prev_cell {
      sorted = false
    }
    prev_cell = c
  }
  if !sorted {
    order.sort_by((a, b) => trace[a].cell.compare(trace[b].cell))
  }
  let changed_list = report.changed_cells
  let changed_small = changed_list.length() <= 16
  let changed : Map[Int32, Bool] = Map([])
  if !changed_small {
    for node in changed_list {
      changed[node] = true
    }
  }
  // Pre-sized for the common row shape (address, why, value, source, yes/no,
  // stop): the builder still grows if a sheet carries long texts.
  let sb = StringBuilder(capacity=64 + n * 40)
  if opts.header {
    sb.write_string("cell,why,value,text,changed,stopped_by\n")
  }
  let stops = stoppers_with(trace_edges(sheet, report), report)
  let mut previous = -1
  let cols = sheet.cols
  let values = sheet.values
  let texts = sheet.texts
  for oi in 0..<n {
    let idx = order[oi]
    let entry = trace[idx]
    let node = entry.cell
    if node == previous {
      // One entry per cell is an invariant of the sweep; skipping a repeat
      // keeps a malformed report from printing the same cell twice.
      continue
    }
    previous = node
    let r = node / cols
    let c = node - r * cols
    // Cell addresses and `why` names are made of letters, digits and '_' —
    // none of them can ever need CSV quoting.
    write_cell_name(sb, c, r)
    sb.write_char(',')
    sb.write_string(trace_why_name(entry.why))
    sb.write_char(',')
    match values[node] {
      // A quoted value can only arrive from a string cell; numbers, booleans
      // and error codes consist of characters CSV never quotes.
      VStr(s) => sb.write_string(csv_field(s))
      other => write_value_text(sb, other)
    }
    sb.write_char(',')
    sb.write_string(csv_field(texts[node]))
    sb.write_char(',')
    let is_changed = if changed_small {
      changed_list.contains(node)
    } else {
      changed.get_or_default(node, false)
    }
    if is_changed {
      sb.write_string("yes")
    } else {
      sb.write_string("no")
    }
    sb.write_char(',')
    let stop = stops[idx]
    if stop.0 >= 0 {
      let sr = stop.1 / cols
      write_cell_name(sb, stop.1 - sr * cols, sr)
    }
    sb.write_char('\n')
  }
  sb.to_string()
}

///|
test "a trace names the cell where the wave stopped" {
  let sheet = new_sheet(3, 2)
  ignore(set_cell(sheet, 0, 0, "1"))
  ignore(set_cell(sheet, 1, 0, "=A1-A1+1"))
  ignore(set_cell(sheet, 2, 0, "=B1+1"))
  ignore(recompute_all(sheet))
  let report = set_cell(sheet, 0, 0, "5")
  let csv = trace_csv(sheet, report)
  // B1 recomputed because its input changed and produced the same value; C1 is
  // the cell the wave never reached. Both facts are in the file, not inferred
  // from a counter.
  assert_eq(
    csv,
    "cell,why,value,text,changed,stopped_by\n" +
    "A1,root,5,5,yes,\n" +
    "B1,input_changed,1,=A1-A1+1,no,B1\n" +
    "C1,cutoff,2,=B1+1,no,B1\n",
  )
  let no_header = trace_csv_with(
    sheet,
    report,
    CsvOptions::default().with_header(false),
  )
  assert_true(no_header.has_prefix("A1,root,5,5,yes,"))
  // Three cells is well under the cap, and the report says so.
  assert_true(!trace_truncated(report))
  assert_eq(trace_rows(report), 3)
  // The untraced entry points keep the same counters and changed cells but
  // keep no rows; an intentionally empty trace is not a truncated one.
  let quiet = set_cell_untraced(sheet, 0, 0, "6")
  assert_eq(trace_rows(quiet), 0)
  assert_true(!trace_truncated(quiet))
  assert_eq(quiet.changed, 1)
  let quiet_full = recompute_all_untraced(sheet)
  assert_eq(trace_rows(quiet_full), 0)
  assert_true(!trace_truncated(quiet_full))
  assert_eq(quiet_full.visited, quiet_full.recomputed)
}

///|
test "a trace quotes text the way the other CSV exports do" {
  let sheet = new_sheet(3, 2)
  ignore(set_cell(sheet, 0, 0, "\"a,b\""))
  ignore(set_cell(sheet, 1, 0, "=CONCAT(A1,\"x\")"))
  ignore(recompute_all(sheet))
  let report = set_cell(sheet, 0, 0, "\"c,\"\"d\"\"\"")
  let csv = trace_csv(sheet, report)
  // The value and the source text of A1 are two different strings that quote
  // to the same CSV field here; both stay one field, so the report opens as a
  // table rather than as shifted columns.
  let want =
    #|cell,why,value,text,changed,stopped_by
    #|A1,root,"""c,""""d""""""","""c,""""d""""""",yes,
    #|B1,input_changed,"""c,""""d""""""x","=CONCAT(A1,""x"")",yes,
  assert_eq(csv, want + "\n")
}

///|
/// A trace that hits the cap says so instead of passing for the whole sweep.
test "a trace that hits the cap is marked, not passed off as the sweep" {
  // One chain of 520 formulas under B1, which is pinned to 1: editing A1 stops at
  // B1 and skips the other 519, so the sweep visits the edited root plus 520
  // formulas while the report keeps 512 of them.
  let sheet = new_sheet(2, 520)
  ignore(set_cell(sheet, 0, 0, "1"))
  ignore(set_cell(sheet, 1, 0, "=A1-A1+1"))
  for r in 1..<520 {
    ignore(set_cell(sheet, 1, r, "=B\{r}+1"))
  }
  ignore(recompute_all(sheet))
  let report = set_cell(sheet, 0, 0, "5")
  assert_eq(report.visited, 521)
  assert_true(trace_truncated(report))
  assert_eq(trace_rows(report), 512)
  let rows = trace_csv(sheet, report)
    .split("\n")
    .collect()
    .filter(line => !line.is_blank())
    .length()
  assert_eq(rows, 513)
  // Inside the prefix the answer is there; outside it the report declines to
  // guess, and `trace_truncated` is how a caller tells the two apart.
  match cutoff_reason(sheet, report, 1, 5) {
    Some(reason) => {
      assert_eq((reason.col, reason.row), (1, 0))
      assert_eq(reason.steps, 5)
    }
    None => fail("B6 should name B1")
  }
  assert_true(cutoff_reason(sheet, report, 1, 519) is None)
}

///|
test "a same-value edit names the root as the stop in the trace" {
  let sheet = new_sheet(3, 1)
  ignore(set_cell(sheet, 0, 0, "2"))
  ignore(set_cell(sheet, 1, 0, "=A1-A1+5"))
  ignore(set_cell(sheet, 2, 0, "=B1*2"))
  let report = set_cell(sheet, 0, 0, "2")
  assert_eq(
    trace_csv(sheet, report),
    "cell,why,value,text,changed,stopped_by\n" +
    "A1,root,2,2,no,A1\n" +
    "B1,cutoff,5,=A1-A1+5,no,A1\n" +
    "C1,cutoff,10,=B1*2,no,A1\n",
  )
}
