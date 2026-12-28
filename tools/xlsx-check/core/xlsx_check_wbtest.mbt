///|
fn make_test_workbook() -> Bytes raise {
  let wb = @mbtexcel.new_workbook()
  let ws = wb.add_sheet("Sheet1")
  ignore(wb.add_sheet("Sheet2"))
  ws.set_cell_value("A1", @xlsx.CellValue::Numeric(100.0))
  ws.set_cell_value("A2", @xlsx.CellValue::Numeric(200.0))
  ws.set_cell_formula("A3", "SUM($A$1:$A$2)", value="300")
  ws.set_cell_formula("A4", "$A$1*2", value="200")
  ws.set_cell_formula("B1", "A3-A3+5", value="5")
  ws.set_cell_formula("B2", "B1*2", value="10")
  ws.set_cell_formula("C1", "sum($a$1:$a$2)", value="300")
  wb.set_defined_name(@xlsx.DefinedName::new("Budget", "Sheet1!$A$1:$A$2"))
  ws.set_cell_formula("D1", "SUM(Budget)", value="300")
  ws.set_cell_formula("E1", "$A$1+B1", value="105")
  ws.set_cell_formula("E2", "$A$1+B2", value="110")
  ws.set_cell_formula("E3", "$A$1+B2", value="110")
  ws.set_cell_formula("F1", "1/0", value="#DIV/0!")
  ws.set_cell_formula("G1", "G2+1", value="0")
  ws.set_cell_formula("G2", "G1+1", value="0")
  ws.set_cell_formula("H1", "FOO(1)", value="0")
  ws.set_cell_formula("I1", "SUM(", value="0")
  ws.set_cell_value("K1", @xlsx.CellValue::String("123"))
  ws.set_cell_value("L1", @xlsx.CellValue::Bool(true))
  @mbtexcel.write(wb)
}

///|
fn find_cell_result(a : Analysis, col : Int32, row : Int32) -> CellResult? {
  for c in a.cells {
    if c.col == col && c.row == row {
      return Some(c)
    }
  }
  None
}

///|
test "normalize Excel dialect strips anchors and preserves strings/functions" {
  assert_eq(normalize_excel_formula("=sum($a$1:$B$2)"), "=sum(A1:B2)")
  assert_eq(md_cell("a|b`c\nd"), "a\\|b\u{FF40}c d")
  assert_eq(json_escape("a\u{1}b\"c"), "a\\u0001b\\\"c")
  assert_eq(normalize_excel_formula("=$a$1+$B2+C$3+$D$4"), "=A1+B2+C3+D4")
  assert_eq(normalize_excel_formula("=\"$A$1\""), "=\"$A$1\"")
  assert_eq(normalize_excel_formula("=LOG10($B$1)"), "=LOG10(B1)")
  assert_eq(normalize_excel_formula("A1"), "A1")
  assert_eq(shift_formula_excel("=$A$1+B2", 0, 1), "=$A$1+B3")
  assert_eq(shift_formula_excel("=SUM(A$1:B2)", 1, 1), "=SUM(B$1:C3)")
  assert_eq(shift_formula_excel("=LOG10(A1)", 1, 0), "=LOG10(B1)")
  assert_eq(shift_formula_excel("=A1", 0, -1), "=#REF!")
  assert_eq(shift_formula_excel("=$A$1", 0, -1), "=$A$1")
}

///|
test "load reads cells, names and Excel spellings from xlsx bytes" {
  let prep = load_workbook_bytes(make_test_workbook(), None)
  let info = prep.blocks[prep.selected].info
  assert_eq(info.sheet, "Sheet1")
  assert_eq(info.sheet_names.length(), 2)
  assert_eq(info.formulas, 14)
  assert_eq(info.literals, 4)
  assert_eq(info.cells.length(), 18)
  assert_eq(info.names.length(), 1)
  assert_eq(info.names[0].name, "Budget")
  assert_eq(info.names[0].status, "已载入")
  let mut found_c1 = false
  let mut found_k1 = false
  for c in info.cells {
    if c.col == 2 && c.row == 0 {
      found_c1 = true
      assert_eq(c.original, "=sum($a$1:$a$2)")
      assert_eq(c.text, "=sum(A1:A2)")
    }
    if c.col == 10 && c.row == 0 {
      found_k1 = true
      assert_eq(c.kind, "literal")
      assert_eq(c.text, "=\"123\"")
    }
  }
  assert_true(found_c1)
  assert_true(found_k1)
  ignore(@cutoff.recompute_all(prep.sheet))
  assert_eq(@cutoff.to_text(@cutoff.value_at(prep.sheet, 0, 2)), "300")
  assert_eq(@cutoff.to_text(@cutoff.value_at(prep.sheet, 2, 0)), "300")
  assert_eq(@cutoff.to_text(@cutoff.value_at(prep.sheet, 3, 0)), "300")
  assert_eq(@cutoff.to_text(@cutoff.value_at(prep.sheet, 10, 0)), "123")
}

///|
test "analyze reports lint, errors, slices and an explained edit" {
  let prep = load_workbook_bytes(make_test_workbook(), None)
  let opts = Options::{
    edits: [Edit::{ col: 0, row: 0, raw: "150", text: "150", }],
    slices: [(3, 0)],
    want_trace: true,
    out_dir: None,
    soft: false,
  }
  let a = analyze_prepared(opts, "memory.xlsx", prep)
  // E2 is a correct fill copy with `$A$1`; Cutoff's naive shift flags it, the
  // Excel-aware correction drops it. E3 really repeats B2 and is reported with
  // the original expected formula.
  let mut e2_reported = false
  let mut e3_msg = ""
  for f in a.lint {
    if f.col == 4 && f.row == 1 {
      e2_reported = true
    }
    if f.col == 4 && f.row == 2 {
      e3_msg = f.msg
    }
  }
  assert_false(e2_reported)
  assert_true(e3_msg.contains("=$A$1+B3"), msg=e3_msg)
  // Block mode keeps only the genuine break (E3), not the two-row columns.
  assert_eq(a.lint.length(), 1)
  assert_eq(a.lint[0].rule, "fill-break")
  assert_eq(a.errors.length(), 5)
  assert_eq(a.parse_errors, 1)
  match find_cell_result(a, 2, 0) {
    Some(c) => if c.value != "300" { fail("C1 should be 300, got \{c.value}") }
    None => fail("C1 missing")
  }
  match find_cell_result(a, 10, 0) {
    Some(c) =>
      if c.value != "123" {
        fail("K1 should stay text 123, got \{c.value}")
      }
    None => fail("K1 missing")
  }
  assert_eq(a.slices.length(), 1)
  assert_eq(a.slices[0].count, 3)
  match a.edit {
    Some(edit) => {
      assert_eq(edit.parse_msg, "")
      assert_true(edit.visited >= 9)
      assert_true(edit.trace.csv.contains("B1,input_changed,5,=A3-A3+5,no,B1"))
      assert_true(edit.trace.csv.contains("B2,cutoff,10,=B1*2,no,B1"))
    }
    None => fail("edit report missing")
  }
  let report = render_report(a, opts, [])
  assert_true(report.contains("## 1. 体检结果"))
  assert_true(report.contains("依赖切片"))
  let cells_csv = render_cells_csv(a)
  assert_true(cells_csv.contains("K1,literal,123,\"=\"\"123\"\"\",123"))
  let lint_csv = render_lint_csv(a)
  assert_true(lint_csv.has_prefix("cell,message,rule\n"))
  assert_true(lint_csv.contains(",fill-break"))
  let summary = render_summary_json(a)
  assert_true(summary.contains("\"status\": \"fail\""))
  assert_true(summary.contains("\"lint_findings\":"))
}

///|
test "shared formulas translate and array formulas are flagged unsupported" {
  let wb = @mbtexcel.new_workbook()
  let ws = wb.add_sheet("Sheet1")
  ws.set_cell_value("A1", @xlsx.CellValue::Numeric(10.0))
  ws.set_cell_value("A2", @xlsx.CellValue::Numeric(20.0))
  ws.set_cell_value("A3", @xlsx.CellValue::Numeric(30.0))
  ws.set_cell_formula_opts(
    "B1",
    "A1*2",
    opts=@xlsx.FormulaOpts::shared("B1:B3"),
    value="20",
  )
  ws.set_cell_formula_opts(
    "C1",
    "A1:A2*2",
    opts=@xlsx.FormulaOpts::array("C1:D1"),
    value="",
  )
  let prep = load_workbook_bytes(@mbtexcel.write(wb), None)
  assert_eq(prep.blocks[prep.selected].info.formulas, 3)
  assert_eq(prep.blocks[prep.selected].info.literals, 3)
  assert_eq(prep.blocks[prep.selected].info.unsupported.length(), 1)
  assert_true(
    prep.blocks[prep.selected].info.unsupported[0].contains("数组公式"),
  )
  assert_true(prep.blocks[prep.selected].info.unsupported[0].contains("C1:D1"))
  let opts = Options::{
    edits: [],
    slices: [],
    want_trace: false,
    out_dir: None,
    soft: false,
  }
  let a = analyze_prepared(opts, "memory.xlsx", prep)
  assert_eq(issue_count(a), 1)
  assert_eq(a.errors.length(), 0)
  match find_cell_result(a, 1, 0) {
    Some(c) => assert_eq(c.value, "20")
    None => fail("B1 missing")
  }
  match find_cell_result(a, 1, 1) {
    Some(c) => assert_eq(c.value, "40")
    None => fail("B2 missing")
  }
  match find_cell_result(a, 1, 2) {
    Some(c) => assert_eq(c.value, "60")
    None => fail("B3 missing")
  }
  // The array range is skipped (master and follower), not evaluated as a scalar.
  assert_true(find_cell_result(a, 2, 0) is None)
  assert_true(find_cell_result(a, 3, 0) is None)
  let report = render_report(a, opts, [])
  assert_true(report.contains("### 不支持的特性"))
  assert_true(report.contains("数组公式"))
  assert_true(render_summary_json(a).contains("\"unsupported_count\": 1"))
}

///|
test "cross-sheet references evaluate and unknown sheets stay diagnosed" {
  let wb = @mbtexcel.new_workbook()
  let ws = wb.add_sheet("Sheet1")
  let ws2 = wb.add_sheet("Sheet2")
  ws2.set_cell_value("A1", @xlsx.CellValue::Numeric(7.0))
  ws2.set_cell_formula("A2", "A1*2", value="14")
  ws.set_cell_formula("A1", "Sheet2!A1+Sheet2!A2", value="21")
  ws.set_cell_formula("A2", "IF(1=1,\"a!b\",\"x\")", value="a!b")
  ws.set_cell_formula("A3", "Missing!A1", value="0")
  let prep = load_workbook_bytes(@mbtexcel.write(wb), None)
  let opts = Options::{
    edits: [],
    slices: [],
    want_trace: false,
    out_dir: None,
    soft: false,
  }
  let a = analyze_prepared(opts, "memory.xlsx", prep)
  assert_eq(a.errors.length(), 1)
  assert_true(a.errors[0].detail.contains("不存在的工作表"))
  match find_cell_result(a, 0, 0) {
    Some(c) => assert_eq(c.value, "21")
    None => fail("A1 missing")
  }
  match find_cell_result(a, 0, 1) {
    Some(c) => assert_eq(c.value, "a!b")
    None => fail("A2 missing")
  }
  assert_true(cross_sheet_problem("=Sheet2!A1", ["Sheet1", "Sheet2"]) is None)
  match cross_sheet_problem("='My Sheet'!$A$1", ["Sheet1", "Sheet2"]) {
    Some(msg) => assert_true(msg.contains("不存在的工作表"))
    None => fail("quoted missing sheet not diagnosed")
  }
  match cross_sheet_problem("=[Book.xlsx]Sheet1!A1", ["Sheet1"]) {
    Some(msg) => assert_true(msg.contains("外部工作簿"))
    None => fail("external workbook not diagnosed")
  }
  assert_true(cross_sheet_problem("=\"Sheet2!A1\"", ["Sheet1"]) is None)
  assert_true(cross_sheet_problem("=#REF!", ["Sheet1"]) is None)
  assert_true(cross_sheet_problem("=IF(A1>0,1,0)", ["Sheet1"]) is None)
}

///|
test "multi-sheet workbooks resolve cross-sheet refs, names and cycles" {
  let wb = @mbtexcel.new_workbook()
  let input = wb.add_sheet("Input")
  let report = wb.add_sheet("Report")
  input.set_cell_value("A1", @xlsx.CellValue::Numeric(10.0))
  input.set_cell_value("A2", @xlsx.CellValue::Numeric(20.0))
  input.set_cell_formula("B1", "SUM(A1:A2)", value="30")
  wb.set_defined_name(@xlsx.DefinedName::new("Total", "Input!$B$1"))
  report.set_cell_formula("A1", "Input!B1*2", value="60")
  report.set_cell_formula(
    "A2",
    "INDEX(Input!A1:A2,MATCH(20,Input!A1:A2,0))",
    value="20",
  )
  report.set_cell_formula("A3", "SUM(Total)", value="30")
  report.set_cell_formula("B1", "Input!C1+1", value="0")
  input.set_cell_formula("C1", "Report!B1+1", value="0")
  let bytes = @mbtexcel.write(wb)
  let prep = load_workbook_bytes(bytes, Some("Report"))
  assert_eq(prep.blocks.length(), 2)
  let opts = Options::{
    edits: [],
    slices: [],
    want_trace: false,
    out_dir: None,
    soft: false,
  }
  let a = analyze_prepared(opts, "memory.xlsx", prep)
  match find_cell_result(a, 0, 0) {
    Some(c) => assert_eq(c.value, "60")
    None => fail("Report A1 missing")
  }
  match find_cell_result(a, 0, 1) {
    Some(c) => assert_eq(c.value, "20")
    None => fail("Report A2 missing")
  }
  match find_cell_result(a, 0, 2) {
    Some(c) => assert_eq(c.value, "30")
    None => fail("Report A3 missing")
  }
  // The cycle spans two sheets: Report!B1 -> Input!C1 -> Report!B1.
  let mut found_cycle = false
  for e in a.errors {
    if e.col == 1 && e.row == 0 && e.kind == "cycle" {
      found_cycle = true
      assert_true(e.detail.contains("Input!C1"), msg=e.detail)
    }
  }
  assert_true(found_cycle, msg="cross-sheet cycle missing")
  assert_true(a.load.names[0].status == "已载入")
  // --all-sheets aggregates both sheets and adds a sheet column to CSVs.
  let all_opts = CheckOptions::default().with_all_sheets().with_soft()
  let all = check_bytes(bytes, "memory.xlsx", all_opts)
  assert_true(all.summary.contains("\"mode\": \"all-sheets\""))
  assert_true(all.summary.contains("\"sheet\": \"Input\""))
  assert_true(all.summary.contains("\"sheet\": \"Report\""))
  assert_true(all.cells_csv.has_prefix("sheet,cell,kind,"))
  assert_true(all.cells_csv.contains("Report,A1,"))
  assert_true(all.report.contains("工作表汇总"))
  assert_true(all.report.contains("工作表：Report"))
  assert_true(all.report.contains("工作表：Input"))
}

///|
test "realistic budget template passes with shared formulas, name, date and merge" {
  let fixture_path = if @xfs.path_exists("fixtures/budget-template.xlsx") {
    "fixtures/budget-template.xlsx"
  } else {
    "tools/xlsx-check/fixtures/budget-template.xlsx"
  }
  let bytes = @xfs.read_file(fixture_path)
  let prep = load_workbook_bytes(bytes, None)
  let opts = Options::{
    edits: [],
    slices: [(4, 6)],
    want_trace: false,
    out_dir: None,
    soft: false,
  }
  let a = analyze_prepared(opts, "fixtures/budget-template.xlsx", prep)
  assert_eq(a.load.sheet, "预算表")
  assert_eq(a.load.merged_cells, 1)
  assert_eq(a.load.names.length(), 1)
  assert_eq(a.load.names[0].status, "已载入")
  assert_eq(a.load.unsupported.length(), 0)
  assert_eq(a.lint.length(), 0)
  assert_eq(a.errors.length(), 0)
  assert_eq(issue_count(a), 0)
  assert_eq(a.slices.length(), 1)
  assert_eq(a.slices[0].count, 16)
  match find_cell_result(a, 4, 2) {
    Some(c) => assert_eq(c.value, "375000")
    None => fail("E3 missing")
  }
  match find_cell_result(a, 4, 6) {
    Some(c) => assert_eq(c.value, "803500")
    None => fail("E7 missing")
  }
  match find_cell_result(a, 5, 6) {
    Some(c) => assert_eq(c.value, "1")
    None => fail("F7 missing")
  }
  match find_cell_result(a, 3, 8) {
    Some(c) => assert_eq(c.value, "883850")
    None => fail("D9 missing")
  }
  match find_cell_result(a, 1, 8) {
    Some(c) => assert_eq(c.display, "01-15-26")
    None => fail("B9 missing")
  }
  let report = render_report(a, opts, [])
  assert_true(report.contains("**通过**"))
  assert_true(report.contains("未发现 lint 问题"))
}

///|
test "multi-sheet fixture passes with cross-sheet INDEX/MATCH values" {
  let fixture_path = if @xfs.path_exists("fixtures/multisheet-template.xlsx") {
    "fixtures/multisheet-template.xlsx"
  } else {
    "tools/xlsx-check/fixtures/multisheet-template.xlsx"
  }
  let bytes = @xfs.read_file(fixture_path)
  let prep = load_workbook_bytes(bytes, Some("Summary"))
  let opts = Options::{
    edits: [],
    slices: [],
    want_trace: false,
    out_dir: None,
    soft: false,
  }
  let a = analyze_prepared(opts, "fixtures/multisheet-template.xlsx", prep)
  assert_eq(issue_count(a), 0)
  let expected : Array[(Int32, Int32, String)] = [
    (0, 0, "120"),
    (1, 0, "60"),
    (2, 0, "20"),
    (3, 0, "safe"),
    (4, 0, "30"),
    (5, 0, "60"),
    (6, 0, "2"),
    (7, 0, "20"),
  ]
  for item in expected {
    match find_cell_result(a, item.0, item.1) {
      Some(c) => assert_eq(c.value, item.2)
      None => fail("Summary cell missing: \{item.0}, \{item.1}")
    }
  }
  let all_opts = CheckOptions::default().with_all_sheets().with_soft()
  let all = check_bytes(bytes, "fixtures/multisheet-template.xlsx", all_opts)
  assert_eq(all.status.name(), "pass")
  assert_eq(all.issues, 0)
  assert_true(all.summary.contains("\"sheet_count\": 3"))
  assert_true(all.summary.contains("\"sheet\": \"Inputs\""))
  assert_true(all.summary.contains("\"sheet\": \"Summary\""))
  assert_true(all.summary.contains("\"sheet\": \"Notes\""))
  assert_true(
    all.report.contains("# xlsx 模板体检报告（全部 3 个工作表）"),
  )
  assert_true(all.report.contains("工作表汇总"))
  assert_true(all.report.contains("工作表：Summary"))
}

///|
test "CheckOptions default/builders, Status enum and check_issues" {
  reject_oversized_len(MAX_XLSX_BYTES)
  let too_big = try {
    reject_oversized_len(MAX_XLSX_BYTES + 1)
    false
  } catch {
    Failure(_) => true
  }
  assert_true(too_big)
  let base = CheckOptions::default()
  assert_eq(base.sheet, None)
  assert_false(base.all_sheets)
  assert_eq(base.edits.length(), 0)
  assert_eq(base.slices.length(), 0)
  assert_false(base.want_trace)
  assert_false(base.has_out)
  assert_false(base.soft)
  let opts = base
    .with_sheet("Sheet1")
    .with_all_sheets()
    .with_edits(["A1=150"])
    .with_slices(["D1"])
    .with_trace()
    .with_out()
    .with_soft()
  assert_eq(opts.sheet, Some("Sheet1"))
  assert_true(opts.all_sheets)
  assert_eq(opts.edits, ["A1=150"])
  assert_eq(opts.slices, ["D1"])
  assert_true(opts.want_trace)
  assert_true(opts.has_out)
  assert_true(opts.soft)
  // Builders return a new value; the original is untouched.
  assert_eq(base.edits.length(), 0)
  assert_false(base.all_sheets)
  assert_eq(Status::Pass.name(), "pass")
  assert_eq(Status::Fail.name(), "fail")
  let wb = @mbtexcel.new_workbook()
  let ws = wb.add_sheet("Sheet1")
  ws.set_cell_value("A1", @xlsx.CellValue::Numeric(5.0))
  ws.set_cell_formula("B1", "A1*2", value="10")
  let clean_bytes = @mbtexcel.write(wb)
  let clean = check_bytes(clean_bytes, "clean.xlsx", CheckOptions::default())
  assert_eq(clean.issues, 0)
  assert_eq(clean.status.name(), "pass")
  assert_eq(
    check_issues(clean_bytes, "clean.xlsx", CheckOptions::default()).length(),
    0,
  )
  let bytes = make_test_workbook()
  let full = check_bytes(
    bytes,
    "memory.xlsx",
    CheckOptions::default().with_soft(),
  )
  assert_true(full.issues > 0)
  assert_eq(full.status.name(), "fail")
  assert_true(
    full.report.contains("（已指定 `--soft`，仍以 0 退出）"),
  )
  let plain = check_bytes(bytes, "memory.xlsx", CheckOptions::default())
  assert_eq(plain.issues, full.issues)
  assert_false(plain.report.contains("已指定 `--soft`"))
  let issues = check_issues(bytes, "memory.xlsx", CheckOptions::default())
  assert_eq(issues.length(), full.issues.to_int())
  // Issue and IssueKind implement Show for consumers' println/interpolation.
  assert_eq("\{issues[0].kind}", "lint")
  assert_true("\{issues[0]}".contains("E3"))
  // LintOptions keeps block mode default and offers pair/ignore explicitly.
  let lint_base = LintOptions::default()
  assert_eq(lint_base.mode, "block")
  assert_eq(lint_base.ignored_rules.length(), 0)
  let lint_pair = lint_base.with_mode("pair")
  assert_eq(lint_pair.mode, "pair")
  assert_eq(lint_base.mode, "block")
  let pair = check_bytes_with_lint(
    bytes,
    "memory.xlsx",
    CheckOptions::default(),
    lint_pair,
  )
  assert_true(pair.issues > full.issues)
  let ignored = check_bytes_with_lint(
    bytes,
    "memory.xlsx",
    CheckOptions::default(),
    LintOptions::default().with_ignore(["fill-break"]),
  )
  assert_true(ignored.summary.contains("\"lint_findings\": 0"))
  assert_eq(
    check_issues_with_lint(
      bytes,
      "memory.xlsx",
      CheckOptions::default(),
      LintOptions::default().with_ignore(["fill-break"]),
    )
    .filter(i => i.kind is Lint)
    .length(),
    0,
  )
  let bad_mode = try {
    ignore(
      check_bytes_with_lint(
        bytes,
        "memory.xlsx",
        CheckOptions::default(),
        LintOptions::default().with_mode("nope"),
      ),
    )
    false
  } catch {
    Failure(_) => true
  }
  assert_true(bad_mode)
  let kind_names : Array[String] = []
  let cells : Array[String] = []
  for issue in issues {
    kind_names.push(issue.kind.name())
    cells.push(issue.cell)
  }
  assert_true(kind_names.contains("lint"))
  assert_true(kind_names.contains("parse_error"))
  assert_true(kind_names.contains("error"))
  assert_true(cells.contains("E3"))
  assert_true(cells.contains("I1"))
  assert_true(cells.contains("G1"))
  let multi_path = if @xfs.path_exists("fixtures/multisheet-template.xlsx") {
    "fixtures/multisheet-template.xlsx"
  } else {
    "tools/xlsx-check/fixtures/multisheet-template.xlsx"
  }
  let multi = @xfs.read_file(multi_path)
  let all_issues = check_issues(
    multi,
    "multisheet-template.xlsx",
    CheckOptions::default().with_all_sheets(),
  )
  assert_eq(all_issues.length(), 0)
}
