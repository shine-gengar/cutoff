// The functions added in functions.mbt, exercised through the path the console
// uses: text -> parse -> install -> recompute -> value_at. Nothing here calls
// `eval_ast` directly, so a function that parses but is never evaluated — or one
// the engine fails to re-evaluate after an edit — fails here as well.
//
// The cases are chosen for the places a spreadsheet user will actually trip
// over: defaults, clamping, negative counts, the sign of MOD, `""` versus 0 in a
// criterion, and an error in the range.

///|
/// A small sheet plus a spare cell for the formula under test, so the data the
/// formula reads keeps its value between assertions.
fn fixture() -> Sheet {
  let sheet = new_sheet(8, 8)
  ignore(set_cell(sheet, 0, 0, "1"))
  ignore(set_cell(sheet, 0, 1, "2"))
  ignore(set_cell(sheet, 0, 2, "3"))
  ignore(set_cell(sheet, 0, 3, "x"))
  ignore(set_cell(sheet, 0, 4, "  a  b  "))
  sheet
}

///|
fn probe_cell(sheet : Sheet, text : String) -> Value {
  ignore(set_cell(sheet, 6, 6, text))
  value_at(sheet, 6, 6)
}

///|
fn want_num(sheet : Sheet, text : String, want : Double) -> Unit raise {
  let got = probe_cell(sheet, text)
  assert_true(
    value_eq(got, VNum(want)),
    msg="\{text} gave \{to_text(got)}, wanted \{fmt_num(want)}",
  )
}

///|
fn want_str(sheet : Sheet, text : String, want : String) -> Unit raise {
  let got = probe_cell(sheet, text)
  assert_true(
    value_eq(got, VStr(want)),
    msg="\{text} gave \{value_json(got)}, wanted [\{want}]",
  )
}

///|
fn want_err(sheet : Sheet, text : String, want : ErrKind) -> Unit raise {
  let got = probe_cell(sheet, text)
  assert_true(
    value_eq(got, VErr(want)),
    msg="\{text} gave \{to_text(got)}, wanted \{err_code(want)}",
  )
}

///|
test "text functions slice and clamp" {
  let sheet = fixture()
  // A5 is "  a  b  ": eight units, leading and internal spaces included.
  want_num(sheet, "=LEN(A5)", 8.0)
  want_str(sheet, "=LEFT(A5,2)", "  ")
  want_str(sheet, "=RIGHT(A5,2)", "  ")
  want_str(sheet, "=TRIM(A5)", "a b")
  want_str(sheet, "=MID(A5,3,1)", "a")
  // The default count is one, as in Excel.
  want_str(sheet, "=LEFT(\"hello\")", "h")
  want_str(sheet, "=RIGHT(\"hello\")", "o")
  // Counts past the end clamp instead of failing.
  want_str(sheet, "=LEFT(\"hello\",99)", "hello")
  want_str(sheet, "=MID(\"hello\",9,2)", "")
  want_str(sheet, "=MID(\"hello\",2,3)", "ell")
  want_str(sheet, "=UPPER(A4)", "X")
  want_str(sheet, "=LOWER(\"AbC\")", "abc")
  // Numbers are rendered by the same formatter the cell display uses.
  want_str(sheet, "=LEFT(1234,2)", "12")
}

///|
test "text functions reject nonsense instead of guessing" {
  let sheet = fixture()
  want_err(sheet, "=LEFT(\"hello\",-1)", EValue)
  want_err(sheet, "=MID(\"hello\",0,2)", EValue)
  want_err(sheet, "=MID(\"hello\",2,-1)", EValue)
  // A non-numeric count is a type error, not a silent zero.
  want_err(sheet, "=LEFT(\"hello\",\"two\")", EType)
  // Arity is checked: no function below accepts an extra argument.
  want_err(sheet, "=UPPER(\"a\",2)", EValue)
  want_err(sheet, "=LEFT(\"hello\",1,2)", EValue)
  want_err(sheet, "=MID(\"hello\",1)", EValue)
  want_err(sheet, "=MOD(1)", EValue)
  want_err(sheet, "=IFERROR(1)", EValue)
}

///|
test "MOD follows the divisor's sign" {
  let sheet = fixture()
  want_num(sheet, "=MOD(7,3)", 1.0)
  // `-3 % 2` is -1 in most languages; MOD is 1, because floor(-1.5) is -2.
  want_num(sheet, "=MOD(-3,2)", 1.0)
  want_num(sheet, "=MOD(3,-2)", -1.0)
  want_num(sheet, "=MOD(7.5,2)", 1.5)
  want_err(sheet, "=MOD(3,0)", EDiv0)
}

///|
test "PRODUCT multiplies and skips what SUM skips" {
  let sheet = fixture()
  want_num(sheet, "=PRODUCT(2,3,4)", 24.0)
  want_num(sheet, "=PRODUCT(A1:A3)", 6.0)
  // Text cells contribute nothing; the numbers still multiply.
  want_num(sheet, "=PRODUCT(A1:A4)", 6.0)
  // No numeric argument at all is 0, matching Excel rather than an empty product.
  want_num(sheet, "=PRODUCT()", 0.0)
  want_num(sheet, "=PRODUCT(A4)", 0.0)
}

///|
test "IFERROR only evaluates the fallback when it has to" {
  let sheet = fixture()
  want_str(sheet, "=IFERROR(1/0,\"zero\")", "zero")
  want_num(sheet, "=IFERROR(5,\"zero\")", 5.0)
  // The fallback is lazy: if it were evaluated eagerly this would be #DIV/0!.
  want_num(sheet, "=IFERROR(1,1/0)", 1.0)
  // An error from a cell is caught the same way.
  ignore(set_cell(sheet, 7, 7, "=1/0"))
  want_str(sheet, "=IFERROR(H8,\"boom\")", "boom")
}

///|
test "SUMIF and COUNTIF match numbers, text and operators" {
  let sheet = fixture()
  want_num(sheet, "=SUMIF(A1:A3,\">1\")", 5.0)
  want_num(sheet, "=SUMIF(A1:A4,\">=2\")", 5.0)
  want_num(sheet, "=COUNTIF(A1:A3,\">1\")", 2.0)
  want_num(sheet, "=COUNTIF(A1:A4,\"x\")", 1.0)
  want_num(sheet, "=COUNTIF(A1:A4,2)", 1.0)
  // A number criterion does not match text and a text criterion does not match
  // A criterion that parses as a number *is* a number: `"1"` matches the number
  // 1. Text that merely looks like a number is not counted, which is the one
  // asymmetry worth knowing about.
  want_num(sheet, "=COUNTIF(A1:A4,\"1\")", 1.0)
  ignore(set_cell(sheet, 0, 5, "=CONCAT(\"1\")"))
  want_num(sheet, "=COUNTIF(A1:A6,\"1\")", 1.0)
  want_num(sheet, "=COUNTIF(A1:A4,\"<>1\")", 3.0)
  want_num(sheet, "=SUMIF(A1:A4,\"<>1\")", 5.0)
  // `<>` with nothing after it counts the non-blank cells: text compares against
  // "" and numbers are simply "not equal" to a text criterion.
  want_num(sheet, "=COUNTIF(A1:A4,\"<>\")", 4.0)
  // `""` counts blanks, which is not the same as the number 0.
  want_num(sheet, "=COUNTIF(A1:A8,\"\")", 2.0)
  want_num(sheet, "=COUNTIF(A1:A8,0)", 0.0)
  // An error cell is not a candidate for any criterion, so a broken cell does
  // not turn a total into an error (Excel's behaviour; found by the
  // cross-engine comparison).
  ignore(set_cell(sheet, 0, 7, "=1/0"))
  want_num(sheet, "=SUMIF(A1:A8,\">1\")", 5.0)
  want_num(sheet, "=COUNTIF(A1:A8,\">1\")", 2.0)
}

///|
test "COUNT and COUNTA ignore errors, the other aggregates do not" {
  // Excel's rule, and the one the cross-engine comparison found: an error cell
  // inside a counted range does not turn the count into an error, while SUM,
  // AVERAGE, MIN, MAX and PRODUCT still propagate it.
  let sheet = new_sheet(6, 3)
  ignore(set_cell(sheet, 0, 0, "1"))
  ignore(set_cell(sheet, 0, 1, "=1/0"))
  ignore(set_cell(sheet, 0, 2, "x"))
  ignore(set_cell(sheet, 2, 0, "=COUNT(A1:A3)"))
  assert_true(value_eq(value_at(sheet, 2, 0), VNum(1.0)))
  ignore(set_cell(sheet, 2, 0, "=COUNTA(A1:A3)"))
  assert_true(value_eq(value_at(sheet, 2, 0), VNum(3.0)))
  ignore(set_cell(sheet, 2, 0, "=SUM(A1:A3)"))
  assert_true(value_eq(value_at(sheet, 2, 0), VErr(EDiv0)))
  ignore(set_cell(sheet, 2, 0, "=AVERAGE(A1:A3)"))
  assert_true(value_eq(value_at(sheet, 2, 0), VErr(EDiv0)))
  // `<>` counts cells of other types: text is not equal to 0, and the error
  // cell is skipped rather than propagated.
  ignore(set_cell(sheet, 2, 0, "=COUNTIF(A1:A3,\"<>0\")"))
  assert_true(value_eq(value_at(sheet, 2, 0), VNum(2.0)))
}

///|
test "a criteria formula is wired into the dependency graph" {
  let sheet = new_sheet(8, 8)
  ignore(set_cell(sheet, 0, 0, "1"))
  ignore(set_cell(sheet, 0, 1, "2"))
  ignore(set_cell(sheet, 0, 2, "3"))
  ignore(set_cell(sheet, 6, 0, "=SUMIF(A1:A3,\">1\")"))
  assert_true(value_eq(value_at(sheet, 6, 0), VNum(5.0)))
  // Inside the rectangle: the total has to follow.
  let inside = set_cell(sheet, 0, 1, "10")
  assert_true(value_eq(value_at(sheet, 6, 0), VNum(13.0)))
  assert_true(inside.visited >= 2)
  // Outside it: nothing but the edited cell.
  let outside = set_cell(sheet, 4, 4, "1")
  assert_eq(outside.visited, 1)
  assert_true(value_eq(value_at(sheet, 6, 0), VNum(13.0)))
}
