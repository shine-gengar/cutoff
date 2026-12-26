// Public boundary of the template checker: both the CLI and the browser build
// call `check_bytes`. Keeping the file-system side out of this package is what
// lets the same checker run in a web page without Node imports.

///|
pub(all) struct CheckOptions {
  sheet : String?
  all_sheets : Bool
  edits : Array[String]
  slices : Array[String]
  want_trace : Bool
  has_out : Bool
  soft : Bool
}

///|
pub(all) struct CheckResult {
  report : String
  summary : String
  cells_csv : String
  lint_csv : String
  errors_csv : String
  trace_csv : String
  slices : Array[(String, String)]
  files : Array[(String, String)]
  issues : Int32
  status : String
}

///|
fn parse_cell_arg(text : String) -> (Int32, Int32)? {
  let trimmed = owned_trim(text)
  let normalized = normalize_excel_formula("=\{trimmed}")
  let body = if normalized.has_prefix("=") {
    normalized[1:].to_owned()
  } else {
    normalized
  }
  @cutoff.parse_cell_name(body)
}

///|
fn parse_edit_arg(spec : String) -> Edit raise ToolError {
  match spec.find("=") {
    None =>
      raise Failure(
        "--edit 需要 CELL=TEXT，例如 --edit A1=41 或 --edit B1==A1*2",
      )
    Some(eq) => {
      let cell_text = owned_trim(spec[:eq].to_owned())
      let raw = spec[eq + 1:].to_owned()
      match parse_cell_arg(cell_text) {
        None => raise Failure("--edit 的单元格坐标无效：\{cell_text}")
        Some(pos) => {
          let text = if raw.has_prefix("=") {
            normalize_excel_formula(raw)
          } else {
            raw
          }
          Edit::{ col: pos.0, row: pos.1, raw, text, }
        }
      }
    }
  }
}

///|
/// Check an xlsx workbook held in memory. `file_label` is only the display name
/// in the report; `edits`/`slices` use the CLI spelling (`A1=150`, `B1==A1*2`,
/// `D1`).
pub fn check_bytes(
  bytes : Bytes,
  file_label : String,
  req : CheckOptions,
) -> CheckResult raise ToolError {
  let edits : Array[Edit] = []
  for spec in req.edits {
    edits.push(parse_edit_arg(spec))
  }
  let slices : Array[(Int32, Int32)] = []
  for spec in req.slices {
    match parse_cell_arg(spec) {
      Some(pos) => slices.push(pos)
      None => raise Failure("--slice 的单元格坐标无效：\{spec}")
    }
  }
  let opts = Options::{
    edits,
    slices,
    want_trace: req.want_trace,
    out_dir: if req.has_out {
      Some("out")
    } else {
      None
    },
    soft: req.soft,
  }
  if req.all_sheets {
    if req.sheet is Some(_) {
      raise Failure("--sheet 与 --all-sheets 不能同时使用")
    }
    if edits.length() > 0 || slices.length() > 0 || req.want_trace {
      raise Failure(
        "--all-sheets 目前不能与 --edit / --slice / --trace 同用；先用 --all-sheets 体检整个工作簿，再用 --sheet 对单表做 what-if",
      )
    }
    let prepared = load_workbook_bytes(bytes, None, source_label=file_label)
    let analyses = analyze_all_sheets(file_label, prepared)
    let names : Array[String] = [
      "report.md", "cells.csv", "lint.csv", "errors.csv", "summary.json",
    ]
    let written : Array[String] = if req.has_out { names } else { [] }
    let report = render_workbook_report(analyses, written, opts)
    let cells_csv = render_workbook_cells_csv(analyses)
    let lint_csv = render_workbook_lint_csv(analyses)
    let errors_csv = render_workbook_errors_csv(analyses)
    let summary = render_workbook_summary_json(
      analyses,
      prepared.all_names,
      file_label,
    )
    let mut total_issues = 0
    for a in analyses {
      total_issues = total_issues + issue_count(a)
    }
    let files : Array[(String, String)] = []
    if req.has_out {
      files.push(("report.md", report))
      files.push(("cells.csv", cells_csv))
      files.push(("lint.csv", lint_csv))
      files.push(("errors.csv", errors_csv))
      files.push(("summary.json", summary))
    }
    return CheckResult::{
      report,
      summary,
      cells_csv,
      lint_csv,
      errors_csv,
      trace_csv: "",
      slices: [],
      files,
      issues: total_issues,
      status: if total_issues == 0 {
        "pass"
      } else {
        "fail"
      },
    }
  }
  let prepared = load_workbook_bytes(bytes, req.sheet, source_label=file_label)
  let a = analyze_prepared(opts, file_label, prepared)
  let trace_opt : TraceInfo? = match a.edit {
    Some(e) => Some(e.trace)
    None => a.full_trace
  }
  let names : Array[String] = [
    "report.md", "cells.csv", "lint.csv", "errors.csv", "summary.json",
  ]
  if trace_opt is Some(_) {
    names.push("trace.csv")
  }
  for s in a.slices {
    names.push("slice_" + @cutoff.cell_name(s.col, s.row) + ".csv")
  }
  let written : Array[String] = if req.has_out { names } else { [] }
  let report = render_report(a, opts, written)
  let cells_csv = render_cells_csv(a)
  let lint_csv = render_lint_csv(a)
  let errors_csv = render_errors_csv(a)
  let summary = render_summary_json(a)
  let trace_csv = match trace_opt {
    Some(t) => t.csv
    None => ""
  }
  let slices_out : Array[(String, String)] = []
  for s in a.slices {
    slices_out.push((@cutoff.cell_name(s.col, s.row), s.csv))
  }
  let files : Array[(String, String)] = []
  if req.has_out {
    files.push(("report.md", report))
    files.push(("cells.csv", cells_csv))
    files.push(("lint.csv", lint_csv))
    files.push(("errors.csv", errors_csv))
    files.push(("summary.json", summary))
    if trace_opt is Some(_) {
      files.push(("trace.csv", trace_csv))
    }
    for s in a.slices {
      files.push(("slice_" + @cutoff.cell_name(s.col, s.row) + ".csv", s.csv))
    }
  }
  let issues = issue_count(a)
  CheckResult::{
    report,
    summary,
    cells_csv,
    lint_csv,
    errors_csv,
    trace_csv,
    slices: slices_out,
    files,
    issues,
    status: if issues == 0 {
      "pass"
    } else {
      "fail"
    },
  }
}
