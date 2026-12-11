// Engine benchmarks: `moon bench cutoff` runs these.
//
// They need no Node, no browser and no network, which is the point. The numbers
// on the performance page used to be reproducible only through
// `scripts/bench.mjs`, so a reviewer without a JavaScript toolchain had to take
// them on trust. Every benchmark builds its own sheet, so the order they run in
// cannot change what they measure.

///|
test "bench: edit a literal cell on a 400 x 250 sheet" (b : @bench.T) {
  let sheet = new_sheet(400, 250)
  b.bench(fn() { ignore(set_cell(sheet, 199, 199, "1")) })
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
  // Opening a file, or pasting a column of SUMs.
  b.bench(fn() {
    let sheet = new_sheet(400, 250)
    for i in 0..<2000 {
      ignore(set_cell(sheet, 5 + i % 10, 10 + i / 10, "=SUM(B1:B2)"))
    }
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
    // Same rectangle, different text: the old one is tombstoned and a new one is
    // installed, which is the per-keystroke cost the interval tree would address.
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
  // than the 10000-rectangle sheet, because reclamation fires as soon as the
  // tombstones outnumber the live rectangles — and with one live rectangle that
  // is every 64th keystroke, each paying a full-sheet rebuild.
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
  // `set_cell` and does not touch it.
  b.bench(fn() {
    let sheet = new_sheet(400, 250)
    let edits : Array[(Int32, Int32, String)] = []
    for i in 0..<2000 {
      edits.push((5 + i % 10, 10 + i / 10, "=SUM(B1:B2)"))
    }
    ignore(set_cells(sheet, edits))
  })
}
