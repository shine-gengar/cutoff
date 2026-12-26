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
fn want_bool(sheet : Sheet, text : String, want : Bool) -> Unit raise {
  let got = probe_cell(sheet, text)
  assert_true(
    value_eq(got, VBool(want)),
    msg="\{text} gave \{to_text(got)}, wanted \{want}",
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
  want_num(sheet, "=ABS(-5)", 5.0)
  want_num(sheet, "=ABS(A1)", 1.0)
  want_err(sheet, "=ABS(\"x\")", EType)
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
  // A criterion that parses as a number *is* a number: `"1"` matches the number
  // 1, and — like Excel — a cell holding the text "1" matches it too. Text that
  // does not parse as a number never matches a numeric criterion.
  want_num(sheet, "=COUNTIF(A1:A4,\"1\")", 1.0)
  ignore(set_cell(sheet, 0, 5, "=CONCAT(\"1\")"))
  want_num(sheet, "=COUNTIF(A1:A6,\"1\")", 2.0)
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

///|
test "an omitted argument reads as zero, inside a call only" {
  let sheet = fixture()
  // Excel's rule: an empty slot between commas is the number 0.
  want_num(sheet, "=IF(1>0,,2)", 0.0)
  want_num(sheet, "=IF(1>2,,2)", 2.0)
  want_num(sheet, "=IF(1>0,5,)", 5.0)
  want_num(sheet, "=SUM(1,,2)", 3.0)
  want_num(sheet, "=SUM(,)", 0.0)
  // Two empty slots in one call is still a call with two arguments.
  want_num(sheet, "=IF(1>2,,)", 0.0)
  // A dangling operator is not an empty slot: it stays a syntax error.
  want_err(sheet, "=1+", EParse)
  want_err(sheet, "=SUM(1 2)", EParse)
  // The parser keeps the slot instead of inventing a literal, so the formula
  // text round-trips with the hole still in it.
  let kept = match parse_formula("=IF(1>0,,2)") {
    Ok(ACall(_, args)) => args.length() == 3 && args[1] is AOmitted
    _ => false
  }
  assert_true(
    kept,
    msg="the second argument of =IF(1>0,,2) is not kept as omitted",
  )
  let text = match parse_formula("=IF(1>0,,2)") {
    Ok(ast) => ast_text(ast)
    Err(_) => "#PARSE!"
  }
  assert_eq(text, "IF((1>0),,2)")
}

///|
test "SUMIF adds the matching cells of a sum_range" {
  let sheet = new_sheet(8, 8)
  // A is the criterion column, B the numbers, C the same shape with a text hole,
  // D the same shape with a broken cell in the second row.
  ignore(set_cell(sheet, 0, 0, "1"))
  ignore(set_cell(sheet, 0, 1, "2"))
  ignore(set_cell(sheet, 0, 2, "3"))
  ignore(set_cell(sheet, 0, 3, "x"))
  ignore(set_cell(sheet, 1, 0, "10"))
  ignore(set_cell(sheet, 1, 1, "20"))
  ignore(set_cell(sheet, 1, 2, "30"))
  ignore(set_cell(sheet, 1, 3, "40"))
  ignore(set_cell(sheet, 2, 0, "10"))
  ignore(set_cell(sheet, 2, 1, "y"))
  ignore(set_cell(sheet, 2, 2, "30"))
  ignore(set_cell(sheet, 2, 3, "40"))
  ignore(set_cell(sheet, 3, 0, "10"))
  ignore(set_cell(sheet, 3, 1, "=1/0"))
  ignore(set_cell(sheet, 3, 2, "30"))
  ignore(set_cell(sheet, 3, 3, "40"))
  // Rows 2 and 3 of A match ">1", so rows 2 and 3 of B are added.
  want_num(sheet, "=SUMIF(A1:A4,\">1\",B1:B4)", 50.0)
  // The two-argument form still adds what it matched in the criterion range.
  want_num(sheet, "=SUMIF(A1:A4,\">1\")", 5.0)
  // Text in a matched sum cell adds nothing; a broken one is the result.
  want_num(sheet, "=SUMIF(A1:A4,\">1\",C1:C4)", 30.0)
  want_err(sheet, "=SUMIF(A1:A4,\">1\",D1:D4)", EDiv0)
  // A positional pair has to line up. Excel stretches a single cell across the
  // rectangle; this engine says the call is ambiguous instead of guessing.
  want_err(sheet, "=SUMIF(A1:A4,\">1\",B1)", EValue)
  // COUNTIF has no third argument.
  want_err(sheet, "=COUNTIF(A1:A4,\">1\",B1:B4)", EValue)
  // The criterion still decides who is counted, not the sum range.
  want_num(sheet, "=COUNTIF(A1:A4,\">1\")", 2.0)
}

///|
test "a text literal is a type error in a numeric aggregate" {
  let sheet = fixture()
  // The formula says "sum this word", so it is refused instead of being read as
  // zero. Excel reads `"a"` as #VALUE! for the same reason; it differs only on
  // numeric-looking text, which this engine refuses to coerce too.
  want_err(sheet, "=SUM(\"a\")", EType)
  want_err(sheet, "=MAX(\"a\")", EType)
  want_err(sheet, "=MIN(\"a\")", EType)
  want_err(sheet, "=AVERAGE(\"a\")", EType)
  want_err(sheet, "=PRODUCT(\"a\",2)", EType)
  want_err(sheet, "=SUM(\"5\")", EType)
  // Text that arrives from a cell is skipped instead: that is what a range
  // means, and Excel does the same.
  want_num(sheet, "=SUM(A4)", 0.0)
  want_num(sheet, "=MAX(A4)", 0.0)
  // COUNT and COUNTA count values rather than adding them, so a literal is a
  // value: not a number, but not empty either.
  want_num(sheet, "=COUNT(\"a\")", 0.0)
  want_num(sheet, "=COUNTA(\"a\")", 1.0)
}

///|
/// `#TYPE!` for text stays where the value *is* the argument: `IF`'s condition
/// and `NOT`'s one argument. `AND` / `OR` are variadic, and Excel reads a
/// variadic argument list as claims it may skip: text and empty cells that
/// arrive from a reference are ignored, and when nothing logical is left the
/// answer is `#VALUE!`. A literal is still a claim, so `=AND("a")` is a type
/// error — the same split `SUM` makes for text, and the rule 0.2.1 landed after
/// corpus C found three cells where we answered `FALSE` and Excel did not.
test "text is not a boolean, but AND and OR skip it in a reference" {
  let sheet = fixture()
  // A4 is the text "x", B1 is an empty cell.
  want_err(sheet, "=IF(A4,1,2)", EType)
  want_err(sheet, "=IF(\"a\",1,2)", EType)
  want_err(sheet, "=NOT(A4)", EType)
  // A literal text argument is the claim itself, not something to skip.
  want_err(sheet, "=AND(\"a\")", EType)
  want_err(sheet, "=OR(\"a\",1>0)", EType)
  // Text and blanks from a reference are ignored; what is left decides.
  want_err(sheet, "=AND(A4)", EValue)
  want_err(sheet, "=OR(B1)", EValue)
  want_err(sheet, "=AND(B1,B2)", EValue)
  want_bool(sheet, "=AND(A4,1>0)", true)
  want_bool(sheet, "=OR(B1,1>0)", true)
  want_bool(sheet, "=OR(A4,2>3)", false)
  // Numbers and booleans are claims: 0 is false, anything else numeric is true.
  want_bool(sheet, "=AND(A1,1>0)", true)
  want_bool(sheet, "=AND(A1,0)", false)
  want_bool(sheet, "=NOT(B1)", true)
  // ... and so is a comparison. The IF cases below are unchanged by 0.2.1.
  want_num(sheet, "=IF(A1,7,8)", 7.0)
  want_num(sheet, "=IF(0,7,8)", 8.0)
  want_num(sheet, "=IF(B1,7,8)", 8.0)
  want_num(sheet, "=IF(1>0,7,8)", 7.0)
  want_num(sheet, "=IF(NOT(A1>5),7,8)", 7.0)
  want_num(sheet, "=IF(AND(1>0,2>1),7,8)", 7.0)
  want_num(sheet, "=IF(OR(1>2,2>1),7,8)", 7.0)
}

///|
test "text functions propagate an error instead of printing its code" {
  let sheet = fixture()
  // Before this rule the argument's error code became the string to slice, so
  // `=RIGHT(A2,3)` on an error cell returned "SE!" instead of the error.
  want_err(sheet, "=UPPER(1/0)", EDiv0)
  want_err(sheet, "=LOWER(1/0)", EDiv0)
  want_err(sheet, "=TRIM(1/0)", EDiv0)
  want_err(sheet, "=LEN(1/0)", EDiv0)
  want_err(sheet, "=LEFT(1/0,2)", EDiv0)
  want_err(sheet, "=RIGHT(1/0,2)", EDiv0)
  want_err(sheet, "=MID(1/0,1,2)", EDiv0)
  // Numbers and booleans still become text: that is what LEN(-7) = 2 relies on.
  want_num(sheet, "=LEN(-7)", 2.0)
  want_num(sheet, "=LEN(1>0)", 4.0)
}

///|
test "an omitted text argument is empty, not zero" {
  let sheet = fixture()
  // Excel reads an omitted text argument as "", which is not the same as the
  // number 0: `=IF(1>0,,5)` is still 0, but a text function sees nothing.
  want_str(sheet, "=LEFT(,1)", "")
  want_str(sheet, "=RIGHT(,2)", "")
  want_str(sheet, "=MID(,1,2)", "")
  want_str(sheet, "=CONCAT(,\"a\")", "a")
  want_str(sheet, "=CONCAT(\"a\",)", "a")
  // The zero default is still what IF uses for a branch.
  want_num(sheet, "=IF(1>0,,5)", 0.0)
  want_num(sheet, "=SUM(1,,2)", 3.0)
}

///|
test "INDEX picks cells from a range by one-based row and column" {
  let sheet = fixture()
  ignore(set_cell(sheet, 1, 0, "10"))
  ignore(set_cell(sheet, 2, 0, "20"))
  ignore(set_cell(sheet, 1, 1, "30"))
  ignore(set_cell(sheet, 2, 1, "40"))
  // Single-column range: the second argument is the row.
  want_num(sheet, "=INDEX(A1:A3,2)", 2.0)
  // Single-row range: the second argument is the column.
  want_num(sheet, "=INDEX(B1:C1,2)", 20.0)
  // Two-dimensional range with both indices.
  want_num(sheet, "=INDEX(B1:C2,2,1)", 30.0)
  want_num(sheet, "=INDEX(B1:C2,1,2)", 20.0)
  want_num(sheet, "=INDEX(B1:C2,2,2)", 40.0)
  want_str(sheet, "=INDEX(A1:A5,4)", "x")
  want_err(sheet, "=INDEX(A1:A3,0)", EValue)
  want_err(sheet, "=INDEX(A1:A3,-1)", EValue)
  want_err(sheet, "=INDEX(A1:A3,4)", ERef)
  want_err(sheet, "=INDEX(B1:C2,2)", EValue)
  want_err(sheet, "=INDEX(B1:C2,1,3)", ERef)
  want_err(sheet, "=INDEX(1,1)", EValue)
}

///|
test "MATCH finds one-based positions and composes with INDEX" {
  let sheet = fixture()
  // A1:A3 holds 1, 2, 3 (ascending).
  want_num(sheet, "=MATCH(2,A1:A3,0)", 2.0)
  want_num(sheet, "=MATCH(1,A1:A3)", 1.0)
  want_num(sheet, "=MATCH(2.5,A1:A3,1)", 2.0)
  want_num(sheet, "=MATCH(3,A1:A3,1)", 3.0)
  want_err(sheet, "=MATCH(0,A1:A3,1)", ENa)
  // Descending range for match_type -1.
  ignore(set_cell(sheet, 1, 0, "30"))
  ignore(set_cell(sheet, 1, 1, "20"))
  ignore(set_cell(sheet, 1, 2, "10"))
  want_num(sheet, "=MATCH(15,B1:B3,-1)", 2.0)
  want_num(sheet, "=MATCH(20,B1:B3,-1)", 2.0)
  want_num(sheet, "=MATCH(5,B1:B3,-1)", 3.0)
  want_err(sheet, "=MATCH(35,B1:B3,-1)", ENa)
  // Text comparison is ASCII case-insensitive.
  ignore(set_cell(sheet, 2, 3, "alpha"))
  ignore(set_cell(sheet, 2, 4, "Beta"))
  want_num(sheet, "=MATCH(\"ALPHA\",C4:C5,0)", 1.0)
  // The standard INDEX/MATCH pair.
  ignore(set_cell(sheet, 0, 0, "1"))
  ignore(set_cell(sheet, 0, 1, "2"))
  ignore(set_cell(sheet, 0, 2, "3"))
  ignore(set_cell(sheet, 3, 0, "100"))
  ignore(set_cell(sheet, 3, 1, "200"))
  ignore(set_cell(sheet, 3, 2, "300"))
  want_num(sheet, "=INDEX(D1:D3,MATCH(2,A1:A3,0))", 200.0)
  want_err(sheet, "=MATCH(9,A1:A3,0)", ENa)
  want_err(sheet, "=MATCH(1,D1:E3,0)", ENa)
  want_err(sheet, "=MATCH(1,A1:A3,0,1)", EValue)
  want_err(sheet, "=MATCH(1/0,A1:A3,0)", EDiv0)
  want_err(sheet, "=INDEX(D1:D3,MATCH(9,A1:A3,0))", ENa)
}
