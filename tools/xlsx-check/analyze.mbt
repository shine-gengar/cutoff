// Running Cutoff on the loaded worksheet: full recompute, lint, error
// attribution, slices and optional what-if edit with trace.

///|
fn pattern_msg(col : Int32, row : Int32, expected : String) -> String {
  "与上一行不再成模式：把 \{@cutoff.cell_name(col, row - 1)} 往下拖应得 \{expected}"
}

///|
/// Corrects Cutoff's fill-pattern lint for formulas that carry Excel `$`
/// anchors. Cutoff's own `shift_formula` treats every reference as relative;
/// when the source formulas use `$` that produces a false positive on a
/// correctly filled column (and a wrong "expected" text on a real break). The
/// other lint rules are spelling-independent and pass through unchanged.
fn adjust_lint(
  findings : Array[@cutoff.LintFinding],
  originals : Map[Int32, String],
  cols : Int32,
) -> Array[LintRow] {
  let out : Array[LintRow] = []
  for f in findings {
    if f.msg.contains("与上一行不再成模式") && f.row > 0 {
      let key = f.row * cols + f.col
      match (originals.get(key), originals.get(key - cols)) {
        (Some(current), Some(above)) => {
          let expected = shift_formula_excel(above, 0, 1)
          let expected_norm = normalize_excel_formula(expected)
          let current_norm = normalize_excel_formula(current)
          if expected_norm != current_norm {
            out.push(LintRow::{
              col: f.col,
              row: f.row,
              msg: pattern_msg(f.col, f.row, expected),
            })
          }
        }
        _ => out.push(LintRow::{ col: f.col, row: f.row, msg: f.msg, })
      }
    } else {
      out.push(LintRow::{ col: f.col, row: f.row, msg: f.msg, })
    }
  }
  out
}

///|
fn error_source_text(sheet : @cutoff.Sheet, col : Int32, row : Int32) -> String {
  match @cutoff.error_source(sheet, col, row) {
    Some(src) =>
      if src.col == col && src.row == row {
        "本格"
      } else {
        "来自 \{@cutoff.cell_name(src.col, src.row)}（\{src.steps} 跳）"
      }
    None => ""
  }
}

///|
fn cycle_chain(sheet : @cutoff.Sheet, col : Int32, row : Int32) -> String {
  let ring = @cutoff.cycle_path(sheet, col, row)
  if ring.length() == 0 {
    return ""
  }
  let sb = StringBuilder()
  for i in 0..<ring.length() {
    if i > 0 {
      sb.write_string(" → ")
    }
    sb.write_string(@cutoff.cell_name(ring[i].0, ring[i].1))
  }
  sb.to_string()
}

///|
fn make_trace(
  sheet : @cutoff.Sheet,
  report : @cutoff.RecalcReport,
) -> TraceInfo {
  TraceInfo::{
    rows: @cutoff.trace_rows(report),
    truncated: @cutoff.trace_truncated(report),
    csv: @cutoff.trace_csv(sheet, report),
  }
}

///|
fn prepare_parse_probe(load : LoadInfo) -> @cutoff.Sheet {
  let probe = @cutoff.new_sheet(1, 1)
  for n in load.names {
    if n.status == "已载入" {
      ignore(
        try {
          ignore(@cutoff.set_name(probe, n.name, 0, 0, 0, 0))
          None
        } catch {
          e => Some(e)
        },
      )
    }
  }
  probe
}

///|
fn analyze(opts : Options, input_path : String) -> Analysis raise ToolError {
  let prepared = load_workbook(input_path, opts.sheet)
  analyze_prepared(opts, input_path, prepared)
}

///|
fn analyze_prepared(
  opts : Options,
  input_path : String,
  prepared : Prepared,
) -> Analysis raise ToolError {
  let info = prepared.info
  let sheet = prepared.sheet
  let cols = info.cols
  let full = @cutoff.recompute_all(sheet)

  // Formula cells in original spelling, keyed by row-major cell index. Only
  // needed to keep lint's fill-pattern rule honest about `$` anchors.
  let originals : Map[Int32, String] = Map([])
  for c in info.cells {
    if c.kind != "literal" {
      originals[c.row * cols + c.col] = c.original
    }
  }
  let lint = adjust_lint(@cutoff.lint_sheet(sheet), originals, cols)

  let probe = prepare_parse_probe(info)
  let errors : Array[IssueError] = []
  let cells : Array[CellResult] = []
  let mut parse_errors = 0
  for c in info.cells {
    let value = @cutoff.value_at(sheet, c.col, c.row)
    let value_text = @cutoff.to_text(value)
    let err_kind = match @cutoff.error_of(value) {
      Some(k) => @cutoff.err_name(k)
      None => ""
    }
    let source = if err_kind.length() > 0 {
      error_source_text(sheet, c.col, c.row)
    } else {
      ""
    }
    cells.push(CellResult::{
      col: c.col,
      row: c.row,
      kind: c.kind,
      original: c.original,
      text: c.text,
      value: value_text,
      error_kind: err_kind,
      error_source: source,
      display: c.display,
    })
    if err_kind.length() > 0 {
      let is_formula = c.kind != "literal"
      let formula = if is_formula { c.original } else { "" }
      let mut detail = ""
      if err_kind == "parse" {
        parse_errors = parse_errors + 1
        if has_cross_sheet_ref(c.text) {
          detail = "包含跨表或外部引用（如 Sheet!A1）；本工具一次只重算一个工作表，Cutoff 不解析此类引用"
        } else {
          let probe_rep = @cutoff.set_cell(probe, 0, 0, c.text)
          detail = if probe_rep.parse_msg.length() > 0 {
            probe_rep.parse_msg
          } else {
            "解析失败（Cutoff 不支持该语法或函数）"
          }
        }
      } else if err_kind == "cycle" {
        detail = cycle_chain(sheet, c.col, c.row)
      }
      errors.push(IssueError::{
        col: c.col,
        row: c.row,
        value: value_text,
        kind: err_kind,
        formula,
        source,
        detail,
      })
    }
  }

  // Slices describe the template as loaded, before any what-if edit.
  let slices : Array[SliceResult] = []
  for pos in opts.slices {
    if pos.0 < 0 || pos.0 >= info.cols || pos.1 < 0 || pos.1 >= info.rows {
      raise Failure(
        "切片坐标 \{@cutoff.cell_name(pos.0, pos.1)} 超出工作表尺寸 \{info.cols}×\{info.rows}",
      )
    }
    let count = @cutoff.slice_cells(sheet, pos.0, pos.1).length()
    slices.push(SliceResult::{
      col: pos.0,
      row: pos.1,
      count,
      csv: @cutoff.slice_csv(sheet, pos.0, pos.1),
    })
  }

  // ---- optional what-if edit ----------------------------------------------
  let mut edit_result : EditResult? = None
  let mut full_trace : TraceInfo? = None
  if opts.edits.length() > 0 {
    let pairs : Array[(Int32, Int32, String)] = []
    for e in opts.edits {
      if e.col < 0 || e.col >= info.cols || e.row < 0 || e.row >= info.rows {
        raise Failure(
          "编辑坐标 \{@cutoff.cell_name(e.col, e.row)} 超出工作表尺寸 \{info.cols}×\{info.rows}",
        )
      }
      pairs.push((e.col, e.row, e.text))
    }
    let report = if pairs.length() == 1 {
      @cutoff.set_cell(sheet, pairs[0].0, pairs[0].1, pairs[0].2)
    } else {
      @cutoff.set_cells(sheet, pairs)
    }
    edit_result = Some(EditResult::{
      count: pairs.length(),
      visited: report.visited,
      recomputed: report.recomputed,
      skipped: report.skipped,
      changed: report.changed,
      cycles: report.cycles,
      parse_msg: report.parse_msg,
      trace: make_trace(sheet, report),
    })
  } else if opts.want_trace {
    full_trace = Some(make_trace(sheet, full))
  }

  Analysis::{
    file: input_path,
    load: info,
    full,
    lint,
    errors,
    parse_errors,
    cells,
    slices,
    edit: edit_result,
    full_trace,
    cutoff_version: @cutoff.version(),
  }
}
