// Named ranges through the public surface: text -> install -> recompute ->
// value_at, the same path the console uses. The point of these tests is that
// nothing downstream of the parser had to learn about names, so they also check
// the parts that would break if substitution happened later: dependencies
// (editing a cell inside the name), cycles (a name that points at its own user)
// and the two places a naive text replace goes wrong (string literals, longer
// words).

///|
fn named_sheet(values : Array[String]) -> Sheet {
  let sheet = new_sheet(6, 4)
  let mut i = 0
  for text in values {
    ignore(set_cell(sheet, i % 6, i / 6, text))
    i = i + 1
  }
  sheet
}

///|
fn want_value_num(
  sheet : Sheet,
  col : Int32,
  row : Int32,
  want : Double,
) -> Unit raise {
  let got = value_at(sheet, col, row)
  assert_true(
    value_eq(got, VNum(want)),
    msg="\{cell_name(col, row)} gave \{to_text(got)}, wanted \{fmt_num(want)}",
  )
}

///|
fn want_value_err(
  sheet : Sheet,
  col : Int32,
  row : Int32,
  want : ErrKind,
) -> Unit raise {
  let got = value_at(sheet, col, row)
  assert_true(
    value_eq(got, VErr(want)),
    msg="\{cell_name(col, row)} gave \{to_text(got)}, wanted \{err_code(want)}",
  )
}

///|
/// The error a name check raised, or `None` if it passed. A helper instead of a
/// `Result` because the project treats failures as effects, not values.
fn name_failure(name : String) -> NameError? {
  try {
    ignore(check_name(name))
    None
  } catch {
    e => Some(e)
  }
}

///|
test "a name stands for its rectangle, dependencies included" {
  let sheet = named_sheet(["1", "2", "3", "=SUM(预算)"])
  set_name_ok(sheet, "预算", 0, 0, 2, 0)
  // D1 sums A1:C1 through the name.
  want_value_num(sheet, 3, 0, 6.0)
  // A cell inside the rectangle still drives the cell that reads the name: the
  // substitution happened before dependency collection, so the edge is a plain
  // range edge and the incremental sweep sees it.
  ignore(set_cell(sheet, 1, 0, "10"))
  want_value_num(sheet, 3, 0, 14.0)
  // ... and a cell outside it does not.
  ignore(set_cell(sheet, 5, 3, "99"))
  want_value_num(sheet, 3, 0, 14.0)
}

///|
test "a one-cell name is a value, and names ignore ASCII case" {
  let sheet = named_sheet(["5"])
  set_name_ok(sheet, "税率", 0, 0, 0, 0)
  ignore(set_cell(sheet, 1, 0, "=税率*2"))
  want_value_num(sheet, 1, 0, 10.0)
  set_name_ok(sheet, "rate", 0, 0, 0, 0)
  ignore(set_cell(sheet, 2, 0, "=RATE*2"))
  want_value_num(sheet, 2, 0, 10.0)
  ignore(set_cell(sheet, 2, 0, "=Rate*3"))
  want_value_num(sheet, 2, 0, 15.0)
}

///|
test "a name is not replaced inside a string or inside a longer word" {
  let sheet = named_sheet(["7"])
  set_name_ok(sheet, "预算", 0, 0, 0, 0)
  ignore(set_cell(sheet, 1, 0, "=\"预算\""))
  assert_true(
    value_eq(value_at(sheet, 1, 0), VStr("预算")),
    msg="a string literal kept its text: \{to_text(value_at(sheet, 1, 0))}",
  )
  // 预算合计 is a different word, not a use of 预算.
  ignore(set_cell(sheet, 2, 0, "=预算合计"))
  want_value_err(sheet, 2, 0, EParse)
  // A call of the same spelling stays a call.
  set_name_ok(sheet, "SUM", 0, 0, 0, 0)
  ignore(set_cell(sheet, 3, 0, "=SUM(A1)"))
  want_value_num(sheet, 3, 0, 7.0)
}

///|
test "removing a name puts the cells back to a parse error" {
  let sheet = named_sheet(["1", "=SUM(预算)"])
  set_name_ok(sheet, "预算", 0, 0, 0, 0)
  want_value_num(sheet, 1, 0, 1.0)
  assert_true(remove_name(sheet, "预算"), msg="remove_name said no")
  want_value_err(sheet, 1, 0, EParse)
  assert_true(!remove_name(sheet, "预算"), msg="removing twice said yes")
}

///|
test "a name that points at its own user is a cycle" {
  let sheet = named_sheet(["=预算"])
  set_name_ok(sheet, "预算", 0, 0, 0, 0)
  // A1 now reads =A1: the name resolved to its own cell, and the cycle detector
  // answers with the same error it would for a hand-written self reference.
  want_value_err(sheet, 0, 0, ECycle)
}

///|
test "names are checked before they land" {
  match name_failure("A1") {
    Some(LooksLikeACell(n)) => assert_eq(n, "A1")
    _ => fail("A1 should look like a cell")
  }
  match name_failure("1x") {
    Some(BadNameChar(n)) => assert_eq(n, "1x")
    _ => fail("1x should be a bad name")
  }
  match name_failure("  ") {
    Some(EmptyName) => ()
    _ => fail("blank should be empty")
  }
  match name_failure("TRUE") {
    Some(Reserved(n)) => assert_eq(n, "TRUE")
    _ => fail("TRUE is reserved")
  }
  assert_eq(check_name(" 预算 "), "预算")
  // set_name refuses the same input, and a refused name lands nowhere.
  let sheet = new_sheet(2, 2)
  let refused = try {
    ignore(set_name(sheet, "A1", 0, 0, 0, 0))
    None
  } catch {
    e => Some(e)
  }
  match refused {
    Some(LooksLikeACell(_)) => ()
    _ => fail("set_name accepted A1")
  }
  assert_eq(names_of(sheet).length(), 0)
  // A duplicate definition is refused instead of silently moving the name; its
  // users keep the old value until an explicit redefine_name.
  let dup = new_sheet(4, 4)
  ignore(set_cell(dup, 0, 0, "1"))
  ignore(set_cell(dup, 0, 1, "2"))
  ignore(set_cell(dup, 0, 2, "5"))
  ignore(set_cell(dup, 0, 3, "6"))
  set_name_ok(dup, "x", 0, 0, 0, 1)
  ignore(set_cell(dup, 1, 0, "=SUM(x)"))
  want_value_num(dup, 1, 0, 3.0)
  let duplicate = try {
    ignore(set_name(dup, "x", 0, 2, 0, 3))
    None
  } catch {
    e => Some(e)
  }
  match duplicate {
    Some(NameExists(n)) => assert_eq(n, "X")
    _ => fail("duplicate name was silently accepted")
  }
  assert_eq(names_of(dup).length(), 1)
  assert_eq(names_of(dup)[0].label(), "X = A1:A2")
  want_value_num(dup, 1, 0, 3.0)
  ignore(redefine_name(dup, "x", 0, 2, 0, 3))
  assert_eq(names_of(dup)[0].label(), "X = A3:A4")
  want_value_num(dup, 1, 0, 11.0)
  assert_true("\{redefine_name(dup, "x", 0, 0, 0, 1)}".contains("visited"))
}

///|
test "names are listed in order, and a rectangle outside the sheet is clamped" {
  let sheet = named_sheet(["1"])
  set_name_ok(sheet, "b", 0, 0, 0, 0)
  set_name_ok(sheet, "a", 0, 0, 1, 3)
  set_name_ok(sheet, "big", 0, 0, 99, 99)
  let names = names_of(sheet)
  assert_eq(names.length(), 3)
  assert_eq(names[0].label(), "A = A1:B4")
  assert_eq(names[1].label(), "B = A1")
  assert_eq(names[2].label(), "BIG = A1:F4")
}

///|
/// `set_name` hands back the recalculation it caused; the tests only care that
/// it landed, so this wrapper drops the report.
fn set_name_ok(
  sheet : Sheet,
  name : String,
  c1 : Int32,
  r1 : Int32,
  c2 : Int32,
  r2 : Int32,
) -> Unit raise {
  ignore(set_name(sheet, name, c1, r1, c2, r2))
}

///|
test "the trace parses through a name, like the evaluator does" {
  let sheet = named_sheet(["10", "20", "=SUM(预算)"])
  set_name_ok(sheet, "预算", 0, 0, 1, 0)
  // Before 0.3.4 the trace parsed the raw text, so a named formula had no steps
  // at all and the panel showed nothing.
  let steps = explain_cell(sheet, 2, 0)
  assert_true(
    steps.length() > 0,
    msg="explain_cell gave no steps for =SUM(预算)",
  )
  let mut saw_sum = false
  for s in steps {
    if s.text.contains("SUM") {
      saw_sum = true
    }
  }
  assert_true(saw_sum, msg="the trace should mention SUM")
}
