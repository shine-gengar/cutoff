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
/// A trace is a report rather than a workbook, so unlike `csv_from_sheet` and
/// `slice_csv` it carries a header line. The trace is capped at 512 entries
/// (`TRACE_CAP`), which is the same list the page draws. `report` has to be one
/// this sheet returned; it is read, never recomputed.
pub fn trace_csv(sheet : Sheet, report : RecalcReport) -> String {
  let rows : Array[(Int32, TraceWhy)] = []
  for entry in report.trace {
    rows.push((entry.cell, entry.why))
  }
  rows.sort_by((a, b) => a.0.compare(b.0))
  let changed : Map[Int32, Bool] = Map([])
  for node in report.changed_cells {
    changed[node] = true
  }
  let sb = StringBuilder()
  sb.write_string("cell,why,value,text,changed,stopped_by\n")
  let stops = stoppers(sheet, report)
  let mut previous = -1
  for row in rows {
    let node = row.0
    if node == previous {
      // One entry per cell is an invariant of `push_trace`; skipping a repeat
      // keeps a malformed report from printing the same cell twice.
      continue
    }
    previous = node
    let c = node % sheet.cols
    let r = node / sheet.cols
    sb.write_string(slice_field(cell_name(c, r)))
    sb.write_char(',')
    sb.write_string(slice_field(trace_why_name(row.1)))
    sb.write_char(',')
    sb.write_string(slice_field(to_text(value_at(sheet, c, r))))
    sb.write_char(',')
    sb.write_string(slice_field(text_at(sheet, c, r)))
    sb.write_char(',')
    if changed.get(node) == Some(true) {
      sb.write_string("yes")
    } else {
      sb.write_string("no")
    }
    sb.write_char(',')
    match stops.get(node) {
      Some((_, stop)) =>
        sb.write_string(
          slice_field(cell_name(stop % sheet.cols, stop / sheet.cols)),
        )
      None => ()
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
