// Additional engine-level regression tests. Kept in a separate file so the core
// engine stays readable; these cover the reverse rectangle index and the
// provenance bound, both of which exist to keep pathological sheets bounded.

///|
test "many rectangle formulas share one column" {
  let sheet = new_sheet(8, 40)
  for r in 0..<30 {
    ignore(set_cell(sheet, 0, r, "\{r}"))
  }
  // Six rectangles over the same column, each with a different target cell.
  for c in 1..<7 {
    ignore(set_cell(sheet, c, 0, "=SUM(A1:A30)"))
  }
  // 0 + 1 + ... + 29
  assert_true(value_eq(value_at(sheet, 1, 0), VNum(435.0)))
  let report = set_cell(sheet, 0, 5, "100")
  // 435 - 5 + 100
  assert_true(value_eq(value_at(sheet, 1, 0), VNum(530.0)))
  assert_true(value_eq(value_at(sheet, 6, 0), VNum(530.0)))
  // The edited cell plus six consumers: no unrelated cell may be visited.
  assert_eq(report.visited, 7)
  assert_eq(report.recomputed, 7)
}

///|
test "rectangle consumers are reached through the column index" {
  let sheet = new_sheet(6, 10)
  ignore(set_cell(sheet, 2, 0, "=SUM(A1:B3)"))
  ignore(set_cell(sheet, 2, 1, "=AVERAGE(A1:B3)"))
  for r in 0..<3 {
    ignore(set_cell(sheet, 0, r, "1"))
    ignore(set_cell(sheet, 1, r, "2"))
  }
  assert_true(value_eq(value_at(sheet, 2, 0), VNum(9.0)))
  assert_true(value_eq(value_at(sheet, 2, 1), VNum(1.5)))
  // Editing a cell inside the rectangle must reach both consumers.
  let report = set_cell(sheet, 1, 2, "5")
  assert_eq(report.visited, 3)
  assert_true(value_eq(value_at(sheet, 2, 0), VNum(12.0)))
}

///|
test "set_cells applies a batch in one sweep" {
  let sheet = new_sheet(4, 4)
  ignore(set_cell(sheet, 0, 3, "=SUM(A1:A3)"))
  let gen_before = sheet.gen
  let report = set_cells(sheet, [(0, 0, "1"), (0, 1, "2"), (0, 2, "3")])
  // One sweep, not three: the generation counter moves once, and every cell the
  // sweep recomputed belongs to this one report.
  assert_eq(report.gen, gen_before + 1)
  assert_eq(sheet.gen, report.gen)
  assert_eq(report.changed, 4)
  assert_true(value_eq(value_at(sheet, 0, 3), VNum(6.0)))
}

///|
test "set_cells keeps going when one cell does not parse" {
  let sheet = new_sheet(3, 3)
  let report = set_cells(sheet, [(0, 0, "1"), (1, 0, "=1+"), (2, 0, "=A1+1")])
  // The first failure is reported, and the rest of the batch still lands — that
  // is what pasting a block with one broken formula has to do.
  assert_true(report.parse_msg.length() > 0)
  assert_true(is_error(value_at(sheet, 1, 0)))
  assert_true(value_eq(value_at(sheet, 2, 0), VNum(2.0)))
}

///|
test "a batch entirely outside the sheet is a no-op" {
  let sheet = new_sheet(3, 3)
  let report = set_cells(sheet, [(99, 99, "x"), (-1, 0, "y")])
  assert_eq(report.visited, 0)
  assert_eq(report.changed, 0)
  assert_eq(report.parse_msg, "")
}

///|
test "provenance stays bounded on a wide fan-in" {
  let sheet = new_sheet(20, 20)
  for r in 0..<20 {
    for c in 0..<20 {
      ignore(install_cell(sheet, c, r, "1"))
    }
  }
  ignore(install_cell(sheet, 0, 0, "=SUM(B1:T20)"))
  ignore(recompute_all(sheet))
  let chain = provenance(sheet, 0, 0, 6)
  assert_true(chain.length() > 0)
  assert_true(chain.length() <= 200)
}

///|
test "provenance reports direct references first" {
  let sheet = new_sheet(6, 6)
  ignore(set_cell(sheet, 0, 0, "2"))
  ignore(set_cell(sheet, 1, 0, "=A1*3"))
  ignore(set_cell(sheet, 2, 0, "=B1+1"))
  let chain = provenance(sheet, 2, 0, 3)
  assert_eq(chain.length(), 2)
  let (from0, _level0, to0) = chain[0]
  assert_eq(from0, 1)
  assert_eq(to0, 2)
}

///|
test "trace edges stay inside the sweep" {
  let sheet = new_sheet(6, 6)
  ignore(set_cell(sheet, 0, 0, "2"))
  ignore(set_cell(sheet, 0, 1, "=A1*3"))
  ignore(set_cell(sheet, 2, 0, "=A1+1"))
  // Untouched by the next edit.
  ignore(set_cell(sheet, 4, 0, "99"))
  let report = set_cell(sheet, 0, 0, "5")
  let edges = trace_edges(sheet, report)
  assert_true(edges.length() >= 2)
  for i in 0..<edges.length() {
    let from = edges[i].0
    let to = edges[i].1
    // Both ends must be part of the sweep.
    let mut seen_from = false
    let mut seen_to = false
    for k in 0..<report.trace.length() {
      if report.trace[k].cell == from {
        seen_from = true
      }
      if report.trace[k].cell == to {
        seen_to = true
      }
    }
    assert_true(seen_from)
    assert_true(seen_to)
  }
}

///|
test "new_sheet clamps the cell budget" {
  let square = new_sheet(4096, 4096)
  assert_true(square.cols.to_double() * square.rows.to_double() <= 262144.0)
  assert_eq(square.rows, 64)
  let thin = new_sheet(1, 5000)
  assert_eq(thin.cols, 1)
  assert_eq(thin.rows, 5000)
  let wide = new_sheet(200000, 1)
  assert_eq(wide.cols, 65535)
  let zero = new_sheet(0, 0)
  assert_eq(zero.cols, 1)
  assert_eq(zero.rows, 1)
  // Per-cell columns start empty and grow by row to installed/used cells only.
  let probe = new_sheet(4, 10)
  assert_eq(probe.values.length(), 0)
  assert_eq(probe.formulas.length(), 0)
  assert_eq(probe.texts.length(), 0)
  assert_true(value_eq(value_at(probe, 3, 9), VBlank))
  assert_eq(text_at(probe, 3, 9), "")
  ignore(set_cell(probe, 3, 9, "7"))
  assert_eq(probe.values.length(), 40)
  assert_eq(probe.formulas.length(), 40)
  assert_eq(probe.texts.length(), 40)
  assert_true(value_eq(value_at(probe, 0, 0), VBlank))
  // A formula's referenced rows also materialize, so evaluation reads direct
  // indices; an empty trailing row stays absent until referenced.
  let probe2 = new_sheet(4, 10)
  ignore(set_cell(probe2, 0, 0, "=SUM(B1:B3)"))
  assert_eq(probe2.values.length(), 12)
  assert_true(value_eq(value_at(probe2, 0, 0), VNum(0.0)))
}

///|
test "A1 address API and structured trace entries" {
  let sheet = new_sheet(4, 4)
  let rep = set_a1(sheet, "A1", "5")
  assert_eq(rep.recomputed, 1)
  ignore(set_a1(sheet, "C1", "=A1*2"))
  assert_true(value_eq(value_a1(sheet, "C1"), VNum(10.0)))
  assert_eq(text_at(sheet, 2, 0), "=A1*2")
  assert_true(value_eq(value_a1(sheet, "B2"), VBlank))
  let empty = set_a1(sheet, "not-a-cell", "9")
  assert_eq(empty.visited, 0)
  match value_a1(sheet, "not-a-cell") {
    VErr(ERef) => ()
    _ => fail("invalid A1 should be #REF!")
  }
  match value_a1(sheet, "Z999") {
    VErr(ERef) => ()
    _ => fail("out-of-sheet A1 should be #REF!")
  }
  let trace = set_a1(sheet, "A1", "7")
  let entries = trace_entries(trace)
  assert_eq(entries.length(), trace_rows(trace))
  match entries[0].why {
    TRoot => ()
    _ => fail("first traced cell should be the root")
  }
  match trace_why_name(entries[0].why) {
    "root" => ()
    _ => fail("trace_why_name")
  }
}
