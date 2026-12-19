// The sweep must visit exactly the cells a graph walk would: the roots plus
// everything downstream of them, and nothing else.
//
// The differential tests compare *values*, which stay right even when the engine
// recomputes cells it did not have to — so "incremental means only the affected
// subgraph" had no test of its own until this file. Recomputing a cell that did
// not need it is not a correctness bug, but it is the whole performance claim,
// and nothing would have gone red if a change widened the affected set.

///|
/// The naive closure of `roots`: the roots themselves plus every cell that can
/// reach one, to a fixpoint. Deliberately dumb — it reads `precedent_list`, the
/// same edges the sweep orders, and nothing else.
fn closure_size(sheet : Sheet, roots : Array[Int32]) -> Int32 {
  let inside : Map[Int32, Bool] = Map([])
  for r in roots {
    inside[r] = true
  }
  let mut grew = true
  while grew {
    grew = false
    for i in 0..<sheet.n {
      if inside.get(i) is None && text_at_index(sheet, i).length() > 0 {
        for p in precedent_list(sheet, i) {
          if inside.get(p) is Some(true) {
            inside[i] = true
            grew = true
            break
          }
        }
      }
    }
  }
  inside.length()
}

///|
test "a sweep visits exactly the closure of its roots" {
  for seed in [7, 31, 20261212] {
    let (texts, edits) = gen_corpus(6, 6, seed, 12)
    let sheet = new_sheet(6, 6)
    let cells : Array[(Int32, Int32, String)] = []
    for i in 0..<texts.length() {
      cells.push((i % 6, i / 6, texts[i]))
    }
    ignore(load_cells(sheet, cells))
    ignore(recompute_all(sheet))
    for e in edits {
      let (col, row, text) = e
      let report = set_cell(sheet, col, row, text)
      // `visited` is the affected set, roots included: the same thing the
      // closure walk computes on the graph the edit just changed.
      assert_eq(report.visited, closure_size(sheet, [row * 6 + col]))
      // And the trace is the whole sweep unless its cap was reached.
      assert_true(
        trace_truncated(report) || report.trace.length() == report.visited,
      )
    }
  }
}
