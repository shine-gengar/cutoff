// The incremental engine.
//
// Three ideas carry the performance story, and each one is visible in the
// report the UI renders:
//
//   1. Range dependencies are first class. `SUM(A1:A1000)` is one rectangle,
//      indexed by column, so an edit asks "which rectangles cover this cell?"
//      instead of touching a thousand edges.
//   2. Recalculation is demand ordered: a DFS over the *affected subgraph*
//      produces a topological order, and Tarjan-style path colouring finds
//      cycles without a second pass over the whole sheet.
//   3. Early cutoff: after recomputing a cell, if the value is unchanged the
//      sweep stops there. Everything downstream is marked skipped instead of
//      recomputed. This is the Salsa/Bazel trick, applied to a spreadsheet.

///|
/// Why a cell took part in a sweep: the edited cell itself, a cell whose input
/// changed, a cell left alone because its value did not change, or a cycle.
pub enum TraceWhy {
  TRoot
  TInput
  TCutoff
  TCycle
}

///|
/// Stable English name for a `TraceWhy`: `root`, `input_changed`, `cutoff`, `cycle`.
pub fn trace_why_name(w : TraceWhy) -> String {
  match w {
    TRoot => "root"
    TInput => "input_changed"
    TCutoff => "cutoff"
    TCycle => "cycle"
  }
}

///|
/// One cell of a sweep, with the reason it was visited.
pub struct TraceEntry {
  cell : Int32
  why : TraceWhy
}

///|
/// The sweep's per-cell trace with structured `TraceWhy` reasons (the rows
/// `trace_csv` formats as text), copied so callers cannot mutate the report.
pub fn trace_entries(report : RecalcReport) -> Array[TraceEntry] {
  let out : Array[TraceEntry] = []
  out.reserve_capacity(report.trace.length())
  for e in report.trace {
    out.push(e)
  }
  out
}

///|
/// What one recalculation did: four counters (`visited`, `recomputed`, `skipped`,
/// `changed`), the per-cell trace, and the parse error if the edit did not parse.
pub struct RecalcReport {
  mut visited : Int32
  mut recomputed : Int32
  mut skipped : Int32
  mut changed : Int32
  mut cycles : Int32
  trace : Array[TraceEntry]
  changed_cells : Array[Int32]
  parse_msg : String
  parse_pos : Int32
  gen : Int32
  full : Bool
  // False when the caller asked for no per-cell trace (`set_cell_untraced`):
  // `trace_truncated` is then false instead of calling the empty trace a prefix.
  trace_on : Bool
}

///|
/// Show prints the counters and trace size directly, so `println(set_name(...))`
/// and `println(set_cell(...))` work without a hand-written `match`.
pub impl Show for RecalcReport with fn output(self, logger) {
  logger.write_string(
    "RecalcReport{visited=\{self.visited}, recomputed=\{self.recomputed}, skipped=\{self.skipped}, changed=\{self.changed}, cycles=\{self.cycles}, trace_rows=\{self.trace.length()}, parse_msg=\"\{self.parse_msg}\", parse_pos=\{self.parse_pos}, gen=\{self.gen}, full=\{self.full}, trace_on=\{self.trace_on}}",
  )
}

///|
/// A range dependency as one rectangle (`c1,r1`–`c2,r2`) pointing at `target`,
/// instead of one edge per cell in the range.
pub struct RangeDep {
  target : Int32
  c1 : Int32
  r1 : Int32
  c2 : Int32
  r2 : Int32
}

///|
/// Numbers about the engine's own bookkeeping, for the console's self-check
/// panel: how many rectangles the indexes hold and how lumpy the column buckets
/// are. Every field is a value the engine can report in O(active buckets), so
/// reading them does not disturb what it is measuring.
pub struct SheetStats {
  // Live rectangles held by the indexes.
  ranges : Int32
  // Largest number of rectangles in one column bucket.
  max_bucket : Int32
  // Non-empty column buckets (nodes of the column interval tree).
  buckets : Int32
  gen : Int32
  // Recomputed cells since this sheet was built.
  recomputes : Int32
}

///|
/// A workbook: the values, the source text of every cell, the dependency edges
/// and the two range indexes.
pub struct Sheet {
  cols : Int32
  rows : Int32
  n : Int32
  values : Array[Value]
  formulas : Array[Ast?]
  texts : Array[String]
  // Names over rectangles, keyed upper-case. Substituted into a cell's text
  // before the parser runs, so nothing downstream of the parser knows about
  // them; see `names.mbt`.
  names : Map[String, (Int32, Int32, Int32, Int32)]
  fwd : Paged[Array[Int32]?]
  bwd : Paged[Array[Int32]?]
  ranges : Array[RangeDep]
  // 2D rectangle index: a column interval tree whose nodes group identical
  // column spans and each hold a row interval tree. A rectangle is stored once
  // regardless of its width; a point lookup walks the outer tree and queries the
  // row tree of every column node covering the queried column.
  priv col_tree : ColTree
  // Per-slot bookkeeping for direct removal: the column bucket, the interval
  // node inside its row tree, and the position in that node's `slots`.
  priv slot_col_node : Array[Int32]
  priv slot_node : Array[Int32]
  priv slot_pos : Array[Int32]
  priv free_slots : Array[Int32]
  priv mut live_ranges : Int32
  // Reverse index: cell -> intrusive linked list of the slot ids it owns.
  // `ranges_head`/`ranges_tail` hold the ends, links live in `slot_next_owned`.
  priv ranges_head : Paged[Int32]
  priv ranges_tail : Paged[Int32]
  priv slot_next_owned : Array[Int32]
  // Scratch list for `dependents_of` queries (not reentrant; cleared per call).
  priv query_slots : Array[Int32]
  // Reusable sweep scratch arrays, cleared at the start of each sweep.
  priv sweep_roots : Array[Int32]
  priv sweep_affected : Array[Int32]
  priv sweep_order : Array[Int32]
  priv sweep_queue : Array[Int32]
  priv sweep_stack : Array[Int32]
  priv sweep_modes : Array[Int32]
  priv sweep_poss : Array[Int32]
  priv sweep_rows : Array[Int32]
  priv sweep_cols : Array[Int32]
  priv sweep_deps : Array[Int32]
  // Scratch reference lists for `install_cell_with` (cleared before each collect).
  priv install_cells_scratch : Array[(Int32, Int32)]
  priv install_rects_scratch : Array[(Int32, Int32, Int32, Int32)]
  // Cells whose `formulas` slot has ever been set (it never returns to None).
  // `recompute_all` walks this list instead of scanning all `n` cells.
  priv installed_cells : Array[Int32]
  // Count of non-blank values per 256-cell page of `values`. A top-level
  // `SUM(range)` skips all-blank pages: a sparse column sums without touching
  // every blank cell.
  priv value_page_nonblank : Array[Int32]
  // `seen` packs the sweep generation (high bits) and the DFS colour (low two
  // bits: 0 = affected but unvisited, 1 = on the path, 2 = finished; during the
  // sweep, 3 marks a direct dependent of a cell that changed this sweep), so a
  // sheet does not need a separate `state` array. `changed_gen` is folded into
  // `root_gen` below: packing removes two n-cell arrays from `new_sheet`
  // without turning hot single-word reads into paged lookups (paging them
  // pushed propagation / 5000-consumer edits to 120-143% on bench-gate).
  seen : Array[Int32]
  // Per-column watermark of the rows whose value changed in this generation:
  // `changed_col_stamp[c] == gen` means `changed_row_min[c]..changed_row_max[c]`
  // brackets every changed row in column `c`. `any_range_precedent_changed`
  // answers a column range in O(width) instead of walking its area — the cost
  // a keystroke under a `SUM(A1:A1000)` used to pay.
  changed_col_stamp : Array[Int32]
  changed_row_min : Array[Int32]
  changed_row_max : Array[Int32]
  // Per-column bracket of the cells in this sweep's affected set: a column with
  // `aff_col_stamp[c] == gen` has every affected row between `aff_row_min[c]`
  // and `aff_row_max[c]`. `dfs_order` uses it to skip rectangle cells that are
  // neither affected nor cyclic (one cell in a 1000-cell SUM range).
  priv aff_col_stamp : Array[Int32]
  priv aff_row_min : Array[Int32]
  priv aff_row_max : Array[Int32]
  in_cycle : Array[Bool]
  // `root_gen` packs the sweep generation (high bits) with two flags: bit 0 =
  // root of this sweep, bit 1 = value changed this sweep. One word answers
  // both questions, and `new_sheet` allocates one fewer n-cell array.
  root_gen : Array[Int32]
  mut gen : Int32
  mut total_recomputes : Int32
  priv mut cycle_count : Int32
  // A 64-slot direct-mapped memo from expanded text to AST: `parse_keys[slot]
  // == text` means the cached AST is this text's parse. A paste installs the
  // same formula many times (one slot covers that) and a copied block cycles
  // through a handful of formulas (64 slots cover that). Conflicts overwrite;
  // the AST is immutable, so sharing it is safe.
  parse_keys : Array[String]
  parse_asts : Array[Ast?]
  // Last expanded text parsed (private one-slot fast path before the 64-slot
  // memo): a paste of 2000 identical formulas hits this string compare instead
  // of hashing the same text 2000 times.
  priv mut parse_last_text : String
  priv mut parse_last_ast : Ast?
}

///|
const TRACE_CAP : Int32 = 512

///|
/// Number of slots in the per-sheet parse memo (see `parse_for_install`).
const PARSE_CACHE_SLOTS : Int32 = 64

///|
/// A sheet is capped by total cells rather than by side length: a long thin
/// sheet (a 5000-deep dependency chain) stays legal, a 4096 x 4096 square does
/// not. The cap lives here rather than in the string protocol so that every
/// constructor path shares it — including the console's CSV import and the
/// workbook it restores from localStorage.
const MAX_CELLS : Int32 = 262144

///|
fn clamp_shape(cols : Int32, rows : Int32) -> (Int32, Int32) {
  let c = if cols < 1 { 1 } else if cols > 65535 { 65535 } else { cols }
  let r0 = if rows < 1 { 1 } else if rows > 65535 { 65535 } else { rows }
  if c.to_double() * r0.to_double() <= MAX_CELLS.to_double() {
    (c, r0)
  } else {
    let r = MAX_CELLS / c
    (c, if r < 1 { 1 } else { r })
  }
}

///|
/// Allocates a sheet. The shape is clamped to `MAX_CELLS` first, so no caller —
/// the console's CSV import and localStorage restore included — can ask for an
/// unbounded table.
pub fn new_sheet(cols : Int32, rows : Int32) -> Sheet {
  let shape = clamp_shape(cols, rows)
  let c = shape.0
  let r = shape.1
  let n = c * r
  let fwd : Paged[Array[Int32]?] = new_paged(n, None)
  let bwd : Paged[Array[Int32]?] = new_paged(n, None)

  Sheet::{
    cols: c,
    rows: r,
    n,
    // Per-cell columns grow lazily to the high-water row that is actually
    // installed or referenced (`ensure_hw_row`); untouched trailing rows are
    // never allocated. Lengths stay whole rows so `rows_of` keeps working.
    values: [],
    formulas: [],
    texts: [],
    names: Map([]),
    fwd,
    bwd,
    ranges: [],
    col_tree: { root: -1, nodes: [], free_nodes: [], },
    slot_col_node: [],
    slot_node: [],
    slot_pos: [],
    free_slots: [],
    live_ranges: 0,
    ranges_head: new_paged(n, -1),
    ranges_tail: new_paged(n, -1),
    slot_next_owned: [],
    query_slots: [],
    sweep_roots: [],
    sweep_affected: [],
    sweep_order: [],
    sweep_queue: [],
    sweep_stack: [],
    sweep_modes: [],
    sweep_poss: [],
    sweep_rows: [],
    sweep_cols: [],
    sweep_deps: [],
    install_cells_scratch: [],
    install_rects_scratch: [],
    installed_cells: [],
    value_page_nonblank: Array::make((n + PAGED_PAGE - 1) / PAGED_PAGE, 0),
    seen: [],
    changed_col_stamp: Array::make(c, 0),
    changed_row_min: Array::make(c, 0),
    changed_row_max: Array::make(c, -1),
    aff_col_stamp: Array::make(c, 0),
    aff_row_min: Array::make(c, 0),
    aff_row_max: Array::make(c, -1),
    in_cycle: [],
    root_gen: [],
    gen: 0,
    total_recomputes: 0,
    cycle_count: 0,
    parse_keys: Array::make(PARSE_CACHE_SLOTS, ""),
    parse_asts: Array::make(PARSE_CACHE_SLOTS, None),
    parse_last_text: "",
    parse_last_ast: None,
  }
}

///|
/// Grow a dense column to `need` entries, reserving capacity geometrically so a
/// sequence of row-by-row installs stays amortized linear.
fn[T] grow_col(arr : Array[T], need : Int32, default : T) -> Unit {
  let have = arr.length()
  if need > have {
    if need > arr.capacity() {
      let mut next = if arr.capacity() > 0 { arr.capacity() } else { 16 }
      while next < need {
        next = next * 2
      }
      arr.reserve_capacity(next)
    }
    arr.resize(need, default)
  }
}

///|
/// Grow the six per-cell columns so row `row` (inclusive) exists. The lengths
/// stay a whole number of rows, so `values.length() / cols` is the materialized
/// row count the evaluator sees in `rows_of`, while untouched trailing rows are
/// never allocated.
fn ensure_hw_row(sheet : Sheet, row : Int32) -> Unit {
  if row < 0 {
    return
  }
  let r = if row >= sheet.rows { sheet.rows - 1 } else { row }
  let need = (r + 1) * sheet.cols
  if need <= sheet.values.length() {
    return
  }
  grow_col(sheet.values, need, VBlank)
  grow_col(sheet.formulas, need, None)
  grow_col(sheet.texts, need, "")
  grow_col(sheet.seen, need, 0)
  grow_col(sheet.root_gen, need, 0)
  grow_col(sheet.in_cycle, need, false)
}

///|
/// Largest in-sheet row referenced by a formula's direct refs and rectangles
/// (clamped to the sheet; out-of-sheet refs never index the value columns).
fn refs_max_row(
  sheet : Sheet,
  cells : Array[(Int32, Int32)],
  rects : Array[(Int32, Int32, Int32, Int32)],
) -> Int32 {
  let cols = sheet.cols
  let rows = sheet.rows
  let mut max_row = -1
  for k in 0..<cells.length() {
    let c = cells[k].0
    let r = cells[k].1
    if c >= 0 && c < cols && r >= 0 && r < rows && r > max_row {
      max_row = r
    }
  }
  for k in 0..<rects.length() {
    let raw = rects[k]
    let lo_c = if raw.0 < raw.2 { raw.0 } else { raw.2 }
    let hi_c = if raw.0 < raw.2 { raw.2 } else { raw.0 }
    let lo_r = if raw.1 < raw.3 { raw.1 } else { raw.3 }
    let hi_r = if raw.1 < raw.3 { raw.3 } else { raw.1 }
    if lo_c < cols && hi_c >= 0 && lo_r < rows && hi_r >= 0 {
      let r = if hi_r >= rows { rows - 1 } else { hi_r }
      if r > max_row {
        max_row = r
      }
    }
  }
  max_row
}

///|
/// Value of cell index `i` when the high-water columns may not have reached it:
/// an absent trailing cell is blank (or empty text).
fn value_at_index(sheet : Sheet, i : Int32) -> Value {
  if i >= 0 && i < sheet.values.length() {
    sheet.values[i]
  } else {
    VBlank
  }
}

///|
fn text_at_index(sheet : Sheet, i : Int32) -> String {
  if i >= 0 && i < sheet.texts.length() {
    sheet.texts[i]
  } else {
    ""
  }
}

///|
fn idx_of(sheet : Sheet, col : Int32, row : Int32) -> Int32? {
  cell_index(col, row, sheet.cols, sheet.rows)
}

///|
/// The computed value of a cell; blank for an empty one.
pub fn value_at(sheet : Sheet, col : Int32, row : Int32) -> Value {
  match idx_of(sheet, col, row) {
    Some(i) => value_at_index(sheet, i)
    None => VErr(ERef)
  }
}

///|
/// Reads a cell addressed as A1 (`"C1"`). Invalid or out-of-sheet addresses
/// return `VErr(ERef)`, same as `value_at`.
pub fn value_a1(sheet : Sheet, cell : String) -> Value {
  match parse_cell_name(cell) {
    Some(pos) => value_at(sheet, pos.0, pos.1)
    None => VErr(ERef)
  }
}

///|
/// The source text of a cell: a formula (starting with `=`) or a literal.
pub fn text_at(sheet : Sheet, col : Int32, row : Int32) -> String {
  match idx_of(sheet, col, row) {
    Some(i) => text_at_index(sheet, i)
    None => ""
  }
}

///|
fn empty_report() -> RecalcReport {
  RecalcReport::{
    visited: 0,
    recomputed: 0,
    skipped: 0,
    changed: 0,
    cycles: 0,
    trace: [],
    changed_cells: [],
    parse_msg: "",
    parse_pos: 0,
    gen: 0,
    full: false,
    trace_on: true,
  }
}

///|
/// Removes every occurrence of `v` from `a` in place, keeping order. Clearing
/// a formula's direct edges used to allocate a fresh fwd array per precedent.
fn remove_from(a : Array[Int32], v : Int32) -> Unit {
  let mut w = 0
  for r in 0..<a.length() {
    let x = a[r]
    if x != v {
      if w != r {
        a[w] = x
      }
      w = w + 1
    }
  }
  while a.length() > w {
    ignore(a.pop())
  }
}

///|
fn add_fwd(sheet : Sheet, src : Int32, target : Int32) -> Unit {
  match sheet.fwd[src] {
    Some(list) => list.push(target)
    None => {
      let fresh : Array[Int32] = [target]
      sheet.fwd[src] = Some(fresh)
    }
  }
}

///|
fn add_bwd(sheet : Sheet, target : Int32, src : Int32) -> Unit {
  match sheet.bwd[target] {
    Some(list) => list.push(src)
    None => {
      let fresh : Array[Int32] = [src]
      sheet.bwd[target] = Some(fresh)
    }
  }
}

///|
/// Drops every outgoing dependency previously contributed by `cell`. Both halves
/// are proportional to *this cell's own* dependency count, never to the size of
/// the sheet or of the rectangle table: direct edges are removed through
/// `bwd[cell]`, rectangles through the intrusive list at `ranges_head[cell]`.
///
/// Rectangles are deleted in place: the slot leaves its interval node (a
/// swap-remove keeps `slot_pos` valid), an emptied interval node is rotated out
/// of its treap, and the slot id returns to `free_slots` for reuse. There are no
/// tombstones and no compaction pass.
fn clear_deps(sheet : Sheet, cell : Int32) -> Unit {
  let bwd = sheet.bwd
  let fwd = sheet.fwd
  match bwd[cell] {
    None => ()
    Some(list) => {
      for k in 0..<list.length() {
        let src = list[k]
        match fwd[src] {
          Some(dependents) => remove_from(dependents, cell)
          None => ()
        }
      }
      bwd[cell] = None
    }
  }
  let mut ri = sheet.ranges_head[cell]
  if ri >= 0 {
    sheet.ranges_head[cell] = -1
    sheet.ranges_tail[cell] = -1
    let slot_next_owned = sheet.slot_next_owned
    while ri >= 0 {
      let next = slot_next_owned[ri]
      remove_range_slot(sheet, ri)
      ri = next
    }
  }
}

///|
test "engine basics and cutoff" {
  let sheet = new_sheet(6, 4)
  ignore(set_cell(sheet, 0, 0, "1"))
  ignore(set_cell(sheet, 0, 1, "=A1*2"))
  ignore(set_cell(sheet, 0, 2, "=A2*2"))
  ignore(set_cell(sheet, 0, 3, "=A3*2"))
  assert_true(value_eq(value_at(sheet, 0, 3), VNum(8.0)))
  // Editing A1 changes A2, A3 and A4.
  let r1 = set_cell(sheet, 0, 0, "2")
  assert_eq(r1.recomputed, 4)
  assert_true(value_eq(value_at(sheet, 0, 3), VNum(16.0)))
  // Editing a cell nothing depends on costs one recompute.
  let r2 = set_cell(sheet, 4, 0, "7")
  assert_eq(r2.recomputed, 1)
  assert_eq(r2.visited, 1)
}

///|
test "engine cutoff stops downstream work" {
  let sheet = new_sheet(8, 8)
  ignore(set_cell(sheet, 0, 0, "10"))
  // B1 always evaluates to 5 no matter what A1 is.
  ignore(set_cell(sheet, 1, 0, "=A1-A1+5"))
  ignore(set_cell(sheet, 2, 0, "=B1+1"))
  ignore(set_cell(sheet, 3, 0, "=C1+1"))
  let report = set_cell(sheet, 0, 0, "42")
  // A1 and B1 recompute; B1's value is unchanged, so C1 and D1 are skipped.
  assert_eq(report.visited, 4)
  assert_eq(report.recomputed, 2)
  assert_eq(report.skipped, 2)
  assert_true(value_eq(value_at(sheet, 3, 0), VNum(7.0)))
}

///|
test "engine cycles become #CYCLE!" {
  let sheet = new_sheet(4, 4)
  ignore(set_cell(sheet, 0, 0, "=A2"))
  ignore(set_cell(sheet, 0, 1, "=A1"))
  assert_true(value_eq(value_at(sheet, 0, 0), VErr(ECycle)))
  assert_true(value_eq(value_at(sheet, 0, 1), VErr(ECycle)))
  // Breaking the cycle restores numbers.
  ignore(set_cell(sheet, 0, 1, "3"))
  assert_true(value_eq(value_at(sheet, 0, 0), VNum(3.0)))
}

///|
test "engine range dependency index" {
  let sheet = new_sheet(4, 6)
  for r in 0..<5 {
    ignore(set_cell(sheet, 0, r, "\{r + 1}"))
  }
  ignore(set_cell(sheet, 1, 0, "=SUM(A1:A5)"))
  assert_true(value_eq(value_at(sheet, 1, 0), VNum(15.0)))
  let report = set_cell(sheet, 0, 2, "100")
  assert_true(value_eq(value_at(sheet, 1, 0), VNum(112.0)))
  assert_eq(report.visited, 2)
}
