// The decisions behind criteria and omitted arguments, pinned so that changing
// them is a visible edit rather than a drift.
//
// Every case here was checked against Excel's documented behaviour (the reading
// and its sources are in docs/interop.md). Numeric text in a numeric criterion
// used to be the deliberate exception; 0.3.1 removed even that, so the case is
// pinned at Excel's answer like the others.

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
test "a numeric criterion reads numeric text as a number" {
  // Both spellings of the same text: a literal string and `TRIM`'s result. The
  // second is the exact formula `docs/interop.md` uses as its minimal repro, so
  // the report's number has a test under it rather than a memory.
  let sheet = criterion_sheet(["1", "=\"2\"", "=TRIM(\"2\")"])
  // Excel reads the text "2" as the number 2 here and answers 3; the criterion
  // language coerces even though expressions do not (`=A1+1` on text is still a
  // type error). The next test is the half that stays text.
  want_c_num(sheet, "=COUNTIF(A1:C1,\">0\")", 3.0)
}

///|
test "a numeric criterion ignores text that is not a number" {
  let sheet = criterion_sheet(["1", "=\"\"", "\"a\""])
  // The other half: an empty string and a word are not numbers, so a numeric
  // criterion ignores them — including the empty string, which is where this
  // engine and Excel agree against mooncalc.
  want_c_num(sheet, "=COUNTIF(A1:C1,\">0\")", 1.0)
  want_c_num(sheet, "=COUNTIF(A1:C1,\"<>0\")", 3.0)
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
