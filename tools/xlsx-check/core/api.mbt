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
/// Overall template health. Use `Status::name()` for the JSON/report spelling
/// (`"pass"` / `"fail"`); match on the enum instead of comparing strings.
pub enum Status {
  Pass
  Fail
}

///|
pub fn Status::name(self : Status) -> String {
  match self {
    Pass => "pass"
    Fail => "fail"
  }
}

///|
/// The kind of a template issue returned by `check_issues`.
pub enum IssueKind {
  Lint
  ParseError
  ErrorValue
  Unsupported
  EditParse
}

///|
pub fn IssueKind::name(self : IssueKind) -> String {
  match self {
    Lint => "lint"
    ParseError => "parse_error"
    ErrorValue => "error"
    Unsupported => "unsupported"
    EditParse => "edit"
  }
}

///|
/// One template problem without any rendered report text: the cheap path for
/// callers that only need to fail a CI gate or list cells to fix.
pub(all) struct Issue {
  kind : IssueKind
  sheet : String
  cell : String
  message : String
}

///|
/// Show for `Issue` (manual: `derive(Show)` is deprecated in this toolchain).
pub impl Show for Issue with fn output(self, logger) {
  logger.write_string(
    "Issue{kind=\{self.kind}, sheet=\"\{self.sheet}\", cell=\"\{self.cell}\", message=\"\{self.message}\"}",
  )
}

///|
/// Show for `IssueKind` using the same stable spellings as `IssueKind::name()`.
pub impl Show for IssueKind with fn output(self, logger) {
  logger.write_string(self.name())
}

///|
/// Lint engine options: fill-pattern mode (`block` default / `pair` legacy) and
/// rule tags to ignore (`fill-break`, `off-sheet`, `name-shadow`,
/// `name-unused`). Kept separate from `CheckOptions` so existing struct
/// literals of `CheckOptions` keep compiling.
pub(all) struct LintOptions {
  mode : String
  ignored_rules : Array[String]
}

///|
/// Default lint options: block mode, no ignored rules.
pub fn LintOptions::default() -> LintOptions {
  LintOptions::{ mode: "block", ignored_rules: [], }
}

///|
/// Choose `"block"` (default) or `"pair"` fill-pattern mode.
pub fn LintOptions::with_mode(self : LintOptions, mode : String) -> LintOptions {
  LintOptions::{ mode, ignored_rules: self.ignored_rules, }
}

///|
/// Ignore findings whose rule tag is in `rules`.
pub fn LintOptions::with_ignore(
  self : LintOptions,
  rules : Array[String],
) -> LintOptions {
  LintOptions::{ mode: self.mode, ignored_rules: rules, }
}

///|
pub fn CheckOptions::default() -> CheckOptions {
  CheckOptions::{
    sheet: None,
    all_sheets: false,
    edits: [],
    slices: [],
    want_trace: false,
    has_out: false,
    soft: false,
  }
}

///|
pub fn CheckOptions::with_sheet(
  self : CheckOptions,
  sheet : String,
) -> CheckOptions {
  CheckOptions::{
    sheet: Some(sheet),
    all_sheets: self.all_sheets,
    edits: self.edits,
    slices: self.slices,
    want_trace: self.want_trace,
    has_out: self.has_out,
    soft: self.soft,
  }
}

///|
pub fn CheckOptions::with_all_sheets(self : CheckOptions) -> CheckOptions {
  CheckOptions::{
    sheet: self.sheet,
    all_sheets: true,
    edits: self.edits,
    slices: self.slices,
    want_trace: self.want_trace,
    has_out: self.has_out,
    soft: self.soft,
  }
}

///|
pub fn CheckOptions::with_edits(
  self : CheckOptions,
  edits : Array[String],
) -> CheckOptions {
  CheckOptions::{
    sheet: self.sheet,
    all_sheets: self.all_sheets,
    edits,
    slices: self.slices,
    want_trace: self.want_trace,
    has_out: self.has_out,
    soft: self.soft,
  }
}

///|
pub fn CheckOptions::with_slices(
  self : CheckOptions,
  slices : Array[String],
) -> CheckOptions {
  CheckOptions::{
    sheet: self.sheet,
    all_sheets: self.all_sheets,
    edits: self.edits,
    slices,
    want_trace: self.want_trace,
    has_out: self.has_out,
    soft: self.soft,
  }
}

///|
pub fn CheckOptions::with_trace(self : CheckOptions) -> CheckOptions {
  CheckOptions::{
    sheet: self.sheet,
    all_sheets: self.all_sheets,
    edits: self.edits,
    slices: self.slices,
    want_trace: true,
    has_out: self.has_out,
    soft: self.soft,
  }
}

///|
pub fn CheckOptions::with_out(self : CheckOptions) -> CheckOptions {
  CheckOptions::{
    sheet: self.sheet,
    all_sheets: self.all_sheets,
    edits: self.edits,
    slices: self.slices,
    want_trace: self.want_trace,
    has_out: true,
    soft: self.soft,
  }
}

///|
pub fn CheckOptions::with_soft(self : CheckOptions) -> CheckOptions {
  CheckOptions::{
    sheet: self.sheet,
    all_sheets: self.all_sheets,
    edits: self.edits,
    slices: self.slices,
    want_trace: self.want_trace,
    has_out: self.has_out,
    soft: true,
  }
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
  status : Status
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
/// Hard cap on an in-memory workbook. Every consumer (CLI, browser page,
/// single-file Node CLI) shares this check so a huge file is rejected before
/// the zip/xml reader allocates memory for it.
const MAX_XLSX_BYTES : Int32 = 64 * 1024 * 1024

///|
fn known_lint_rule(rule : String) -> Bool {
  rule == "fill-break" ||
  rule == "off-sheet" ||
  rule == "name-shadow" ||
  rule == "name-unused"
}

///|
/// Validate and trim lint options at the public boundary.
fn normalize_lint_options(lint : LintOptions) -> LintOptions raise ToolError {
  let mode = owned_trim(lint.mode)
  if mode != "block" && mode != "pair" {
    raise Failure("--lint-mode 需要 block 或 pair：\{lint.mode}")
  }
  let rules : Array[String] = []
  for rule in lint.ignored_rules {
    let r = owned_trim(rule)
    if r.length() == 0 {
      continue
    }
    if !known_lint_rule(r) {
      raise Failure(
        "未知 lint 规则：\{r}（可用：fill-break / off-sheet / name-shadow / name-unused）",
      )
    }
    rules.push(r)
  }
  LintOptions::{ mode, ignored_rules: rules, }
}

///|
fn reject_oversized_len(n : Int32) -> Unit raise ToolError {
  if n > MAX_XLSX_BYTES {
    raise Failure(
      "xlsx 文件过大（\{n} 字节；上限 64 MB = \{MAX_XLSX_BYTES} 字节）",
    )
  }
}

///|
fn reject_oversized_input(bytes : Bytes) -> Unit raise ToolError {
  reject_oversized_len(bytes.length())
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
  check_bytes_with_lint(bytes, file_label, req, LintOptions::default())
}

///|
/// `check_bytes` with explicit lint mode/ignored rules.
pub fn check_bytes_with_lint(
  bytes : Bytes,
  file_label : String,
  req : CheckOptions,
  lint : LintOptions,
) -> CheckResult raise ToolError {
  reject_oversized_input(bytes)
  let lint = normalize_lint_options(lint)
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
    let analyses = analyze_all_sheets(file_label, prepared, lint)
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
        Pass
      } else {
        Fail
      },
    }
  }
  let prepared = load_workbook_bytes(bytes, req.sheet, source_label=file_label)
  let a = analyze_prepared(opts, file_label, prepared, lint~)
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
      Pass
    } else {
      Fail
    },
  }
}

///|
/// Turns one analysis into its flat issue list (no rendered report text).
fn issues_of_analysis(a : Analysis) -> Array[Issue] {
  let sheet = a.load.sheet
  let out : Array[Issue] = []
  for f in a.lint {
    out.push(Issue::{
      kind: Lint,
      sheet,
      cell: @cutoff.cell_name(f.col, f.row),
      message: f.msg,
    })
  }
  for e in a.errors {
    let kind = if e.kind == "parse" { ParseError } else { ErrorValue }
    let cell = @cutoff.cell_name(e.col, e.row)
    let mut message = if e.detail.length() > 0 {
      if kind is ParseError {
        "解析失败：" + e.detail
      } else {
        e.value + "：" + e.detail
      }
    } else {
      e.value
    }
    if e.source.length() > 0 {
      message = message + "；" + e.source
    }
    out.push(Issue::{ kind, sheet, cell, message, })
  }
  for item in a.load.unsupported {
    out.push(Issue::{ kind: Unsupported, sheet, cell: "", message: item, })
  }
  match a.edit {
    Some(e) =>
      if e.parse_msg.length() > 0 {
        out.push(Issue::{
          kind: EditParse,
          sheet,
          cell: "",
          message: e.parse_msg,
        })
      }
    None => ()
  }
  out
}

///|
/// Checks a workbook and returns only the issue list — the cheap path for CI
/// gates and scripts that do not need the Markdown report or CSV/JSON exports.
/// Honours `sheet`, `all_sheets` and `edits`; `slices`, `want_trace` and `has_out`
/// are ignored (no report text is rendered).
pub fn check_issues(
  bytes : Bytes,
  file_label : String,
  req : CheckOptions,
) -> Array[Issue] raise ToolError {
  check_issues_with_lint(bytes, file_label, req, LintOptions::default())
}

///|
/// `check_issues` with explicit lint mode/ignored rules.
pub fn check_issues_with_lint(
  bytes : Bytes,
  file_label : String,
  req : CheckOptions,
  lint : LintOptions,
) -> Array[Issue] raise ToolError {
  reject_oversized_input(bytes)
  let lint = normalize_lint_options(lint)
  let edits : Array[Edit] = []
  for spec in req.edits {
    edits.push(parse_edit_arg(spec))
  }
  for spec in req.slices {
    match parse_cell_arg(spec) {
      Some(_) => ()
      None => raise Failure("--slice 的单元格坐标无效：\{spec}")
    }
  }
  let opts = Options::{
    edits,
    slices: [],
    want_trace: false,
    out_dir: None,
    soft: req.soft,
  }
  if req.all_sheets {
    if req.sheet is Some(_) {
      raise Failure("--sheet 与 --all-sheets 不能同时使用")
    }
    if edits.length() > 0 || req.slices.length() > 0 || req.want_trace {
      raise Failure(
        "--all-sheets 目前不能与 --edit / --slice / --trace 同用；先用 --all-sheets 体检整个工作簿，再用 --sheet 对单表做 what-if",
      )
    }
    let prepared = load_workbook_bytes(bytes, None, source_label=file_label)
    let analyses = analyze_all_sheets(file_label, prepared, lint)
    let out : Array[Issue] = []
    for a in analyses {
      for issue in issues_of_analysis(a) {
        out.push(issue)
      }
    }
    return out
  }
  let prepared = load_workbook_bytes(bytes, req.sheet, source_label=file_label)
  let a = analyze_prepared(opts, file_label, prepared, lint~)
  issues_of_analysis(a)
}
