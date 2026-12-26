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
  let sb = StringBuilder(capacity=32 + msg.length())
  sb.write_string("{\"kind\":\"error\",\"msg\":")
  write_json_string(sb, msg)
  sb.write_char('}')
  sb.to_string()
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
  let stops : Array[(Int32, Int32)] = if report.full {
    []
  } else {
    stoppers_with(sweep_edges, report)
  }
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
    let stop = if report.full { (-1, -1) } else { stops[i] }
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
  let cols = sheet.cols
  let sb = StringBuilder(capacity=160 + chain.length() * 48)
  sb.write_string("{\"kind\":\"prov\",\"cell\":")
  write_json_string(sb, cell_name(col, row))
  sb.write_string(",\"v\":")
  write_value_json(sb, value_at(sheet, col, row))
  sb.write_string(",\"text\":")
  write_json_string(sb, text_at(sheet, col, row))
  sb.write_string(",\"chain\":[")
  for i in 0..<chain.length() {
    if i > 0 {
      sb.write_char(',')
    }
    let from = chain[i].0
    let level = chain[i].1
    let to = chain[i].2
    sb.write_string("{\"from\":")
    write_json_string(sb, cell_name(from % cols, from / cols))
    sb.write_string(",\"to\":")
    write_json_string(sb, cell_name(to % cols, to / cols))
    sb.write_string(",\"level\":")
    sb.write_object(level)
    sb.write_char('}')
  }
  sb.write_string("]}")
  sb.to_string()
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
  let sb = StringBuilder(capacity=192)
  sb.write_string("{\"kind\":\"why\",\"cell\":")
  write_json_string(sb, cell_name(col, row))
  match cutoff_reason(sheet, report, col, row) {
    Some(reason) => {
      sb.write_string(",\"stopped\":true,\"stop\":")
      write_json_string(sb, cell_name(reason.col, reason.row))
      sb.write_string(",\"text\":")
      write_json_string(sb, reason.text)
      sb.write_string(",\"value\":")
      write_json_string(sb, reason.value)
      sb.write_string(",\"steps\":")
      sb.write_object(reason.steps)
    }
    None =>
      sb.write_string(
        ",\"stopped\":false,\"stop\":\"\",\"text\":\"\",\"value\":\"\",\"steps\":0",
      )
  }
  sb.write_string(",\"trace_truncated\":")
  sb.write_string(if trace_truncated(report) { "true" } else { "false" })
  sb.write_char('}')
  sb.to_string()
}

///|
/// Where the asked cell's error came from, as one object. This is the other half
/// of `why`: `why` explains a cell that was skipped, `cause` explains a cell that
/// recomputed and holds an error.
fn cause_json(sheet : Sheet, col : Int32, row : Int32) -> String {
  let sb = StringBuilder(capacity=192)
  sb.write_string("{\"kind\":\"cause\",\"cell\":")
  write_json_string(sb, cell_name(col, row))
  match error_source(sheet, col, row) {
    Some(src) => {
      sb.write_string(",\"error\":")
      write_json_string(sb, src.code)
      sb.write_string(",\"source\":")
      write_json_string(sb, cell_name(src.col, src.row))
      sb.write_string(",\"text\":")
      write_json_string(sb, src.text)
      sb.write_string(",\"steps\":")
      sb.write_object(src.steps)
      sb.write_string(",\"cycle\":")
      sb.write_string(if src.cycle { "true" } else { "false" })
      sb.write_string(",\"ring\":[")
      for i in 0..<src.ring.length() {
        if i > 0 {
          sb.write_char(',')
        }
        let p = src.ring[i]
        write_json_string(sb, cell_name(p.0, p.1))
      }
      sb.write_char(']')
    }
    None =>
      sb.write_string(
        ",\"error\":\"\",\"source\":\"\",\"text\":\"\",\"steps\":0,\"cycle\":false,\"ring\":[]",
      )
  }
  sb.write_char('}')
  sb.to_string()
}

///|
/// The formula walk the 「求值过程」 panel draws: one line per subexpression with the
/// value it produced. Same `explain_steps` the page calls, so the protocol and the
/// panel cannot disagree about a formula — including about whether it was cut.
fn explain_json(sheet : Sheet, col : Int32, row : Int32) -> String {
  let (list, cut) = explain_steps(sheet, col, row)
  let sb = StringBuilder(capacity=192 + list.length() * 48)
  sb.write_string("{\"kind\":\"explain\",\"cell\":")
  write_json_string(sb, cell_name(col, row))
  sb.write_string(",\"steps\":[")
  for i in 0..<list.length() {
    if i > 0 {
      sb.write_char(',')
    }
    let step = list[i]
    sb.write_string("{\"text\":")
    write_json_string(sb, step.text)
    sb.write_string(",\"value\":")
    write_json_string(sb, step.value)
    sb.write_string(",\"depth\":")
    sb.write_object(step.depth)
    sb.write_char('}')
  }
  sb.write_string("],\"truncated\":")
  sb.write_string(if cut { "true" } else { "false" })
  sb.write_char('}')
  sb.to_string()
}

///|
/// The ring through one cell, in path order. Empty when the cell is not on a
/// ring — including when the ring merely *pollutes* it, which `cycle_path`
/// already keeps apart and the protocol must not merge into one answer.
fn cycle_json(sheet : Sheet, col : Int32, row : Int32) -> String {
  let ring = cycle_path(sheet, col, row)
  let sb = StringBuilder(capacity=96 + ring.length() * 12)
  sb.write_string("{\"kind\":\"cycle\",\"cell\":")
  write_json_string(sb, cell_name(col, row))
  sb.write_string(",\"ring\":[")
  for i in 0..<ring.length() {
    if i > 0 {
      sb.write_char(',')
    }
    write_json_string(sb, cell_name(ring[i].0, ring[i].1))
  }
  sb.write_string("]}")
  sb.to_string()
}

///|
/// The last sweep's `trace_csv`, for a JavaScript consumer that wants the same
/// file the page's 「传播报告」 button downloads.
fn trace_json(sheet : Sheet, report : RecalcReport) -> String {
  let csv = trace_csv(sheet, report)
  let sb = StringBuilder(capacity=csv.length() + 128)
  sb.write_string("{\"kind\":\"trace\",\"csv\":")
  write_json_string(sb, csv)
  sb.write_string(",\"visited\":")
  sb.write_object(report.visited)
  sb.write_string(",\"rows\":")
  sb.write_object(trace_rows(report))
  sb.write_string(",\"truncated\":")
  sb.write_string(if trace_truncated(report) { "true" } else { "false" })
  sb.write_char('}')
  sb.to_string()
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
    let sb = StringBuilder(capacity=64)
    sb.write_string("{\"kind\":\"new\",\"cols\":")
    sb.write_object(safe_cols)
    sb.write_string(",\"rows\":")
    sb.write_object(safe_rows)
    sb.write_char('}')
    sb.to_string()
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
    let sb = StringBuilder(capacity=96)
    sb.write_string("{\"kind\":\"value\",\"cell\":")
    write_json_string(sb, cell_name(col, row))
    sb.write_string(",\"v\":")
    write_value_json(sb, value_at(sheet, col, row))
    sb.write_char('}')
    sb.to_string()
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
    let sb = StringBuilder(capacity=48)
    sb.write_string("{\"kind\":\"pong\",\"gen\":")
    sb.write_object(current().gen)
    sb.write_char('}')
    sb.to_string()
  } else {
    err_json("unknown command")
  }
}

///|
fn names_json(sheet : Sheet) -> String {
  let names = names_of(sheet)
  let sb = StringBuilder(capacity=128 + names.length() * 64)
  sb.write_string("{\"kind\":\"names\",\"names\":[")
  for i in 0..<names.length() {
    if i > 0 {
      sb.write_char(',')
    }
    let r = names[i]
    sb.write_string("{\"name\":")
    write_json_string(sb, r.name)
    sb.write_string(",\"from\":")
    write_json_string(sb, cell_name(r.c1, r.r1))
    sb.write_string(",\"to\":")
    write_json_string(sb, cell_name(r.c2, r.r2))
    sb.write_string(",\"label\":")
    write_json_string(sb, r.label())
    sb.write_char('}')
  }
  sb.write_string("]}")
  sb.to_string()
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
  "0.3.50"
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
