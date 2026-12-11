// Tests for the 0.1.8 additions: the multi-range criteria family, the `IS*`
// predicates, MEDIAN, the rounding family and POWER.
//
// Every test states the Excel answer it is matching, because that is the only
// reason these functions exist: a function that computes something defensible
// but different from Excel would make every pasted formula wrong in a way the
// user cannot see.

///|
/// A 4x4 sheet with A1=1, B1=3, A2=2, B2=4, and `text` evaluated in D4.
fn probe(text : String) -> Value {
  let sheet = new_sheet(4, 4)
  ignore(set_cell(sheet, 0, 0, "1"))
  ignore(set_cell(sheet, 1, 0, "3"))
  ignore(set_cell(sheet, 0, 1, "2"))
  ignore(set_cell(sheet, 1, 1, "4"))
  ignore(set_cell(sheet, 3, 3, text))
  value_at(sheet, 3, 3)
}

///|
test "SUMIFS adds only the rows that satisfy every criterion" {
  // One criterion, then two: the second pair narrows the first.
  assert_true(value_eq(probe("=SUMIFS(A1:A2,B1:B2,3)"), VNum(1.0)))
  assert_true(value_eq(probe("=SUMIFS(A1:A2,B1:B2,\">3\")"), VNum(2.0)))
  assert_true(
    value_eq(probe("=SUMIFS(A1:A2,B1:B2,\">3\",A1:A2,\">0\")"), VNum(2.0)),
  )
  assert_true(
    value_eq(probe("=SUMIFS(A1:A2,B1:B2,\">3\",A1:A2,\">5\")"), VNum(0.0)),
  )
  // Shapes must agree; Excel refuses rather than guessing which cells line up.
  assert_true(value_eq(probe("=SUMIFS(A1:B2,B1:B2,3)"), VErr(EValue)))
  assert_true(value_eq(probe("=SUMIFS(A1:A2,B1:B2)"), VErr(EValue)))
}

///|
test "COUNTIFS counts the rows that satisfy every criterion" {
  assert_true(value_eq(probe("=COUNTIFS(A1:A2,\">0\")"), VNum(2.0)))
  assert_true(
    value_eq(probe("=COUNTIFS(A1:A2,\">0\",B1:B2,\"<4\")"), VNum(1.0)),
  )
  // An error inside a criteria range never matches, as in SUMIF.
  assert_true(value_eq(probe("=COUNTIFS(A1:C1,\">0\")"), VNum(2.0)))
}

///|
test "AVERAGEIF divides by the matches, and says so when there are none" {
  assert_true(value_eq(probe("=AVERAGEIF(A1:A2,\">0\")"), VNum(1.5)))
  assert_true(value_eq(probe("=AVERAGEIF(A1:A2,\">0\",B1:B2)"), VNum(3.5)))
  assert_true(value_eq(probe("=AVERAGEIF(A1:A2,\">9\")"), VErr(EDiv0)))
  // "" matches blank cells, and averaging cells that hold nothing divides by
  // zero — not by the number of blanks. This answered 0 until the second corpus
  // in interop/main.mbt.in pointed at it.
  assert_true(value_eq(probe("=AVERAGEIF(C1:C2,\"\")"), VErr(EDiv0)))
}

///|
test "the IS family looks at a value instead of propagating it" {
  assert_true(value_eq(probe("=ISERROR(1/0)"), VBool(true)))
  assert_true(value_eq(probe("=ISERROR(1)"), VBool(false)))
  assert_true(value_eq(probe("=ISERROR(ZZZ999)"), VBool(true)))
  assert_true(value_eq(probe("=ISBLANK(C3)"), VBool(true)))
  assert_true(value_eq(probe("=ISBLANK(A1)"), VBool(false)))
  assert_true(value_eq(probe("=ISNUMBER(A1)"), VBool(true)))
  assert_true(value_eq(probe("=ISTEXT(A1)"), VBool(false)))
  // A range is not a value: three cells would need three answers.
  assert_true(value_eq(probe("=ISERROR(A1:A2)"), VErr(EValue)))
}

///|
test "MEDIAN takes the middle, and the mean of two middles" {
  assert_true(value_eq(probe("=MEDIAN(A1:B1)"), VNum(2.0)))
  assert_true(value_eq(probe("=MEDIAN(1,2,3)"), VNum(2.0)))
  assert_true(value_eq(probe("=MEDIAN(1,2,3,4)"), VNum(2.5)))
  // Text from a cell is skipped, a text literal is a type error, and an empty
  // input is the same complaint AVERAGE makes (Excel says #NUM!, which this
  // engine does not have).
  assert_true(value_eq(probe("=MEDIAN(A1:C1)"), VNum(2.0)))
  assert_true(value_eq(probe("=MEDIAN(\"a\")"), VErr(EType)))
  assert_true(value_eq(probe("=MEDIAN(C1:C2)"), VErr(EDiv0)))
}

///|
test "ROUNDUP goes away from zero, ROUNDDOWN toward it" {
  assert_true(value_eq(probe("=ROUNDUP(1.21,1)"), VNum(1.3)))
  assert_true(value_eq(probe("=ROUNDUP(-1.21,1)"), VNum(-1.3)))
  assert_true(value_eq(probe("=ROUNDUP(2.1)"), VNum(3.0)))
  assert_true(value_eq(probe("=ROUNDDOWN(1.29,1)"), VNum(1.2)))
  assert_true(value_eq(probe("=ROUNDDOWN(-1.29,1)"), VNum(-1.2)))
  // Already exact: rounding must not invent a digit.
  assert_true(value_eq(probe("=ROUNDUP(2.5,1)"), VNum(2.5)))
}

///|
test "TRUNC drops the fraction toward zero, INT drops it toward minus infinity" {
  assert_true(value_eq(probe("=TRUNC(2.9)"), VNum(2.0)))
  assert_true(value_eq(probe("=TRUNC(-2.9)"), VNum(-2.0)))
  assert_true(value_eq(probe("=INT(-2.9)"), VNum(-3.0)))
  assert_true(value_eq(probe("=TRUNC(1.239,2)"), VNum(1.23)))
}

///|
test "CHOOSE picks lazily and refuses an index out of range" {
  // The unselected branch is never evaluated: `1/0` there would be #DIV/0!.
  assert_true(value_eq(probe("=CHOOSE(1,7,1/0)"), VNum(7.0)))
  assert_true(value_eq(probe("=CHOOSE(2,\"x\",\"y\")"), VStr("y")))
  assert_true(value_eq(probe("=CHOOSE(5,\"a\",\"b\")"), VErr(EValue)))
  assert_true(value_eq(probe("=CHOOSE(0,\"a\",\"b\")"), VErr(EValue)))
}

///|
test "FIND is one-based and case-sensitive" {
  assert_true(value_eq(probe("=FIND(\"b\",\"abc\")"), VNum(2.0)))
  assert_true(value_eq(probe("=FIND(\"z\",\"abc\")"), VErr(EValue)))
  assert_true(value_eq(probe("=FIND(\"B\",\"abc\")"), VErr(EValue)))
  // A start past the match skips it; a start on it finds it.
  assert_true(value_eq(probe("=FIND(\"b\",\"abc\",3)"), VErr(EValue)))
  assert_true(value_eq(probe("=FIND(\"b\",\"abc\",2)"), VNum(2.0)))
}

///|
test "SUBSTITUTE replaces all, or only the instance asked for" {
  assert_true(value_eq(probe("=SUBSTITUTE(\"a-b\",\"-\",\"+\")"), VStr("a+b")))
  assert_true(
    value_eq(probe("=SUBSTITUTE(\"aaa\",\"a\",\"x\",2)"), VStr("axa")),
  )
  assert_true(value_eq(probe("=SUBSTITUTE(\"abc\",\"z\",\"y\")"), VStr("abc")))
  // An empty needle is a no-op, not an insertion between every character.
  assert_true(value_eq(probe("=SUBSTITUTE(\"abc\",\"\",\"-\")"), VStr("abc")))
}

///|
test "SQRT takes the square root and refuses a negative one" {
  assert_true(value_eq(probe("=SQRT(16)"), VNum(4.0)))
  assert_true(value_eq(probe("=SQRT(0)"), VNum(0.0)))
  // Excel says #NUM!, which this engine does not have (noted in functions.mbt).
  assert_true(value_eq(probe("=SQRT(-1)"), VErr(EValue)))
}

///|
test "POWER rides the same path as the ^ operator, limits included" {
  assert_true(value_eq(probe("=POWER(2,10)"), VNum(1024.0)))
  assert_true(value_eq(probe("=POWER(2,-2)"), VNum(0.25)))
  // `^` only takes integer exponents; POWER is not a second power function, so
  // it inherits the same answer rather than quietly implementing another one.
  assert_true(value_eq(probe("=POWER(2,0.5)"), VErr(EValue)))
  assert_true(value_eq(probe("=POWER(2,65)"), VErr(EValue)))
}
