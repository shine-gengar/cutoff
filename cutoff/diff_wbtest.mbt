// Differential test: after every single edit, the incremental engine must match
// the naive oracle on every cell — values, errors and blanks included.
//
// This is the safety net that makes the cutoff optimisation defensible. If a
// change makes the engine skip work it should have done, this test fails at the
// exact edit that broke it.

///|
fn sheet_texts(sheet : Sheet) -> Array[String] {
  let out : Array[String] = []
  for i in 0..<sheet.n {
    out.push(text_at_index(sheet, i))
  }
  out
}

///|
fn compare_sheet(
  sheet : Sheet,
  cols : Int32,
  rows : Int32,
  seed : Int32,
  step : Int32,
) -> Bool {
  let expected = oracle_of_texts(cols, rows, sheet_texts(sheet))
  for i in 0..<sheet.n {
    if !value_eq(value_at_index(sheet, i), expected[i]) {
      let col = i % cols
      let row = i / cols
      println(
        "MISMATCH seed=\{seed} step=\{step} cell=\{cell_name(col, row)} text=[\{text_at_index(sheet, i)}] engine=\{value_json(value_at_index(sheet, i))} oracle=\{value_json(expected[i])}",
      )
      return false
    }
  }
  true
}

///|
test "differential: random sheets and edits" {
  let cols = 6
  let rows = 8
  let mut seed = 1
  while seed <= 6 {
    let corpus = gen_corpus(cols, rows, seed, 25)
    let sheet = new_sheet(cols, rows)
    ignore(load_cells(sheet, []))
    for i in 0..<corpus.0.length() {
      let col = i % cols
      let row = i / cols
      ignore(install_cell(sheet, col, row, corpus.0[i]))
    }
    ignore(recompute_all(sheet))
    assert_true(compare_sheet(sheet, cols, rows, seed, -1))
    for k in 0..<corpus.1.length() {
      let op = corpus.1[k]
      ignore(set_cell(sheet, op.0, op.1, op.2))
      assert_true(compare_sheet(sheet, cols, rows, seed, k))
    }
    seed = seed + 1
  }
}

///|
test "differential: cycle recovery" {
  let cols = 4
  let rows = 4
  let sheet = new_sheet(cols, rows)
  ignore(set_cell(sheet, 0, 0, "=B1"))
  ignore(set_cell(sheet, 1, 0, "=C1"))
  ignore(set_cell(sheet, 2, 0, "=A1"))
  assert_true(compare_sheet(sheet, cols, rows, 0, 0))
  ignore(set_cell(sheet, 2, 0, "7"))
  assert_true(compare_sheet(sheet, cols, rows, 0, 1))
  ignore(set_cell(sheet, 0, 0, "=A1"))
  assert_true(compare_sheet(sheet, cols, rows, 0, 2))
}

///|
test "differential: range edits" {
  let cols = 5
  let rows = 6
  let sheet = new_sheet(cols, rows)
  for r in 0..<rows {
    ignore(set_cell(sheet, 0, r, "\{r * 3}"))
  }
  ignore(set_cell(sheet, 1, 0, "=SUM(A1:A6)"))
  ignore(set_cell(sheet, 2, 0, "=SUM(A1:A6)/2"))
  assert_true(compare_sheet(sheet, cols, rows, 0, 0))
  ignore(set_cell(sheet, 0, 3, "1000"))
  assert_true(compare_sheet(sheet, cols, rows, 0, 1))
  ignore(set_cell(sheet, 0, 3, ""))
  assert_true(compare_sheet(sheet, cols, rows, 0, 2))
  // Moving the range endpoint also has to stay honest.
  ignore(set_cell(sheet, 1, 0, "=SUM(A1:A3)"))
  assert_true(compare_sheet(sheet, cols, rows, 0, 3))
}
