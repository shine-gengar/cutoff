// Browser-facing protocol.
//
// The page talks to the engine through one string-in/string-out function so the
// binding surface stays tiny: no JS objects, no shared memory, no callbacks into
// MoonBit. Every response is JSON built by hand from values the engine actually
// produced, which is what lets the UI claim "these numbers are measured".

///|
/// The engine instance the browser talks to. A one element array keeps the
/// module free of global mutable state while still allowing `new` to swap the
/// sheet out.
let state_cell : Array[Sheet] = [new_sheet(12, 14)]

///|
/// The report of the last mutation on `state_cell`, so `why` and `trace` can
/// answer without running a sweep of their own.
let state_report : Array[RecalcReport] = [empty_report()]

///|
fn current() -> Sheet {
  state_cell[0]
}

///|
fn split_tab(s : String) -> Array[String] {
  let out : Array[String] = []
  let n = s.length()
  let mut start = 0
  let mut i = 0
  while i < n {
    if ch_at(s, i) == '\t' {
      out.push(s[start:i].to_owned())
      start = i + 1
    }
    i = i + 1
  }
  out.push(s[start:n].to_owned())
  out
}

///|
fn field_int(fields : Array[String], i : Int32, fallback : Int32) -> Int32 {
  if i >= fields.length() {
    return fallback
  }
  match parse_num(fields[i]) {
    Some(v) => v.to_int()
    None => fallback
  }
}

///|
fn field_text(fields : Array[String], i : Int32) -> String {
  if i >= fields.length() {
    ""
  } else {
    fields[i]
  }
}

///|
fn err_json(msg : String) -> String {
  jobj([jpair("kind", jstr("error")), jpair("msg", jstr(msg))])
}

///|
/// Appends one recalculation report straight into `sb`. `values` carries only
/// cells whose value changed, `nodes` carries the sweep's own trace (so the
/// dependency view is drawn from engine output rather than guesses), and
/// `edges` is restricted to cells present in the trace to keep the payload
/// small on big sheets. Writing into the caller's builder avoids the
/// per-field string allocations the nested `jobj`/`jpair` helpers paid on a
/// 6016-cell full recompute.
fn write_report_json(
  sb : StringBuilder,
  sheet : Sheet,
  report : RecalcReport,
) -> Unit {
  let cols = sheet.cols
  sb.write_string("{\"kind\":\"report\",\"visited\":")
  sb.write_object(report.visited)
  sb.write_string(",\"recomputed\":")
  sb.write_object(report.recomputed)
  sb.write_string(",\"skipped\":")
  sb.write_object(report.skipped)
  sb.write_string(",\"changed\":")
  sb.write_object(report.changed)
  sb.write_string(",\"cycles\":")
  sb.write_object(report.cycles)
  sb.write_string(",\"gen\":")
  sb.write_object(report.gen)
  sb.write_string(",\"full\":")
  sb.write_string(if report.full { "true" } else { "false" })
  sb.write_string(",\"total_recomputes\":")
  sb.write_object(sheet.total_recomputes)
  sb.write_string(",\"parse\":")
  if report.parse_msg.length() > 0 {
    sb.write_string("{\"msg\":")
    write_json_string(sb, report.parse_msg)
    sb.write_string(",\"pos\":")
    sb.write_object(report.parse_pos)
    sb.write_char('}')
  } else {
    sb.write_string("null")
  }
  sb.write_string(",\"values\":[")
  let values = sheet.values
  for i in 0..<report.changed_cells.length() {
    if i > 0 {
      sb.write_char(',')
    }
    let idx = report.changed_cells[i]
    let r = idx / cols
    let c = idx - r * cols
    sb.write_string("{\"cell\":\"")
    write_cell_name(sb, c, r)
    sb.write_string("\",\"v\":")
    write_value_json(sb, values[idx])
    sb.write_char('}')
  }
  // The sweep's edges, computed once: `stopped_by` needs them and the graph needs
  // them. Two `trace_edges` calls used to mean two `precedent_list` walks per
  // traced cell, which is the most expensive part of a report.
  let sweep_edges = trace_edges(sheet, report)
  let changed : Map[Int32, Bool] = Map([])
  for cell in report.changed_cells {
    changed[cell] = true
  }
  let stops = stoppers_with(sweep_edges, report, changed)
  sb.write_string("],\"nodes\":[")
  for i in 0..<report.trace.length() {
    if i > 0 {
      sb.write_char(',')
    }
    let e = report.trace[i]
    let r = e.cell / cols
    let c = e.cell - r * cols
    sb.write_string("{\"cell\":\"")
    write_cell_name(sb, c, r)
    sb.write_string("\",\"why\":\"")
    sb.write_string(trace_why_name(e.why))
    sb.write_string("\",\"stopped_by\":\"")
    let stop = stops[i]
    if stop.0 >= 0 {
      let sr = stop.1 / cols
      write_cell_name(sb, stop.1 - sr * cols, sr)
    }
    sb.write_string("\"}")
  }
  // The same edges the stop walk used, serialised for the graph.
  sb.write_string("],\"edges\":[")
  for i in 0..<sweep_edges.length() {
    if i > 0 {
      sb.write_char(',')
    }
    let edge = sweep_edges[i]
    let r0 = edge.0 / cols
    let r1 = edge.1 / cols
    sb.write_string("[\"")
    write_cell_name(sb, edge.0 - r0 * cols, r0)
    sb.write_string("\",\"")
    write_cell_name(sb, edge.1 - r1 * cols, r1)
    sb.write_string("\"]")
  }
  sb.write_string("]}")
}

///|
fn report_json(sheet : Sheet, report : RecalcReport) -> String {
  let sb = StringBuilder(
    capacity=512 +
      report.changed_cells.length() * 40 +
      report.trace.length() * 64,
  )
  write_report_json(sb, sheet, report)
  sb.to_string()
}

///|
/// Appends the used cells as a JSON array `[{"cell","text","v"}, ...]`.
fn write_cells_json(sb : StringBuilder, sheet : Sheet, limit : Int32) -> Unit {
  let cols = sheet.cols
  let texts = sheet.texts
  let values = sheet.values
  sb.write_char('[')
  let mut i = 0
  let mut count = 0
  while i < texts.length() && count < limit {
    let text = texts[i]
    if text.length() > 0 {
      if count > 0 {
        sb.write_char(',')
      }
      count = count + 1
      let r = i / cols
      let c = i - r * cols
      sb.write_string("{\"cell\":\"")
      write_cell_name(sb, c, r)
      sb.write_string("\",\"text\":")
      write_json_string(sb, text)
      sb.write_string(",\"v\":")
      write_value_json(sb, values[i])
      sb.write_char('}')
    }
    i = i + 1
  }
  sb.write_char(']')
}

///|
fn demo_json(name : String) -> String {
  let spec = demo_rows(name)
  let cols = spec.0
  let rows = spec.1
  let sheet = new_sheet(cols, rows)
  ignore(load_cells(sheet, spec.2))
  let report = recompute_all(sheet)
  state_cell[0] = sheet
  state_report[0] = report
  let sb = StringBuilder(
    capacity=1024 +
      report.changed_cells.length() * 40 +
      report.trace.length() * 64,
  )
  sb.write_string("{\"kind\":\"demo\",\"cols\":")
  sb.write_object(cols)
  sb.write_string(",\"rows\":")
  sb.write_object(rows)
  sb.write_string(",\"cells\":")
  write_cells_json(sb, sheet, 20000)
  sb.write_string(",\"report\":")
  write_report_json(sb, sheet, report)
  sb.write_char('}')
  sb.to_string()
}

///|
/// Replaces the workbook with a batch of (cell, text) pairs and recalculates
/// once. Used when restoring a saved sheet and when importing a CSV: sending a
/// thousand `set` commands would run a thousand sweeps.
///
/// Wire format: `bulk \t cols \t rows \t A1 \t text \t B2 \t text ...`
/// The shape is clamped by `new_sheet` (engine.mbt), so this protocol and the
/// console share one limit.

///|
fn bulk_json(fields : Array[String]) -> String {
  let shape = clamp_shape(field_int(fields, 1, 12), field_int(fields, 2, 14))
  let cols = shape.0
  let rows = shape.1
  let sheet = new_sheet(cols, rows)
  let pairs : Array[(Int32, Int32, String)] = []
  let mut i = 3
  while i + 1 < fields.length() {
    match parse_cell_name(fields[i]) {
      Some(pos) => pairs.push((pos.0, pos.1, fields[i + 1]))
      None => ()
    }
    i = i + 2
  }
  ignore(load_cells(sheet, pairs))
  let report = recompute_all(sheet)
  state_cell[0] = sheet
  state_report[0] = report
  let sb = StringBuilder(
    capacity=1024 +
      report.changed_cells.length() * 40 +
      report.trace.length() * 64,
  )
  sb.write_string("{\"kind\":\"bulk\",\"cols\":")
  sb.write_object(cols)
  sb.write_string(",\"rows\":")
  sb.write_object(rows)
  sb.write_string(",\"loaded\":")
  sb.write_object(pairs.length())
  sb.write_string(",\"cells\":")
  write_cells_json(sb, sheet, 20000)
  sb.write_string(",\"report\":")
  write_report_json(sb, sheet, report)
  sb.write_char('}')
  sb.to_string()
}

///|
fn provenance_json(sheet : Sheet, col : Int32, row : Int32) -> String {
  let chain = provenance(sheet, col, row, 6)
  let items : Array[String] = []
  for i in 0..<chain.length() {
    let from = chain[i].0
    let level = chain[i].1
    let to = chain[i].2
    items.push(
      jobj([
        jpair("from", jstr(cell_name(from % sheet.cols, from / sheet.cols))),
        jpair("to", jstr(cell_name(to % sheet.cols, to / sheet.cols))),
        jpair("level", jint(level)),
      ]),
    )
  }
  jobj([
    jpair("kind", jstr("prov")),
    jpair("cell", jstr(cell_name(col, row))),
    jpair("v", value_json(value_at(sheet, col, row))),
    jpair("text", jstr(text_at(sheet, col, row))),
    jpair("chain", jarr(items)),
  ])
}

///|
/// Why a cell was skipped, as JSON: `stopped` says whether there is a stop,
/// `stop` names it, and `steps` is the distance from the asked cell.
fn why_json(
  sheet : Sheet,
  report : RecalcReport,
  col : Int32,
  row : Int32,
) -> String {
  let cell = cell_name(col, row)
  match cutoff_reason(sheet, report, col, row) {
    Some(reason) =>
      jobj([
        jpair("kind", jstr("why")),
        jpair("cell", jstr(cell)),
        jpair("stopped", jbool(true)),
        jpair("stop", jstr(cell_name(reason.col, reason.row))),
        jpair("text", jstr(reason.text)),
        jpair("value", jstr(reason.value)),
        jpair("steps", jint(reason.steps)),
        jpair("trace_truncated", jbool(trace_truncated(report))),
      ])
    None =>
      jobj([
        jpair("kind", jstr("why")),
        jpair("cell", jstr(cell)),
        jpair("stopped", jbool(false)),
        jpair("stop", jstr("")),
        jpair("text", jstr("")),
        jpair("value", jstr("")),
        jpair("steps", jint(0)),
        jpair("trace_truncated", jbool(trace_truncated(report))),
      ])
  }
}

///|
/// Where the asked cell's error came from, as one object. This is the other half
/// of `why`: `why` explains a cell that was skipped, `cause` explains a cell that
/// recomputed and holds an error.
fn cause_json(sheet : Sheet, col : Int32, row : Int32) -> String {
  let cell = cell_name(col, row)
  match error_source(sheet, col, row) {
    Some(src) =>
      jobj([
        jpair("kind", jstr("cause")),
        jpair("cell", jstr(cell)),
        jpair("error", jstr(src.code)),
        jpair("source", jstr(cell_name(src.col, src.row))),
        jpair("text", jstr(src.text)),
        jpair("steps", jint(src.steps)),
        jpair("cycle", jbool(src.cycle)),
        jpair("ring", jarr(src.ring.map(p => jstr(cell_name(p.0, p.1))))),
      ])
    None =>
      jobj([
        jpair("kind", jstr("cause")),
        jpair("cell", jstr(cell)),
        jpair("error", jstr("")),
        jpair("source", jstr("")),
        jpair("text", jstr("")),
        jpair("steps", jint(0)),
        jpair("cycle", jbool(false)),
        jpair("ring", jarr([])),
      ])
  }
}

///|
/// The formula walk the 「求值过程」 panel draws: one line per subexpression with the
/// value it produced. Same `explain_steps` the page calls, so the protocol and the
/// panel cannot disagree about a formula — including about whether it was cut.
fn explain_json(sheet : Sheet, col : Int32, row : Int32) -> String {
  let steps : Array[String] = []
  let (list, cut) = explain_steps(sheet, col, row)
  for step in list {
    steps.push(
      jobj([
        jpair("text", jstr(step.text)),
        jpair("value", jstr(step.value)),
        jpair("depth", jint(step.depth)),
      ]),
    )
  }
  jobj([
    jpair("kind", jstr("explain")),
    jpair("cell", jstr(cell_name(col, row))),
    jpair("steps", jarr(steps)),
    jpair("truncated", jbool(cut)),
  ])
}

///|
/// The ring through one cell, in path order. Empty when the cell is not on a
/// ring — including when the ring merely *pollutes* it, which `cycle_path`
/// already keeps apart and the protocol must not merge into one answer.
fn cycle_json(sheet : Sheet, col : Int32, row : Int32) -> String {
  let ring : Array[String] = []
  for p in cycle_path(sheet, col, row) {
    ring.push(jstr(cell_name(p.0, p.1)))
  }
  jobj([
    jpair("kind", jstr("cycle")),
    jpair("cell", jstr(cell_name(col, row))),
    jpair("ring", jarr(ring)),
  ])
}

///|
/// The last sweep's `trace_csv`, for a JavaScript consumer that wants the same
/// file the page's 「传播报告」 button downloads.
fn trace_json(sheet : Sheet, report : RecalcReport) -> String {
  jobj([
    jpair("kind", jstr("trace")),
    jpair("csv", jstr(trace_csv(sheet, report))),
    jpair("visited", jint(report.visited)),
    jpair("rows", jint(trace_rows(report))),
    jpair("truncated", jbool(trace_truncated(report))),
  ])
}

///|
fn handle(fields : Array[String]) -> String {
  let cmd = fields[0]
  if cmd == "new" {
    let cols = field_int(fields, 1, 12)
    let rows = field_int(fields, 2, 14)
    let shape = clamp_shape(cols, rows)
    let safe_cols = shape.0
    let safe_rows = shape.1
    state_cell[0] = new_sheet(safe_cols, safe_rows)
    state_report[0] = empty_report()
    jobj([
      jpair("kind", jstr("new")),
      jpair("cols", jint(safe_cols)),
      jpair("rows", jint(safe_rows)),
    ])
  } else if cmd == "set" {
    let sheet = current()
    let report = set_cell(
      sheet,
      field_int(fields, 1, 0),
      field_int(fields, 2, 0),
      field_text(fields, 3),
    )
    state_report[0] = report
    report_json(sheet, report)
  } else if cmd == "get" {
    let sheet = current()
    let col = field_int(fields, 1, 0)
    let row = field_int(fields, 2, 0)
    jobj([
      jpair("kind", jstr("value")),
      jpair("cell", jstr(cell_name(col, row))),
      jpair("v", value_json(value_at(sheet, col, row))),
    ])
  } else if cmd == "full" {
    let sheet = current()
    let report = recompute_all(sheet)
    state_report[0] = report
    report_json(sheet, report)
  } else if cmd == "cells" {
    let sheet = current()
    let sb = StringBuilder(capacity=1024)
    sb.write_string("{\"kind\":\"cells\",\"cols\":")
    sb.write_object(sheet.cols)
    sb.write_string(",\"rows\":")
    sb.write_object(sheet.rows)
    sb.write_string(",\"cells\":")
    write_cells_json(sb, sheet, 20000)
    sb.write_char('}')
    sb.to_string()
  } else if cmd == "prov" {
    let sheet = current()
    provenance_json(sheet, field_int(fields, 1, 0), field_int(fields, 2, 0))
  } else if cmd == "why" {
    why_json(
      current(),
      state_report[0],
      field_int(fields, 1, 0),
      field_int(fields, 2, 0),
    )
  } else if cmd == "cause" {
    cause_json(current(), field_int(fields, 1, 0), field_int(fields, 2, 0))
  } else if cmd == "explain" {
    explain_json(current(), field_int(fields, 1, 0), field_int(fields, 2, 0))
  } else if cmd == "cycle" {
    cycle_json(current(), field_int(fields, 1, 0), field_int(fields, 2, 0))
  } else if cmd == "trace" {
    trace_json(current(), state_report[0])
  } else if cmd == "demo" {
    demo_json(field_text(fields, 1))
  } else if cmd == "bulk" {
    bulk_json(fields)
  } else if cmd == "names" {
    names_json(current())
  } else if cmd == "name" {
    let sheet = current()
    let failure = try {
      let report = set_name(
        sheet,
        field_text(fields, 1),
        field_int(fields, 2, 0),
        field_int(fields, 3, 0),
        field_int(fields, 4, 0),
        field_int(fields, 5, 0),
      )
      state_report[0] = report
      None
    } catch {
      e => Some(e)
    }
    match failure {
      Some(e) => err_json(name_error_msg(e))
      None => names_json(sheet)
    }
  } else if cmd == "unname" {
    let sheet = current()
    match remove_name_report(sheet, field_text(fields, 1)) {
      Some(report) => state_report[0] = report
      None => ()
    }
    names_json(sheet)
  } else if cmd == "ping" {
    jobj([jpair("kind", jstr("pong")), jpair("gen", jint(current().gen))])
  } else {
    err_json("unknown command")
  }
}

///|
fn names_json(sheet : Sheet) -> String {
  let items : Array[String] = []
  for r in names_of(sheet) {
    items.push(
      jobj([
        jpair("name", jstr(r.name)),
        jpair("from", jstr(cell_name(r.c1, r.r1))),
        jpair("to", jstr(cell_name(r.c2, r.r2))),
        jpair("label", jstr(r.label())),
      ]),
    )
  }
  jobj([jpair("kind", jstr("names")), jpair("names", jarr(items))])
}

///|
/// Single entry point used by the browser. Fields are tab separated; the first
/// field is the command. Returns JSON on both success and failure so the UI never
/// has to distinguish an exception from a result.
#export_name("cutoff_api")
pub fn api(input : String) -> String {
  let fields = split_tab(input)
  if fields.length() == 0 {
    return err_json("empty request")
  }
  handle(fields)
}

///|
/// Version string surfaced in the UI footer.
#export_name("cutoff_version")
pub fn version() -> String {
  "0.3.44"
}

///|
test "api roundtrip" {
  let out = api("new\t4\t4")
  assert_true(out.length() > 0)
  ignore(api("set\t0\t0\t3"))
  ignore(api("set\t0\t1\t=A1*2"))
  let got = api("get\t0\t1")
  assert_true(
    got == "{\"kind\":\"value\",\"cell\":\"A2\",\"v\":{\"t\":\"num\",\"v\":6}}",
  )
  let report = api("set\t0\t0\t4")
  assert_true(report.length() > 10)
  let cells = api("cells")
  assert_true(cells.length() > 10)
  // A cutoff plus its downstream: the JSON protocol can explain it too.
  ignore(api("set\t2\t0\t=A1-A1+5"))
  ignore(api("set\t3\t0\t=C1+1"))
  ignore(api("set\t0\t0\t5"))
  let why = api("why\t3\t0")
  assert_true(why.contains("\"stopped\":true"))
  assert_true(why.contains("\"stop\":\"C1\""))
  assert_true(why.contains("\"steps\":1"))
  // Typing the same value back leaves the root unchanged; the skipped cells
  // below it name that root as the stop, not a missing reason.
  ignore(api("set\t0\t0\t5"))
  let same = api("why\t3\t0")
  assert_true(same.contains("\"stopped\":true"))
  assert_true(same.contains("\"stop\":\"A1\""))
  assert_true(same.contains("\"steps\":2"))
  let trace = api("trace")
  assert_true(trace.contains("\"kind\":\"trace\""))
  assert_true(trace.contains("D1,cutoff"))
  // Name edits also update the report `why` / `trace` read: after removing the
  // name, C1 must be in the removal sweep as a parse error.
  ignore(api("name\t预算\t0\t0\t0\t0"))
  ignore(api("set\t2\t0\t=预算"))
  ignore(api("unname\t预算"))
  let after = api("trace")
  assert_true(after.contains("C1"))
  assert_true(after.contains("#PARSE!"))
  // A sweep past the trace cap: `trace` says it is a prefix instead of handing
  // back 512 rows as if they were the whole sweep.
  let sb = StringBuilder()
  sb.write_string("bulk\t2\t520\tA1\t1\tB1\t=A1-A1+1")
  for r in 1..<520 {
    sb.write_string("\tB\{r + 1}\t=B\{r}+1")
  }
  ignore(api(sb.to_string()))
  ignore(api("set\t0\t0\t5"))
  let capped = api("trace")
  assert_true(capped.contains("\"truncated\":true"))
  assert_true(capped.contains("\"rows\":512"))
  assert_true(capped.contains("\"visited\":521"))
  assert_true(api("why\t1\t40").contains("\"trace_truncated\":true"))
  // The other half of the panel: where an error came from.
  ignore(api("new\t3\t2"))
  ignore(api("set\t0\t0\t0"))
  ignore(api("set\t1\t0\t=1/A1"))
  ignore(api("set\t2\t0\t=B1+1"))
  let cause = api("cause\t2\t0")
  assert_true(cause.contains("\"error\":\"#DIV/0!\""))
  assert_true(cause.contains("\"source\":\"B1\""))
  assert_true(cause.contains("\"steps\":1"))
  // A number has no cause, and the reply says so rather than inventing one.
  assert_true(api("cause\t0\t0").contains("\"source\":\"\""))
  // The two questions the page answered and the protocol did not: how a formula
  // unfolds, and whether a cell is on a ring.
  ignore(api("new\t3\t2"))
  ignore(api("set\t0\t0\t3"))
  ignore(api("set\t1\t0\t=A1*2"))
  let explain = api("explain\t1\t0")
  assert_true(explain.contains("\"kind\":\"explain\""))
  assert_true(explain.contains("\"text\":\"A1*2\""))
  assert_true(explain.contains("\"value\":\"6\""))
  assert_true(explain.contains("\"truncated\":false"))
  // Past the step cap the protocol says so, with the same flag the panel draws.
  let long = StringBuilder()
  long.write_string("=")
  for i in 1..<61 {
    if i > 1 {
      long.write_char('+')
    }
    long.write_string("A\{i}")
  }
  ignore(api("set\t2\t0\t" + long.to_string()))
  assert_true(api("explain\t2\t0").contains("\"truncated\":true"))
  // A literal has nothing to expand, and an empty ring is an answer, not an error.
  assert_true(api("explain\t0\t0").contains("\"steps\":[]"))
  assert_true(api("cycle\t0\t0").contains("\"ring\":[]"))
  // Two cells pointing at each other: the ring comes back in path order.
  ignore(api("set\t0\t0\t=B1"))
  let ring = api("cycle\t0\t0")
  assert_true(ring.contains("\"kind\":\"cycle\""))
  assert_true(ring.contains("\"A1\""))
  assert_true(ring.contains("\"B1\""))
}

///|
test "bulk restores a workbook in one sweep" {
  // 2 x 2 with one formula, loaded as (cell, text) pairs.
  let out = api("bulk\t4\t3\tA1\t2\tB1\t=A1*3\tA3\thello")
  assert_true(out.length() > 10)
  assert_true(out.contains("\"kind\":\"bulk\""))
  assert_true(out.contains("\"loaded\":3"))
  // The formula cell must be evaluated, and a literal string must survive.
  assert_true(
    api("get\t1\t0") ==
    "{\"kind\":\"value\",\"cell\":\"B1\",\"v\":{\"t\":\"num\",\"v\":6}}",
  )
  assert_true(api("get\t0\t2").contains("\"s\":\"hello\""))
}
