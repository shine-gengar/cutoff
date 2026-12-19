// Convergence and counter invariants.
//
// The differential tests compare values against the naive oracle after each
// edit. This file asks a different question: after an arbitrary sequence of
// incremental edits, does a full recomputation leave every cell exactly as the
// incremental state had it? If incremental bookkeeping (cycle marks, changed
// generations, tombstones, rectangles) ever rots, the incremental values and a
// fresh full pass stop agreeing at the edit that caused it.

///|
test "convergence: 10,000 deterministic edit sequences match a full recomputation" {
  let cols = 4
  let rows = 4
  let mut seed = 1
  let mut mismatches = 0
  while seed <= 10000 {
    let (texts, ops) = gen_corpus(cols, rows, seed, 3)
    let sheet = new_sheet(cols, rows)
    let cells : Array[(Int32, Int32, String)] = []
    for i in 0..<texts.length() {
      cells.push((i % cols, i / cols, texts[i]))
    }
    ignore(load_cells(sheet, cells))
    ignore(recompute_all(sheet))
    for op in ops {
      ignore(set_cell(sheet, op.0, op.1, op.2))
    }
    let before : Array[Value] = Array::make(sheet.n, VBlank)
    for i in 0..<sheet.n {
      before[i] = value_at_index(sheet, i)
    }
    ignore(recompute_all(sheet))
    for i in 0..<sheet.n {
      if !value_eq(before[i], value_at_index(sheet, i)) {
        println(
          "CONVERGENCE MISMATCH seed=\{seed} cell=\{cell_name(i % cols, i / cols)} incremental=\{value_json(before[i])} full=\{value_json(value_at_index(sheet, i))}",
        )
        mismatches = mismatches + 1
        break
      }
    }
    seed = seed + 1
  }
  assert_true(
    mismatches == 0,
    msg="\{mismatches} sequences diverged after recompute_all",
  )
}

///|
test "counts: recomputed + skipped == visited and changed names every changed cell" {
  let cols = 4
  let rows = 4
  let mut seed = 1
  while seed <= 2000 {
    let (texts, ops) = gen_corpus(cols, rows, seed, 4)
    let sheet = new_sheet(cols, rows)
    let cells : Array[(Int32, Int32, String)] = []
    for i in 0..<texts.length() {
      cells.push((i % cols, i / cols, texts[i]))
    }
    ignore(load_cells(sheet, cells))
    ignore(recompute_all(sheet))
    for op in ops {
      let before : Array[Value] = Array::make(sheet.n, VBlank)
      for i in 0..<sheet.n {
        before[i] = value_at_index(sheet, i)
      }
      let rep = set_cell(sheet, op.0, op.1, op.2)
      assert_eq(rep.recomputed + rep.skipped, rep.visited)
      assert_true(rep.cycles <= rep.recomputed)
      assert_eq(rep.changed, rep.changed_cells.length())
      let mut real = 0
      for i in 0..<sheet.n {
        if !value_eq(before[i], value_at_index(sheet, i)) {
          real = real + 1
        }
      }
      assert_eq(rep.changed, real)
      seed = seed + 1
    }
  }
}

///|
test "differential: 100,000 edits against the naive oracle" {
  let cols = 3
  let rows = 3
  let g = new_rng(424242)
  let sheet = new_sheet(cols, rows)
  for i in 0..<(cols * rows) {
    let pick = rng_range(g, 100)
    let text = if pick < 45 {
      gen_formula(g, cols, rows)
    } else if pick < 80 {
      "\{rng_range(g, 30) - 10}"
    } else {
      ""
    }
    ignore(install_cell(sheet, i % cols, i / cols, text))
  }
  ignore(recompute_all(sheet))
  let mut mismatches = 0
  for round in 0..<100000 {
    let col = rng_range(g, cols)
    let row = rng_range(g, rows)
    let pick = rng_range(g, 100)
    let text = if pick < 65 {
      gen_formula(g, cols, rows)
    } else if pick < 85 {
      "\{rng_range(g, 40) - 10}"
    } else {
      ""
    }
    ignore(set_cell(sheet, col, row, text))
    let expected = oracle_of_texts(cols, rows, sheet_texts(sheet))
    for i in 0..<(cols * rows) {
      if !value_eq(value_at_index(sheet, i), expected[i]) {
        println(
          "DIFF MISMATCH round=\{round} cell=\{cell_name(i % cols, i / cols)} engine=\{value_json(value_at_index(sheet, i))} oracle=\{value_json(expected[i])}",
        )
        mismatches = mismatches + 1
        break
      }
    }
  }
  assert_true(
    mismatches == 0,
    msg="\{mismatches} edits diverged from the oracle",
  )
}

///|
#skip("nightly only: moon test --target wasm-gc cutoff --include-skipped")
test "convergence: 50,000 deterministic edit sequences match a full recomputation" {
  let cols = 4
  let rows = 4
  let mut seed = 1
  let mut mismatches = 0
  while seed <= 50000 {
    let (texts, ops) = gen_corpus(cols, rows, seed, 3)
    let sheet = new_sheet(cols, rows)
    let cells : Array[(Int32, Int32, String)] = []
    for i in 0..<texts.length() {
      cells.push((i % cols, i / cols, texts[i]))
    }
    ignore(load_cells(sheet, cells))
    ignore(recompute_all(sheet))
    for op in ops {
      ignore(set_cell(sheet, op.0, op.1, op.2))
    }
    let before : Array[Value] = Array::make(sheet.n, VBlank)
    for i in 0..<sheet.n {
      before[i] = value_at_index(sheet, i)
    }
    ignore(recompute_all(sheet))
    for i in 0..<sheet.n {
      if !value_eq(before[i], value_at_index(sheet, i)) {
        println(
          "CONVERGENCE MISMATCH seed=\{seed} cell=\{cell_name(i % cols, i / cols)} incremental=\{value_json(before[i])} full=\{value_json(value_at_index(sheet, i))}",
        )
        mismatches = mismatches + 1
        break
      }
    }
    seed = seed + 1
  }
  assert_true(
    mismatches == 0,
    msg="\{mismatches} sequences diverged after recompute_all",
  )
}
