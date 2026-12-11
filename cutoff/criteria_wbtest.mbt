// The decisions behind criteria and omitted arguments, pinned so that changing
// them is a visible edit rather than a drift.
//
// Every case here was checked against Excel's documented behaviour (the reading
// and its sources are in docs/interop.md). One case is deliberately *not* what
// Excel does — numeric text in a numeric criterion — and it is pinned too, so
// that the difference cannot disappear by accident and cannot be mistaken for a
// bug nobody noticed.

///|
fn criterion_sheet(values : Array[String]) -> Sheet {
  let sheet = new_sheet(6, 4)
  let mut i = 0
  for text in values {
    ignore(set_cell(sheet, i % 6, i / 6, text))
    i = i + 1
  }
  sheet
}

///|
fn criterion_probe(sheet : Sheet, text : String) -> Value {
  ignore(set_cell(sheet, 5, 3, text))
  value_at(sheet, 5, 3)
}

///|
fn want_c_num(sheet : Sheet, text : String, want : Double) -> Unit raise {
  let got = criterion_probe(sheet, text)
  assert_true(
    value_eq(got, VNum(want)),
    msg="\{text} gave \{to_text(got)}, wanted \{fmt_num(want)}",
  )
}

///|
fn want_c_str(sheet : Sheet, text : String, want : String) -> Unit raise {
  let got = criterion_probe(sheet, text)
  assert_true(
    value_eq(got, VStr(want)),
    msg="\{text} gave \{to_text(got)}, wanted [\{want}]",
  )
}

///|
fn want_c_bool(sheet : Sheet, text : String, want : Bool) -> Unit raise {
  let got = criterion_probe(sheet, text)
  assert_true(
    value_eq(got, VBool(want)),
    msg="\{text} gave \{to_text(got)}, wanted \{want}",
  )
}

///|
test "a numeric criterion counts numbers and ignores text" {
  // A1 is the number 1, B1 is the empty string a formula produced, C1 is text.
  let sheet = criterion_sheet(["1", "=\"\"", "\"a\""])
  // `>0` ignores text in Excel, the empty string included: it is not a number,
  // and a numeric criterion only matches numbers.
  want_c_num(sheet, "=COUNTIF(A1:C1,\">0\")", 1.0)
  // `<>0` is the other half: it counts every non-empty cell that is not 0, and
  // text is not 0. Three of the three cells.
  want_c_num(sheet, "=COUNTIF(A1:C1,\"<>0\")", 3.0)
}

///|
test "a numeric criterion does not coerce numeric text: our one deliberate gap" {
  let sheet = criterion_sheet(["1", "=\"2\""])
  // Excel reads the text "2" as the number 2 here and answers 2. This engine
  // does not coerce, so it answers 1 — the same refusal as `=A1+1` on text, and
  // the reason `docs/interop.md` puts this cell on mooncalc's side.
  want_c_num(sheet, "=COUNTIF(A1:B1,\">0\")", 1.0)
}

///|
test "an aggregate with no arguments answers zero" {
  // Excel refuses `=MIN()` at entry, so there is no Excel answer to match. A
  // defined answer (0) beats an error whose only justification is that another
  // engine raises it; `docs/interop.md` records the reading.
  let sheet = criterion_sheet([])
  want_c_num(sheet, "=MIN()", 0.0)
  want_c_num(sheet, "=SUM()", 0.0)
  // An empty range is different and stays 0: that one Excel does answer.
  want_c_num(sheet, "=MIN(A1:A2)", 0.0)
}

///|
test "an omitted argument is zero, except where the slot is text" {
  let sheet = criterion_sheet([])
  want_c_str(sheet, "=LEFT(,1)", "")
  want_c_num(sheet, "=SUM(,1)", 1.0)
  want_c_num(sheet, "=IF(,1,2)", 2.0)
  want_c_bool(sheet, "=AND(,TRUE)", false)
}
