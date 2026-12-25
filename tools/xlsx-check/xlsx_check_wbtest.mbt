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
  let info = prep.info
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
    input: "memory.xlsx",
    sheet: None,
    edits: [Edit::{ col: 0, row: 0, raw: "150", text: "150", }],
    slices: [(3, 0)],
    want_trace: true,
    out_dir: None,
    soft: false,
    help: false,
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
  let summary = render_summary_json(a)
  assert_true(summary.contains("\"status\": \"fail\""))
  assert_true(summary.contains("\"lint_findings\":"))
}

///|
test "parse_options accepts flags and rejects unknown options" {
  let args : Array[String] = [
    "template.xlsx", "--sheet=Sheet2", "--edit", "B1==$A$1*2", "--slice", "$D$1",
    "--trace", "--soft", "--out", "out-dir",
  ]
  let opts = parse_options(args[:])
  assert_eq(opts.input, "template.xlsx")
  assert_eq(opts.sheet, Some("Sheet2"))
  assert_eq(opts.edits.length(), 1)
  assert_eq(opts.edits[0].raw, "=$A$1*2")
  assert_eq(opts.edits[0].text, "=A1*2")
  assert_eq(opts.slices.length(), 1)
  assert_eq(opts.slices[0], (3, 0))
  assert_true(opts.want_trace)
  assert_true(opts.soft)
  assert_eq(opts.out_dir, Some("out-dir"))
  let failed = try {
    let bad_args : Array[String] = ["template.xlsx", "--nope"]
    ignore(parse_options(bad_args[:]))
    false
  } catch {
    Failure(_) => true
  }
  assert_true(failed)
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
  assert_eq(prep.info.formulas, 3)
  assert_eq(prep.info.literals, 3)
  assert_eq(prep.info.unsupported.length(), 1)
  assert_true(prep.info.unsupported[0].contains("数组公式"))
  assert_true(prep.info.unsupported[0].contains("C1:D1"))
  let opts = Options::{
    input: "memory.xlsx",
    sheet: None,
    edits: [],
    slices: [],
    want_trace: false,
    out_dir: None,
    soft: false,
    help: false,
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
test "cross-sheet references get a clear diagnostic and not string literals" {
  let wb = @mbtexcel.new_workbook()
  let ws = wb.add_sheet("Sheet1")
  ignore(wb.add_sheet("Sheet2"))
  ws.set_cell_formula("A1", "Sheet2!A1", value="0")
  ws.set_cell_formula("A2", "IF(1=1,\"a!b\",\"x\")", value="a!b")
  let prep = load_workbook_bytes(@mbtexcel.write(wb), None)
  let opts = Options::{
    input: "memory.xlsx",
    sheet: None,
    edits: [],
    slices: [],
    want_trace: false,
    out_dir: None,
    soft: false,
    help: false,
  }
  let a = analyze_prepared(opts, "memory.xlsx", prep)
  assert_eq(a.errors.length(), 1)
  assert_true(a.errors[0].detail.contains("跨表"))
  match find_cell_result(a, 0, 1) {
    Some(c) => assert_eq(c.value, "a!b")
    None => fail("A2 missing")
  }
  assert_true(has_cross_sheet_ref("=Sheet2!A1"))
  assert_true(has_cross_sheet_ref("='My Sheet'!$A$1"))
  assert_true(has_cross_sheet_ref("=[Book.xlsx]Sheet1!A1"))
  assert_false(has_cross_sheet_ref("=\"Sheet2!A1\""))
  assert_false(has_cross_sheet_ref("=#REF!"))
  assert_false(has_cross_sheet_ref("=IF(A1>0,1,0)"))
}

///|
test "Windows-style output paths normalize and write reports" {
  assert_eq(slash_path("a\\b\\c"), "a/b/c")
  assert_eq(out_path_steps("D:\\work\\out"), ["D:/work", "D:/work/out"])
  assert_eq(out_path_steps("out\\nested"), ["out", "out/nested"])
  assert_eq(out_path_steps("/tmp/xlsx-out"), ["/tmp", "/tmp/xlsx-out"])
  let prep = load_workbook_bytes(make_test_workbook(), None)
  let opts = Options::{
    input: "memory.xlsx",
    sheet: None,
    edits: [],
    slices: [],
    want_trace: false,
    out_dir: None,
    soft: false,
    help: false,
  }
  let a = analyze_prepared(opts, "memory.xlsx", prep)
  let out = "_build\\xlsx-check-test-out\\nested"
  let files = write_outputs(a, opts, out)
  assert_true(files.contains("report.md"))
  assert_true(files.contains("summary.json"))
  assert_true(@xfs.path_exists("_build/xlsx-check-test-out/nested/report.md"))
  assert_true(
    @xfs.path_exists("_build/xlsx-check-test-out/nested/summary.json"),
  )
  assert_true(
    @xfs.read_file_to_string("_build/xlsx-check-test-out/nested/summary.json").contains(
      "\"status\": \"fail\"",
    ),
  )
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
    input: fixture_path,
    sheet: None,
    edits: [],
    slices: [(4, 6)],
    want_trace: false,
    out_dir: None,
    soft: false,
    help: false,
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
