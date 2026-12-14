// Cycle shapes that are easy to get wrong and easy to miss: a range that
// contains the cell it is summed into, a name that stands for such a range, a
// ring created by an edit after the fact, and a cell that only refers to itself.
//
// A stranger verified all four by hand on a published build (docs/adoption.md,
// 2026-12-14). The answers were right; there was no test keeping them right,
// which is the part that matters after the next change to `install_cell`.

///|
test "a range containing its own cell is a cycle" {
  // A3 sums A1:A3 — the range includes the cell doing the summing.
  let sheet = new_sheet(3, 3)
  ignore(set_cell(sheet, 0, 2, "=SUM(A1:A3)"))
  ignore(recompute_all(sheet))
  assert_true(value_at(sheet, 0, 2) is VErr(ECycle))
  assert_eq(cycle_path(sheet, 0, 2).length(), 1)
}

///|
test "a name standing for a self-containing range is a cycle" {
  // The name is substituted before parsing, so the ring has to survive that step.
  let sheet = new_sheet(3, 3)
  ignore(set_name(sheet, "区", 0, 0, 0, 2))
  ignore(set_cell(sheet, 0, 1, "=SUM(区)"))
  ignore(recompute_all(sheet))
  assert_true(value_at(sheet, 0, 1) is VErr(ECycle))
  assert_eq(cycle_path(sheet, 0, 1).length(), 1)
}

///|
test "a ring made by editing after the fact is a cycle" {
  // A1 = B1 is fine while B1 is a number; changing B1 to =A1 closes the ring
  // without touching A1, so the cycle state has to be recomputed from the edge,
  // not remembered from the install that created A1.
  let sheet = new_sheet(2, 2)
  ignore(set_cell(sheet, 0, 0, "=B1"))
  ignore(set_cell(sheet, 1, 0, "1"))
  ignore(recompute_all(sheet))
  assert_true(!(value_at(sheet, 0, 0) is VErr(ECycle)))
  ignore(set_cell(sheet, 1, 0, "=A1"))
  assert_true(value_at(sheet, 0, 0) is VErr(ECycle))
  assert_true(value_at(sheet, 1, 0) is VErr(ECycle))
  assert_eq(cycle_path(sheet, 0, 0).length(), 2)
}

///|
test "a cell that refers only to itself is a cycle of one" {
  let sheet = new_sheet(2, 2)
  ignore(set_cell(sheet, 0, 0, "=A1+1"))
  ignore(recompute_all(sheet))
  assert_true(value_at(sheet, 0, 0) is VErr(ECycle))
  assert_eq(cycle_path(sheet, 0, 0).length(), 1)
}
