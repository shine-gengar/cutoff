// Engine benchmarks: `moon bench cutoff` runs these.
//
// They need no Node, no browser and no network, which is the point. The numbers
// on the performance page used to be reproducible only through
// `scripts/bench.mjs`, so a reviewer without a JavaScript toolchain had to take
// them on trust. Every benchmark builds its own sheet, so the order they run in
// cannot change what they measure.

///|
test "bench: write the same literal value on a 400 x 250 sheet" (b : @bench.T) {
  // Same text repeated (the install fast path skips reparsing); kept separate
  // from the alternating edit below so neither is read as the other.
  let sheet = new_sheet(400, 250)
  b.bench(fn() { ignore(set_cell(sheet, 199, 199, "1")) })
}

///|
test "bench: alternate a literal cell on a 400 x 250 sheet" (b : @bench.T) {
  // A real literal edit: the text really changes every time so the same-text
  // skip does not apply.
  let sheet = new_sheet(400, 250)
  let mut writes = 0
  b.bench(fn() {
    writes = writes + 1
    ignore(set_cell(sheet, 199, 199, if writes % 2 == 0 { "1" } else { "2" }))
  })
}

///|
test "bench: edit a cell that owns a rectangle" (b : @bench.T) {
  // The shape that used to rebuild both indexes on every keystroke.
  let sheet = new_sheet(400, 250)
  ignore(set_cell(sheet, 0, 0, "=SUM(A2:A9)"))
  b.bench(fn() { ignore(set_cell(sheet, 0, 0, "=SUM(A2:A9)")) })
}

///|
test "bench: edit a cell on a sheet holding 2000 rectangles" (b : @bench.T) {
  // The edited cell owns nothing; the 2000 rectangles live in columns E..N. This
  // is what the old unconditional scan of the rectangle table cost.
  let sheet = new_sheet(400, 250)
  for i in 0..<2000 {
    ignore(set_cell(sheet, 5 + i % 10, 10 + i / 10, "=SUM(B1:B2)"))
  }
  b.bench(fn() { ignore(set_cell(sheet, 0, 0, "5")) })
}

///|
test "bench: install 2000 rectangle formulas" (b : @bench.T) {
  // Opening a file, or pasting a column of SUMs. The sheet is built outside the
  // timed closure: `new_sheet` on a 100k-cell grid is its own cost (next bench),
  // and folding it in here made "paste 2000" read as ten milliseconds of work
  // when most of them were allocation.
  let sheet = new_sheet(400, 250)
  b.bench(fn() {
    for i in 0..<2000 {
      ignore(set_cell(sheet, 5 + i % 10, 10 + i / 10, "=SUM(B1:B2)"))
    }
  })
}

///|
test "bench: open a 400 x 250 sheet" (b : @bench.T) {
  // `new_sheet` allocates the sparse page tables and metadata; the six per-cell
  // columns grow lazily to the high-water row that is actually used (0.3.44).
  // This is what a 100k-cell workbook pays before anything is edited.
  b.bench(fn() { ignore(new_sheet(400, 250)) })
}

///|
test "bench: allocate 100000 Int32" (b : @bench.T) {
  // Machine-speed ruler: one dense 100k Int32 array (the old per-cell stamp
  // columns allocated at new_sheet time). The `open / alloc` ratio is portable
  // across machines.
  let sink : Array[Int32] = [0]
  let mut round = 0
  b.bench(fn() {
    round = round + 1
    let a : Array[Int32] = Array::make(100000, round)
    sink[0] = a[0]
  })
}

///|
test "bench: allocate 100000 Bool" (b : @bench.T) {
  let sink : Array[Int32] = [0]
  let mut round = 0
  b.bench(fn() {
    round = round + 1
    let a : Array[Bool] = Array::make(100000, round % 2 == 0)
    sink[0] = if a[0] { 1 } else { 0 }
  })
}

///|
test "bench: allocate 100000 Value" (b : @bench.T) {
  let sink : Array[Value] = [VBlank]
  b.bench(fn() {
    let a : Array[Value] = Array::make(100000, VBlank)
    sink[0] = a[0]
  })
}

///|
test "bench: allocate 100000 Ast option" (b : @bench.T) {
  let sink : Array[Ast?] = [None]
  b.bench(fn() {
    let a : Array[Ast?] = Array::make(100000, None)
    sink[0] = a[0]
  })
}

///|
test "bench: allocate 100000 String" (b : @bench.T) {
  let sink : Array[String] = [""]
  b.bench(fn() {
    let a : Array[String] = Array::make(100000, "")
    sink[0] = a[0]
  })
}

///|
test "bench: propagate along a 200-cell chain" (b : @bench.T) {
  let sheet = new_sheet(4, 200)
  ignore(set_cell(sheet, 0, 0, "1"))
  for r in 1..<200 {
    ignore(set_cell(sheet, 0, r, "=A\{r}+1"))
  }
  let mut writes = 0
  b.bench(fn() {
    writes = writes + 1
    ignore(set_cell(sheet, 0, 0, "\{writes + 2}"))
  })
}

///|
test "bench: a sheet holding 10000 rectangles" (b : @bench.T) {
  // The scenario ADR-0008 names as the point where the two-level bucket index
  // should be replaced by an interval tree. It exists so that decision can be made
  // from a number instead of an opinion: install 10000 rectangles, then remove one
  // of them (the cost the tombstone scheme was introduced for).
  let sheet = new_sheet(400, 250)
  b.bench(fn() {
    for i in 0..<10000 {
      // 25 rows x 25 columns of rectangles, each over two rows of column A, so the
      // column buckets are lumpy the way a real sheet's are.
      ignore(set_cell(sheet, 5 + i % 25, 10 + i / 25, "=SUM(A1:A2)"))
    }
  })
}

///|
test "bench: rewrite one rectangle on a sheet holding 10000 of them" (
  b : @bench.T,
) {
  let sheet = new_sheet(400, 250)
  for i in 0..<10000 {
    ignore(set_cell(sheet, 5 + i % 25, 10 + i / 25, "=SUM(A1:A2)"))
  }
  let mut round = 0
  b.bench(fn() {
    // Same rectangle, different text: the old one is deleted from the index and a
    // new one is installed, which is the per-keystroke cost the interval tree addresses.
    round = round + 1
    ignore(set_cell(sheet, 5, 10, "=SUM(A1:A\{2 + round % 2})"))
  })
}

///|
test "bench: full recalculation of 2000 formulas" (b : @bench.T) {
  // The control group the console compares an incremental edit against.
  let sheet = new_sheet(400, 250)
  for i in 0..<2000 {
    ignore(set_cell(sheet, 5 + i % 10, 10 + i / 10, "=SUM(B1:B2)"))
  }
  b.bench(fn() { ignore(recompute_all(sheet)) })
}

///|
test "bench: rewrite the only rectangle on a 100k-cell sheet" (b : @bench.T) {
  // The shape a normal user has: one SUM and a big grid. It used to be *slower*
  // than the 10000-rectangle sheet, because reclamation used to fire as soon as
  // the tombstones outnumbered the live rectangles — and with one live rectangle
  // that was every 64th keystroke, each paying a full-sheet rebuild.
  let sheet = new_sheet(400, 250)
  let mut round = 0
  b.bench(fn() {
    round = round + 1
    ignore(set_cell(sheet, 0, 0, "=SUM(B1:B\{2 + round % 2})"))
  })
}

///|
test "bench: paste 2000 cells carrying the same formula" (b : @bench.T) {
  // What Ctrl+V of a copied column looks like: one batch, one formula text
  // repeated. This is the path the parse memo is for — a single edit goes through
  // `set_cell` and does not touch it. Sheet built outside the closure, and the
  // cells are cleared between rounds so every round is a real install.
  let sheet = new_sheet(400, 250)
  let edits : Array[(Int32, Int32, String)] = []
  let clear : Array[(Int32, Int32, String)] = []
  for i in 0..<2000 {
    let c = 5 + i % 10
    let r = 10 + i / 10
    edits.push((c, r, "=SUM(B1:B2)"))
    clear.push((c, r, ""))
  }
  b.bench(fn() {
    ignore(set_cells(sheet, clear))
    ignore(set_cells(sheet, edits))
  })
}

///|
test "bench: same-value edit under SUM(A1:A1000)" (b : @bench.T) {
  // The early-stop check: A1 is a root, the SUM is in the affected set, and the
  // sweep has to ask "did anything in this 1000-cell rectangle change?".
  let sheet = new_sheet(2, 1001)
  ignore(set_cell(sheet, 1, 0, "=SUM(A1:A1000)"))
  for r in 0..<1000 {
    ignore(set_cell(sheet, 0, r, "1"))
  }
  b.bench(fn() { ignore(set_cell(sheet, 0, 0, "1")) })
}

///|
test "bench: same-value edit under SUM(A1:A100)" (b : @bench.T) {
  let sheet = new_sheet(2, 101)
  ignore(set_cell(sheet, 1, 0, "=SUM(A1:A100)"))
  for r in 0..<100 {
    ignore(set_cell(sheet, 0, r, "1"))
  }
  b.bench(fn() { ignore(set_cell(sheet, 0, 0, "1")) })
}

///|
test "bench: change a literal cell under SUM(A1:A1000)" (b : @bench.T) {
  // The full-recalculation path: A1 really changes, so the SUM is recomputed
  // and walks the 1000-cell rectangle in eval. Paired with the same-value edit
  // above, this splits "what DFS costs" from "what evaluation costs".
  let sheet = new_sheet(2, 1001)
  ignore(set_cell(sheet, 1, 0, "=SUM(A1:A1000)"))
  for r in 0..<1000 {
    ignore(set_cell(sheet, 0, r, "1"))
  }
  let mut writes = 0
  b.bench(fn() {
    writes = writes + 1
    ignore(set_cell(sheet, 0, 0, if writes % 2 == 0 { "1" } else { "2" }))
  })
}

///|
test "bench: paste 2000 cells carrying eight different formulas" (b : @bench.T) {
  // A mixed-formula paste (a copied block cycling through eight SUMs): the
  // one-slot parse memo never hits here, a 64-slot cache should.
  let sheet = new_sheet(400, 250)
  let edits : Array[(Int32, Int32, String)] = []
  let clear : Array[(Int32, Int32, String)] = []
  for i in 0..<2000 {
    let c = 5 + i % 10
    let r = 10 + i / 10
    let lo = 1 + i % 8
    edits.push((c, r, "=SUM(B\{lo}:B\{lo + 1})"))
    clear.push((c, r, ""))
  }
  b.bench(fn() {
    ignore(set_cells(sheet, clear))
    ignore(set_cells(sheet, edits))
  })
}

///|
test "bench: export a 512-row trace_csv" (b : @bench.T) {
  // A capped 512-row trace: what the console's report button and `--trace`
  // write out. The sweep is the edit (built once outside); the CSV is the
  // export being measured.
  let sheet = new_sheet(2, 520)
  ignore(set_cell(sheet, 0, 0, "1"))
  ignore(set_cell(sheet, 1, 0, "=A1-A1+1"))
  for r in 1..<520 {
    ignore(set_cell(sheet, 1, r, "=B\{r}+1"))
  }
  ignore(recompute_all(sheet))
  let report = set_cell(sheet, 0, 0, "5")
  b.bench(fn() { ignore(trace_csv(sheet, report)) })
}

///|
test "bench: change a literal cell under SUMIF over A1:A1000" (b : @bench.T) {
  let sheet = new_sheet(2, 1001)
  ignore(set_cell(sheet, 1, 0, "=SUMIF(A1:A1000,\">0\")"))
  for r in 0..<1000 {
    ignore(set_cell(sheet, 0, r, "1"))
  }
  let mut writes = 0
  b.bench(fn() {
    writes = writes + 1
    ignore(set_cell(sheet, 0, 0, if writes % 2 == 0 { "1" } else { "2" }))
  })
}

///|
test "bench: change a literal cell under COUNTIF over A1:A1000" (b : @bench.T) {
  let sheet = new_sheet(2, 1001)
  ignore(set_cell(sheet, 1, 0, "=COUNTIF(A1:A1000,\">0\")"))
  for r in 0..<1000 {
    ignore(set_cell(sheet, 0, r, "1"))
  }
  let mut writes = 0
  b.bench(fn() {
    writes = writes + 1
    ignore(set_cell(sheet, 0, 0, if writes % 2 == 0 { "1" } else { "2" }))
  })
}

///|
test "bench: change a literal cell under SUMIFS over A1:B1000" (b : @bench.T) {
  let sheet = new_sheet(3, 1001)
  ignore(set_cell(sheet, 2, 0, "=SUMIFS(B1:B1000,A1:A1000,\">0\")"))
  for r in 0..<1000 {
    ignore(set_cell(sheet, 0, r, "1"))
    ignore(set_cell(sheet, 1, r, "2"))
  }
  let mut writes = 0
  b.bench(fn() {
    writes = writes + 1
    ignore(set_cell(sheet, 0, 0, if writes % 2 == 0 { "1" } else { "2" }))
  })
}

///|
test "bench: change a literal cell under COUNTIFS over A1:A1000" (b : @bench.T) {
  let sheet = new_sheet(2, 1001)
  ignore(set_cell(sheet, 1, 0, "=COUNTIFS(A1:A1000,\">0\")"))
  for r in 0..<1000 {
    ignore(set_cell(sheet, 0, r, "1"))
  }
  let mut writes = 0
  b.bench(fn() {
    writes = writes + 1
    ignore(set_cell(sheet, 0, 0, if writes % 2 == 0 { "1" } else { "2" }))
  })
}

///|
test "bench: change a literal cell under PRODUCT over A1:A1000" (b : @bench.T) {
  let sheet = new_sheet(2, 1001)
  ignore(set_cell(sheet, 1, 0, "=PRODUCT(A1:A1000)"))
  for r in 0..<1000 {
    ignore(set_cell(sheet, 0, r, "1"))
  }
  let mut writes = 0
  b.bench(fn() {
    writes = writes + 1
    ignore(set_cell(sheet, 0, 0, if writes % 2 == 0 { "1" } else { "2" }))
  })
}

///|
test "bench: change a literal cell under MEDIAN over A1:A1000" (b : @bench.T) {
  let sheet = new_sheet(2, 1001)
  ignore(set_cell(sheet, 1, 0, "=MEDIAN(A1:A1000)"))
  for r in 0..<1000 {
    ignore(set_cell(sheet, 0, r, "1"))
  }
  let mut writes = 0
  b.bench(fn() {
    writes = writes + 1
    ignore(set_cell(sheet, 0, 0, if writes % 2 == 0 { "1" } else { "2" }))
  })
}

///|
test "bench: change a literal cell under CONCAT over A1:A1000" (b : @bench.T) {
  let sheet = new_sheet(2, 1001)
  ignore(set_cell(sheet, 1, 0, "=CONCAT(A1:A1000)"))
  for r in 0..<1000 {
    ignore(set_cell(sheet, 0, r, "a"))
  }
  let mut writes = 0
  b.bench(fn() {
    writes = writes + 1
    ignore(set_cell(sheet, 0, 0, if writes % 2 == 0 { "a" } else { "b" }))
  })
}

///|
test "bench: edit one input with 5000 consumers" (b : @bench.T) {
  let sheet = new_sheet(2, 5000)
  let cells : Array[(Int32, Int32, String)] = [(0, 0, "1")]
  for r in 0..<5000 {
    cells.push((1, r, "=A1+1"))
  }
  ignore(load_cells(sheet, cells))
  ignore(recompute_all(sheet))
  let mut writes = 0
  b.bench(fn() {
    writes = writes + 1
    ignore(set_cell(sheet, 0, 0, if writes % 2 == 0 { "1" } else { "2" }))
  })
}

///|
test "bench: edit one input with 5000 consumers, untraced" (b : @bench.T) {
  let sheet = new_sheet(2, 5000)
  let cells : Array[(Int32, Int32, String)] = [(0, 0, "1")]
  for r in 0..<5000 {
    cells.push((1, r, "=A1+1"))
  }
  ignore(load_cells(sheet, cells))
  ignore(recompute_all(sheet))
  let mut writes = 0
  b.bench(fn() {
    writes = writes + 1
    ignore(
      set_cell_untraced(sheet, 0, 0, if writes % 2 == 0 { "1" } else { "2" }),
    )
  })
}

///|
test "bench: dependents of A1 with 10000 rectangles in column A" (b : @bench.T) {
  // 10000 formulas spread over 1000 rows, all summing one cell in column A:
  // the column bucket holds every rectangle while only ~10 cover row 0.
  let sheet = new_sheet(11, 1000)
  let cells : Array[(Int32, Int32, String)] = [(0, 0, "1")]
  for i in 0..<10000 {
    let r = i * 37 % 1000
    cells.push((1 + i % 10, i / 10, "=SUM(A\{r + 1}:A\{r + 1})"))
  }
  ignore(load_cells(sheet, cells))
  ignore(recompute_all(sheet))
  b.bench(fn() { ignore(direct_dependents(sheet, 0, 0)) })
}

///|
test "bench: dependents of A16 with 10000 rectangles over A1" (b : @bench.T) {
  // All 10000 rectangles read A1, so they share A1's 16-row bucket but none
  // covers row 15. With the row-bucket index every one of them is inspected;
  // an interval tree prunes the whole column on `max_end < row`.
  let sheet = new_sheet(11, 1000)
  let cells : Array[(Int32, Int32, String)] = [(0, 0, "1")]
  for i in 0..<10000 {
    cells.push((1 + i % 10, i / 10, "=SUM(A1:A1)"))
  }
  ignore(load_cells(sheet, cells))
  ignore(recompute_all(sheet))
  b.bench(fn() { ignore(direct_dependents(sheet, 0, 15)) })
}

///|
test "bench: dependents of A1 with 10000 rectangles over A2" (b : @bench.T) {
  // Mirror of the one above: all rectangles start at row 1, so a query on row 0
  // has to be pruned by the subtree's `min_start`.
  let sheet = new_sheet(11, 1000)
  let cells : Array[(Int32, Int32, String)] = [(0, 0, "1")]
  for i in 0..<10000 {
    cells.push((1 + i % 10, i / 10, "=SUM(A2:A2)"))
  }
  ignore(load_cells(sheet, cells))
  ignore(recompute_all(sheet))
  b.bench(fn() { ignore(direct_dependents(sheet, 0, 0)) })
}

///|
test "bench: install 2000 wide rectangle formulas (100 columns)" (b : @bench.T) {
  // The rectangle spans A:CV (100 columns). The per-column index registered it
  // in 100 columns; the 2D index stores it once in the outer column-span node
  // and its row tree.
  let sheet = new_sheet(120, 250)
  b.bench(fn() {
    for i in 0..<2000 {
      ignore(install_cell(sheet, 5 + i % 10, 10 + i / 10, "=SUM(A1:CV2)"))
    }
  })
}

///|
test "bench: ranges overlapping A1:A10 with 10000 rectangles" (b : @bench.T) {
  // 2D rectangle overlap query over a sheet where every row is read by ten
  // formulas: the column tree has one span and the row tree 1000 intervals.
  let sheet = new_sheet(11, 1000)
  let cells : Array[(Int32, Int32, String)] = [(0, 0, "1")]
  for i in 0..<10000 {
    let r = i * 37 % 1000
    cells.push((1 + i % 10, i / 10, "=SUM(A\{r + 1}:A\{r + 1})"))
  }
  ignore(load_cells(sheet, cells))
  ignore(recompute_all(sheet))
  b.bench(fn() { ignore(ranges_overlapping(sheet, 0, 0, 0, 9)) })
}

///|
test "bench: full recalculation of a 200-cell chain" (b : @bench.T) {
  let sheet = new_sheet(4, 200)
  ignore(set_cell(sheet, 0, 0, "1"))
  for r in 1..<200 {
    ignore(set_cell(sheet, 0, r, "=A\{r}+1"))
  }
  b.bench(fn() { ignore(recompute_all(sheet)) })
}

///|
test "bench: evaluate a 200-cell chain directly (no sweep)" (b : @bench.T) {
  let sheet = new_sheet(4, 200)
  ignore(set_cell(sheet, 0, 0, "1"))
  for r in 1..<200 {
    ignore(set_cell(sheet, 0, r, "=A\{r}+1"))
  }
  ignore(recompute_all(sheet))
  let asts : Array[Ast] = []
  for r in 1..<200 {
    match sheet.formulas[r * 4] {
      Some(ast) => asts.push(ast)
      None => ()
    }
  }
  let values = sheet.values
  let cols = sheet.cols
  let dummy : Array[Value] = [VBlank]
  b.bench(fn() {
    let mut acc = 0.0
    for i in 0..<asts.length() {
      match eval_ast(asts[i], values, cols) {
        VNum(x) => acc = acc + x
        _ => ()
      }
    }
    dummy[0] = VNum(acc)
  })
}

///|
test "bench: SUM over 1000 mostly blank cells under a changed literal" (
  b : @bench.T,
) {
  let sheet = new_sheet(2, 1001)
  ignore(set_cell(sheet, 1, 0, "=SUM(A1:A1000)"))
  let mut writes = 0
  b.bench(fn() {
    writes = writes + 1
    ignore(set_cell(sheet, 0, 0, if writes % 2 == 0 { "0" } else { "1" }))
  })
}

///|
test "bench: find 1000 formula cells on a 400 x 250 sheet" (b : @bench.T) {
  // The search walks the whole materialized text column and asks both
  // channels: the source text misses, the displayed value (`0`) matches.
  // It used to lowercase every candidate into a fresh String just to call
  // `contains`; the case-insensitive scan stays allocation-free.
  let sheet = new_sheet(400, 250)
  for i in 0..<1000 {
    ignore(set_cell(sheet, 1 + i % 100, i / 100, "=A1*2"))
  }
  b.bench(fn() { ignore(find_all(sheet, "0", 10000)) })
}

///|
test "bench: open and first edit the last row of a 400 x 250 sheet" (
  b : @bench.T,
) {
  // Opening is lazy: the six per-cell columns grow to the highest row a cell
  // actually touches, so the real open cost arrives with the first edit on a
  // high row. The gate tracks both in one sample.
  b.bench(fn() {
    let sheet = new_sheet(400, 250)
    ignore(set_cell(sheet, 399, 249, "1"))
  })
}
