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
