// Regression tests for the rectangle index.
//
// Removing a rectangle used to cost a scan of every rectangle plus a rebuild of
// both indexes, because both indexes store slot ids and splicing a slot out
// renumbers everything after it. It now costs only the rectangles the edited
// cell owns, deletes them in place and recycles the slot ids. Three things have
// to hold for that to be safe, and each one gets a test:
//
//   1. a removed rectangle stops feeding its target immediately,
//   2. a rectangle that comes back is indexed again rather than shadowed by a
//      stale node or slot, and
//   3. deleted slots are reused instead of accumulating for the life of the sheet.

///|
test "a shrunk rectangle stops feeding its target" {
  let sheet = new_sheet(6, 6)
  ignore(set_cell(sheet, 0, 0, "1"))
  ignore(set_cell(sheet, 0, 1, "2"))
  ignore(set_cell(sheet, 2, 0, "=SUM(A1:A2)"))
  assert_true(value_eq(value_at(sheet, 2, 0), VNum(3.0)))
  // Same cell, rectangle replaced by a single reference: A2 no longer feeds C1.
  ignore(set_cell(sheet, 2, 0, "=A1"))
  let report = set_cell(sheet, 0, 1, "7")
  assert_eq(report.visited, 1)
  assert_true(value_eq(value_at(sheet, 2, 0), VNum(1.0)))
}

///|
test "a rectangle that comes back is indexed again" {
  let sheet = new_sheet(6, 6)
  ignore(set_cell(sheet, 0, 0, "1"))
  // Forty add/remove pairs: the same cell's rectangle is deleted and
  // reinstalled over and over, which is what typing in a SUM cell does.
  for _ in 0..<40 {
    ignore(set_cell(sheet, 2, 0, "=A1"))
    ignore(set_cell(sheet, 2, 0, "=SUM(A1:A2)"))
  }
  ignore(set_cell(sheet, 0, 1, "5"))
  assert_true(value_eq(value_at(sheet, 2, 0), VNum(6.0)))
  let report = set_cell(sheet, 0, 1, "6")
  // A2 itself plus the one cell that reads it.
  assert_eq(report.visited, 2)
}

///|
test "deleted slots are reused, not accumulated" {
  let sheet = new_sheet(20, 40)
  for i in 0..<50 {
    ignore(install_cell(sheet, i % 20, 5 + i / 20, "=SUM(A1:A3)"))
  }
  assert_eq(sheet_stats(sheet).ranges, 50)
  for _ in 0..<500 {
    ignore(install_cell(sheet, 0, 5, "=SUM(A1:A3)"))
  }
  // Four hundred and ninety-nine deletions later the live count and the slot
  // high-water mark are both still what the sheet uses.
  let after = sheet_stats(sheet)
  assert_eq(after.ranges, 50)
  assert_true(sheet.ranges.length() <= 50)
  // And the index still routes an edit to every consumer.
  let report = set_cell(sheet, 0, 1, "9")
  assert_eq(report.visited, 51)
}

///|
test "rectangle churn still matches the oracle" {
  // The differential test in diff_wbtest.mbt drives mostly single-cell
  // formulas; this one drives rectangles over the same cells, so it exercises
  // remove-and-reinstall on the index rather than on the edge lists.
  let cols = 10
  let rows = 8
  let sheet = new_sheet(cols, rows)
  let g = new_rng(4242)
  for i in 0..<100 {
    let col = rng_range(g, cols)
    let row = rng_range(g, rows)
    let a = cell_name(rng_range(g, cols), rng_range(g, rows))
    let b = cell_name(rng_range(g, cols), rng_range(g, rows))
    let pick = rng_range(g, 100)
    let text = if pick < 60 {
      "=SUM(\{a}:\{b})"
    } else if pick < 80 {
      "=A1"
    } else {
      "\{rng_range(g, 9)}"
    }
    ignore(set_cell(sheet, col, row, text))
    assert_true(compare_sheet(sheet, cols, rows, 4242, i))
  }
}

///|
test "a multi-column rectangle is stored once and routed by column" {
  // Every other index test above uses a one-column rectangle. A rectangle
  // spanning three columns lives at one column interval-tree bucket and is
  // found by walking the column path for A, B and C alike; identical rectangles
  // share the row interval node's slot list.
  let sheet = new_sheet(12, 40)
  for r in 0..<4 {
    ignore(install_cell(sheet, 5, r, "=SUM(A1:C20)"))
  }
  // Eighty reinstalls of a fifth rectangle exercise delete + slot reuse while
  // the other four stay in the same node.
  for _ in 0..<80 {
    ignore(install_cell(sheet, 6, 0, "=SUM(A1:C20)"))
  }
  // B2 (early row) and B18 (late row) both sit inside the rectangle: all five
  // consumers plus the edited cell itself.
  let inside_low = set_cell(sheet, 1, 1, "5")
  assert_eq(inside_low.visited, 6)
  let inside_high = set_cell(sheet, 1, 17, "5")
  assert_eq(inside_high.visited, 6)
  // B21 is one row below the rectangle.
  let below = set_cell(sheet, 1, 20, "5")
  assert_eq(below.visited, 1)
  // D18 sits outside its columns: nothing else may be dragged in.
  let outside = set_cell(sheet, 3, 17, "5")
  assert_eq(outside.visited, 1)
  // A second, distinct interval in the same column tree: B2 is outside it, B18
  // is inside both, and the direct dependents keep registration order even when
  // several interval nodes contribute.
  ignore(install_cell(sheet, 7, 0, "=SUM(A17:C20)"))
  let low2 = set_cell(sheet, 1, 1, "6")
  assert_eq(low2.visited, 6)
  let high2 = set_cell(sheet, 1, 17, "6")
  assert_eq(high2.visited, 7)
  let deps = direct_dependents(sheet, 0, 17)
  assert_eq(deps.length(), 6)
  assert_eq(deps[0], 5)
  assert_eq(deps[4], 6)
  assert_eq(deps[5], 7)
  // A disjoint column span adds a second outer column-tree node; a gap column
  // between the two spans is pruned by `max_c2`, and the new span still routes.
  ignore(install_cell(sheet, 9, 0, "=SUM(K1:L5)"))
  let gap = set_cell(sheet, 4, 2, "5")
  assert_eq(gap.visited, 1)
  let second = set_cell(sheet, 10, 2, "5")
  assert_eq(second.visited, 2)
  // Rectangle overlap query: B18:C19 intersects both A1:C20 and A17:C20, but
  // not K1:L5; F3 intersects nothing; A1 only intersects A1:C20.
  let both = ranges_overlapping(sheet, 1, 17, 2, 18)
  assert_eq(both.length(), 6)
  assert_eq(both[0], (5, 0))
  assert_eq(ranges_overlapping(sheet, 5, 2, 5, 2).length(), 0)
  let left_edge = ranges_overlapping(sheet, 0, 0, 0, 0)
  assert_eq(left_edge.length(), 5)
  assert_eq(ranges_overlapping(sheet, -5, -5, -1, -1).length(), 0)
}
