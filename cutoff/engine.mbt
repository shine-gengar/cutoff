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
/// One distinct row interval at a column bucket. Nodes are keyed by `(r1, r2)`;
/// every rectangle with that same row range in the bucket shares the node, with
/// its slot ids in `slots`. `max_end` bounds the subtree's right end so a point
/// query prunes whole subtrees. An empty node is removed and its array index is
/// reused through `free_nodes`.
priv struct RangeNode {
  r1 : Int32
  r2 : Int32
  mut max_end : Int32
  mut left : Int32
  mut right : Int32
  mut parent : Int32
  prio : Int32
  slots : Array[Int32]
}

///|
/// One column bucket's row interval tree over slots in `Sheet.ranges`.
/// `root == -1` means empty; `range_nodes` drops the tree once `count` hits 0.
priv struct RangeTree {
  mut root : Int32
  mut count : Int32
  nodes : Array[RangeNode]
  free_nodes : Array[Int32]
}

///|
/// One distinct column span in the outer interval tree. Nodes are keyed by
/// `(c1, c2)`; every rectangle with that same column span shares the node and
/// lives in its row interval tree `tree`. Keyed by `c1`, augmented with
/// `max_c2`, so a point query prunes subtrees whose column spans end early.
priv struct ColNode {
  c1 : Int32
  c2 : Int32
  mut max_c2 : Int32
  mut left : Int32
  mut right : Int32
  mut parent : Int32
  prio : Int32
  tree : RangeTree
}

///|
/// The outer (column-axis) interval tree over `ColNode`s.
priv struct ColTree {
  mut root : Int32
  nodes : Array[ColNode]
  free_nodes : Array[Int32]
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
/// Deletes live rectangle slot `ri` from the 2D index and returns its id to the
/// free list.
fn remove_range_slot(sheet : Sheet, ri : Int32) -> Unit {
  let slot_col_node = sheet.slot_col_node
  let slot_node = sheet.slot_node
  let slot_pos = sheet.slot_pos
  let cnode = slot_col_node[ri]
  if cnode >= 0 {
    let tree = sheet.col_tree.nodes[cnode].tree
    let rnodes = tree.nodes
    let tni = slot_node[ri]
    let pos = slot_pos[ri]
    if tni >= 0 && tni < rnodes.length() {
      let slots = rnodes[tni].slots
      if pos >= 0 && pos < slots.length() {
        let last_idx = slots.length() - 1
        if pos != last_idx {
          let moved = slots[last_idx]
          slots[pos] = moved
          slot_pos[moved] = pos
        }
        ignore(slots.pop())
        if slots.length() == 0 {
          range_tree_delete(tree, tni)
        }
        tree.count = tree.count - 1
        if tree.count == 0 {
          col_tree_delete(sheet, cnode)
        }
      }
    }
  }
  sheet.ranges[ri] = blank_range()
  slot_col_node[ri] = -1
  slot_node[ri] = -1
  slot_pos[ri] = -1
  sheet.slot_next_owned[ri] = -1
  sheet.free_slots.push(ri)
  sheet.live_ranges = sheet.live_ranges - 1
}

///|
/// Takes a slot id from `free_slots` or appends a fresh slot to the parallel
/// arrays. The caller fills `ranges[ri]` and increments `live_ranges`.
fn alloc_range_slot(sheet : Sheet) -> Int32 {
  let free_slots = sheet.free_slots
  if free_slots.length() > 0 {
    let ri = free_slots.pop().unwrap_or(-1)
    sheet.slot_col_node[ri] = -1
    sheet.slot_node[ri] = -1
    sheet.slot_pos[ri] = -1
    sheet.slot_next_owned[ri] = -1
    ri
  } else {
    let ri = sheet.ranges.length()
    sheet.ranges.push(blank_range())
    sheet.slot_col_node.push(-1)
    sheet.slot_node.push(-1)
    sheet.slot_pos.push(-1)
    sheet.slot_next_owned.push(-1)
    ri
  }
}

///|
/// A free slot's placeholder. `target` is negative; no index holds it.
fn blank_range() -> RangeDep {
  RangeDep::{ target: -1, c1: 0, r1: 0, c2: 0, r2: 0, }
}

///|
/// Deterministic pseudo-random priority for slot `slot`: a hashed LCG with the
/// high bits folded back in. Treaps only need spread-out priorities, and
/// deriving them from the slot keeps the tree shape stable across runs and
/// rebuilds. (A plain xorshift over sequential slots is monotonic in the high
/// bits, which builds a chain for rectangles that all start on the same row.)
fn range_priority(slot : Int32) -> Int32 {
  let mut x = (slot * 1103515245 + 12345) & 0x7fffffff
  x = x ^ (x >> 16)
  x = (x * 1103515245 + 12345) & 0x7fffffff
  x = x ^ (x >> 16)
  x
}

///|
/// Recomputes the subtree's right bound from the node and its children.
fn range_node_refresh(nodes : Array[RangeNode], idx : Int32) -> Unit {
  let mut mx = nodes[idx].r2
  let l = nodes[idx].left
  if l >= 0 && nodes[l].max_end > mx {
    mx = nodes[l].max_end
  }
  let r = nodes[idx].right
  if r >= 0 && nodes[r].max_end > mx {
    mx = nodes[r].max_end
  }
  nodes[idx].max_end = mx
}

///|
/// Links freshly appended node `idx` under `parent` and restores heap order and
/// `max_end` bounds with iterative rotations. The upward `max_end` walk stops
/// as soon as an ancestor already covers `r2`.
fn range_tree_finish_insert(
  tree : RangeTree,
  idx : Int32,
  parent : Int32,
  attach_left : Bool,
) -> Unit {
  let nodes = tree.nodes
  if parent < 0 {
    tree.root = idx
  } else if attach_left {
    nodes[parent].left = idx
  } else {
    nodes[parent].right = idx
  }
  let child = idx
  let mut p = parent
  while p >= 0 && nodes[child].prio < nodes[p].prio {
    let gp = nodes[p].parent
    if nodes[p].left == child {
      let a = nodes[child].right
      nodes[p].left = a
      if a >= 0 {
        nodes[a].parent = p
      }
      nodes[child].right = p
    } else {
      let a = nodes[child].left
      nodes[p].right = a
      if a >= 0 {
        nodes[a].parent = p
      }
      nodes[child].left = p
    }
    nodes[p].parent = child
    nodes[child].parent = gp
    if gp < 0 {
      tree.root = child
    } else if nodes[gp].left == p {
      nodes[gp].left = child
    } else {
      nodes[gp].right = child
    }
    range_node_refresh(nodes, p)
    range_node_refresh(nodes, child)
    p = gp
  }
  let r2 = nodes[idx].r2
  let mut up = nodes[idx].parent
  while up >= 0 && nodes[up].max_end < r2 {
    nodes[up].max_end = r2
    up = nodes[up].parent
  }
}

///|
/// Adds slot `ri` for interval `(r1, r2)` to `tree`, returning the interval
/// node index and the slot's position inside its `slots`. A rectangle with the
/// same interval as an existing node only appends its slot (the common case
/// when a formula is pasted or filled); a new interval gets a treap node.
fn range_tree_add(
  tree : RangeTree,
  r1 : Int32,
  r2 : Int32,
  ri : Int32,
  prio : Int32,
) -> (Int32, Int32) {
  let nodes = tree.nodes
  tree.count = tree.count + 1
  let mut cur = tree.root
  let mut parent = -1
  let mut attach_left = false
  while cur >= 0 {
    let cr1 = nodes[cur].r1
    let cr2 = nodes[cur].r2
    if r1 == cr1 && r2 == cr2 {
      let pos = nodes[cur].slots.length()
      nodes[cur].slots.push(ri)
      return (cur, pos)
    }
    parent = cur
    if r1 < cr1 || (r1 == cr1 && r2 < cr2) {
      attach_left = true
      cur = nodes[cur].left
    } else {
      attach_left = false
      cur = nodes[cur].right
    }
  }
  let idx = if tree.free_nodes.length() > 0 {
    let reused = tree.free_nodes.pop().unwrap_or(-1)
    nodes[reused] = RangeNode::{
      r1,
      r2,
      max_end: r2,
      left: -1,
      right: -1,
      parent,
      prio,
      slots: [ri],
    }
    reused
  } else {
    let fresh = nodes.length()
    nodes.push(RangeNode::{
      r1,
      r2,
      max_end: r2,
      left: -1,
      right: -1,
      parent,
      prio,
      slots: [ri],
    })
    fresh
  }
  range_tree_finish_insert(tree, idx, parent, attach_left)
  (idx, 0)
}

///|
/// Rotates interval node `idx` down until it is a leaf, unlinks it, refreshes
/// the `max_end` path upward (deletion can lower it), and recycles the index.
fn range_tree_delete(tree : RangeTree, idx : Int32) -> Unit {
  let nodes = tree.nodes
  let cur = idx
  while nodes[cur].left >= 0 || nodes[cur].right >= 0 {
    let l = nodes[cur].left
    let r = nodes[cur].right
    let rotate_right = if r < 0 {
      true
    } else if l < 0 {
      false
    } else {
      nodes[l].prio < nodes[r].prio
    }
    let gp = nodes[cur].parent
    if rotate_right {
      let child = l
      let a = nodes[child].right
      nodes[cur].left = a
      if a >= 0 {
        nodes[a].parent = cur
      }
      nodes[child].right = cur
      nodes[cur].parent = child
      nodes[child].parent = gp
      if gp < 0 {
        tree.root = child
      } else if nodes[gp].left == cur {
        nodes[gp].left = child
      } else {
        nodes[gp].right = child
      }
      range_node_refresh(nodes, cur)
      range_node_refresh(nodes, child)
    } else {
      let child = r
      let a = nodes[child].left
      nodes[cur].right = a
      if a >= 0 {
        nodes[a].parent = cur
      }
      nodes[child].left = cur
      nodes[cur].parent = child
      nodes[child].parent = gp
      if gp < 0 {
        tree.root = child
      } else if nodes[gp].left == cur {
        nodes[gp].left = child
      } else {
        nodes[gp].right = child
      }
      range_node_refresh(nodes, cur)
      range_node_refresh(nodes, child)
    }
  }
  let p = nodes[cur].parent
  if p < 0 {
    tree.root = -1
  } else if nodes[p].left == cur {
    nodes[p].left = -1
  } else {
    nodes[p].right = -1
  }
  let mut up = p
  while up >= 0 {
    range_node_refresh(nodes, up)
    up = nodes[up].parent
  }
  nodes[cur] = RangeNode::{
    r1: 0,
    r2: 0,
    max_end: 0,
    left: -1,
    right: -1,
    parent: -1,
    prio: 0,
    slots: [],
  }
  tree.free_nodes.push(cur)
}

///|

///|
/// Recomputes the subtree's right column bound from the node and its children.
fn col_node_refresh(nodes : Array[ColNode], idx : Int32) -> Unit {
  let mut mx = nodes[idx].c2
  let l = nodes[idx].left
  if l >= 0 && nodes[l].max_c2 > mx {
    mx = nodes[l].max_c2
  }
  let r = nodes[idx].right
  if r >= 0 && nodes[r].max_c2 > mx {
    mx = nodes[r].max_c2
  }
  nodes[idx].max_c2 = mx
}

///|
/// Links freshly appended column node `idx` under `parent` and restores heap
/// order and `max_c2` bounds with iterative rotations.
fn col_tree_finish_insert(
  tree : ColTree,
  idx : Int32,
  parent : Int32,
  attach_left : Bool,
) -> Unit {
  let nodes = tree.nodes
  if parent < 0 {
    tree.root = idx
  } else if attach_left {
    nodes[parent].left = idx
  } else {
    nodes[parent].right = idx
  }
  let child = idx
  let mut p = parent
  while p >= 0 && nodes[child].prio < nodes[p].prio {
    let gp = nodes[p].parent
    if nodes[p].left == child {
      let a = nodes[child].right
      nodes[p].left = a
      if a >= 0 {
        nodes[a].parent = p
      }
      nodes[child].right = p
    } else {
      let a = nodes[child].left
      nodes[p].right = a
      if a >= 0 {
        nodes[a].parent = p
      }
      nodes[child].left = p
    }
    nodes[p].parent = child
    nodes[child].parent = gp
    if gp < 0 {
      tree.root = child
    } else if nodes[gp].left == p {
      nodes[gp].left = child
    } else {
      nodes[gp].right = child
    }
    col_node_refresh(nodes, p)
    col_node_refresh(nodes, child)
    p = gp
  }
  let c2 = nodes[idx].c2
  let mut up = nodes[idx].parent
  while up >= 0 && nodes[up].max_c2 < c2 {
    nodes[up].max_c2 = c2
    up = nodes[up].parent
  }
}

///|
/// Returns the outer node for column span `(c1, c2)`, creating it in the column
/// interval treap if absent.
fn col_tree_add(sheet : Sheet, c1 : Int32, c2 : Int32, prio : Int32) -> Int32 {
  let ct = sheet.col_tree
  let nodes = ct.nodes
  let mut cur = ct.root
  let mut parent = -1
  let mut attach_left = false
  while cur >= 0 {
    let n1 = nodes[cur].c1
    let n2 = nodes[cur].c2
    if c1 == n1 && c2 == n2 {
      return cur
    }
    parent = cur
    if c1 < n1 || (c1 == n1 && c2 < n2) {
      attach_left = true
      cur = nodes[cur].left
    } else {
      attach_left = false
      cur = nodes[cur].right
    }
  }
  let empty_tree : RangeTree = {
    root: -1,
    count: 0,
    nodes: [],
    free_nodes: [],
  }
  let idx = if ct.free_nodes.length() > 0 {
    let reused = ct.free_nodes.pop().unwrap_or(-1)
    nodes[reused] = ColNode::{
      c1,
      c2,
      max_c2: c2,
      left: -1,
      right: -1,
      parent,
      prio,
      tree: empty_tree,
    }
    reused
  } else {
    let fresh = nodes.length()
    nodes.push(ColNode::{
      c1,
      c2,
      max_c2: c2,
      left: -1,
      right: -1,
      parent,
      prio,
      tree: empty_tree,
    })
    fresh
  }
  col_tree_finish_insert(ct, idx, parent, attach_left)
  idx
}

///|
/// Rotates column node `idx` down to a leaf, unlinks it, refreshes `max_c2`
/// upward, and recycles its array index.
fn col_tree_delete(sheet : Sheet, idx : Int32) -> Unit {
  let ct = sheet.col_tree
  let nodes = ct.nodes
  let cur = idx
  while nodes[cur].left >= 0 || nodes[cur].right >= 0 {
    let l = nodes[cur].left
    let r = nodes[cur].right
    let rotate_right = if r < 0 {
      true
    } else if l < 0 {
      false
    } else {
      nodes[l].prio < nodes[r].prio
    }
    let gp = nodes[cur].parent
    if rotate_right {
      let child = l
      let a = nodes[child].right
      nodes[cur].left = a
      if a >= 0 {
        nodes[a].parent = cur
      }
      nodes[child].right = cur
      nodes[cur].parent = child
      nodes[child].parent = gp
      if gp < 0 {
        ct.root = child
      } else if nodes[gp].left == cur {
        nodes[gp].left = child
      } else {
        nodes[gp].right = child
      }
      col_node_refresh(nodes, cur)
      col_node_refresh(nodes, child)
    } else {
      let child = r
      let a = nodes[child].left
      nodes[cur].right = a
      if a >= 0 {
        nodes[a].parent = cur
      }
      nodes[child].left = cur
      nodes[cur].parent = child
      nodes[child].parent = gp
      if gp < 0 {
        ct.root = child
      } else if nodes[gp].left == cur {
        nodes[gp].left = child
      } else {
        nodes[gp].right = child
      }
      col_node_refresh(nodes, cur)
      col_node_refresh(nodes, child)
    }
  }
  let p = nodes[cur].parent
  if p < 0 {
    ct.root = -1
  } else if nodes[p].left == cur {
    nodes[p].left = -1
  } else {
    nodes[p].right = -1
  }
  let mut up = p
  while up >= 0 {
    col_node_refresh(nodes, up)
    up = nodes[up].parent
  }
  nodes[cur] = ColNode::{
    c1: 0,
    c2: 0,
    max_c2: 0,
    left: -1,
    right: -1,
    parent: -1,
    prio: 0,
    tree: { root: -1, count: 0, nodes: [], free_nodes: [], },
  }
  ct.free_nodes.push(cur)
}

///|
/// Registers rectangle `rd` (slot `ri`) in the 2D index once, independent of
/// how many columns or rows it spans. Out-of-sheet rectangles register nothing;
/// `slot_col_node[ri]` stays -1 and removal skips the tree.
fn range_index_add(sheet : Sheet, rd : RangeDep, ri : Int32) -> Unit {
  if rd.r2 < 0 || rd.r1 >= sheet.rows {
    return
  }
  let cl = if rd.c1 < 0 { 0 } else { rd.c1 }
  let cr = if rd.c2 >= sheet.cols { sheet.cols - 1 } else { rd.c2 }
  if cl > cr {
    return
  }
  let prio = range_priority(ri)
  let cnode = col_tree_add(sheet, cl, cr, prio)
  let tree = sheet.col_tree.nodes[cnode].tree
  let (tni, pos) = range_tree_add(tree, rd.r1, rd.r2, ri, prio)
  let slot_col_node = sheet.slot_col_node
  slot_col_node[ri] = cnode
  sheet.slot_node[ri] = tni
  sheet.slot_pos[ri] = pos
}

///|
/// Parses cell text into an AST. Literals become `ALit` nodes so the engine has
/// exactly one evaluation path: a literal cell is just a formula with no
/// dependencies.
pub fn parse_cell_text(text : String) -> Result[Ast, ParseError] {
  if text.length() == 0 {
    return Ok(ALit(VBlank))
  }
  if text[0] == '=' {
    return parse_formula(text)
  }
  // Numbers are the common literal; parsing first avoids the two word scans.
  match parse_num(text) {
    Some(v) => return Ok(ALit(VNum(v)))
    None => ()
  }
  if is_true_word(text) {
    return Ok(ALit(VBool(true)))
  }
  if is_false_word(text) {
    return Ok(ALit(VBool(false)))
  }
  Ok(ALit(VStr(text)))
}

///|
/// Parses `text` for installation, reusing a previous answer when the text is
/// the same. 64 slots cover the shapes that matter: a paste of a copied column
/// installs `=SUM(B1:B2)` a thousand times, a column fill repeats its formula,
/// and rewriting a formula re-installs the same text. The cached AST is shared,
/// which is safe because nothing in the engine mutates one.
fn parse_for_install(sheet : Sheet, text : String) -> Result[Ast, ParseError] {
  if sheet.parse_last_text == text {
    match sheet.parse_last_ast {
      Some(ast) => return Ok(ast)
      None => ()
    }
  }
  let h = text.hash()
  let slot = if h < 0 {
    (h % PARSE_CACHE_SLOTS + PARSE_CACHE_SLOTS) % PARSE_CACHE_SLOTS
  } else {
    h % PARSE_CACHE_SLOTS
  }
  if sheet.parse_keys[slot] == text {
    match sheet.parse_asts[slot] {
      Some(ast) => {
        sheet.parse_last_text = text
        sheet.parse_last_ast = Some(ast)
        return Ok(ast)
      }
      None => ()
    }
  }
  let parsed = parse_cell_text(text)
  sheet.parse_keys[slot] = text
  match parsed {
    Ok(ast) => {
      sheet.parse_asts[slot] = Some(ast)
      sheet.parse_last_text = text
      sheet.parse_last_ast = Some(ast)
      Ok(ast)
    }
    Err(e) => {
      sheet.parse_asts[slot] = None
      sheet.parse_last_text = text
      sheet.parse_last_ast = None
      Err(e)
    }
  }
}

///|
/// Installs a cell without recalculating. Returns the parse error message, or
/// "" when the text was accepted. Uses the parse memo: a single-cell edit may
/// re-install the same formula text (a column fill, a rewrite, a repeated
/// keystroke), and the memo hit is cheaper than lexing and parsing it again.
fn install_cell(
  sheet : Sheet,
  col : Int32,
  row : Int32,
  text : String,
) -> String {
  install_cell_with(sheet, col, row, text, true)
}

///|
/// Installs a cell, reusing the previous parse when the text repeats. Bulk paths
/// (paste, restore, re-installing a name's users) use this one.
fn install_cell_cached(
  sheet : Sheet,
  col : Int32,
  row : Int32,
  text : String,
) -> String {
  install_cell(sheet, col, row, text)
}

///|
fn install_cell_with(
  sheet : Sheet,
  col : Int32,
  row : Int32,
  text : String,
  cache : Bool,
) -> String {
  let idx = match idx_of(sheet, col, row) {
    Some(i) => i
    None => return ""
  }
  install_cell_idx(sheet, idx, text, cache, true)
}

///|
fn install_cell_idx(
  sheet : Sheet,
  idx : Int32,
  text : String,
  cache : Bool,
  force : Bool,
) -> String {
  // Re-typing the same text keeps the previous AST and dependency edges: nothing
  // in the graph changes, so tearing down and re-adding the edges is pure work.
  // Parse errors are re-parsed so the caller still gets the error message;
  // name edits pass `force = true` (reinstall_name_users).
  if idx < sheet.texts.length() && !force && sheet.texts[idx] == text {
    match sheet.formulas[idx] {
      Some(ALit(VErr(EParse))) => ()
      Some(_) => return ""
      None => ()
    }
  }
  if idx >= sheet.values.length() {
    ensure_hw_row(sheet, idx / sheet.cols)
  }
  clear_deps(sheet, idx)
  if sheet.formulas[idx] is None {
    sheet.installed_cells.push(idx)
  }
  sheet.texts[idx] = text
  if text.length() == 0 {
    // Clearing a cell needs the dependency teardown above but not name
    // expansion or the parse memo: the empty text always parses to VBlank.
    sheet.formulas[idx] = Some(ALit(VBlank))
    return ""
  }
  let expanded = expand_names(sheet, text)
  let parsed = if cache {
    parse_for_install(sheet, expanded)
  } else {
    parse_cell_text(expanded)
  }
  match parsed {
    Err(e) => {
      sheet.formulas[idx] = Some(ALit(VErr(EParse)))
      parse_error_msg(e)
    }
    Ok(ast) => {
      match ast {
        ALit(_) | AOmitted => ()
        _ => {
          let cells = sheet.install_cells_scratch
          let rects = sheet.install_rects_scratch
          cells.clear()
          rects.clear()
          collect_refs(ast, cells, rects)
          let max_row = refs_max_row(sheet, cells, rects)
          if max_row >= 0 {
            ensure_hw_row(sheet, max_row)
          }
          for k in 0..<cells.length() {
            let target = match idx_of(sheet, cells[k].0, cells[k].1) {
              Some(i) => i
              None => -1
            }
            if target >= 0 {
              add_fwd(sheet, target, idx)
              add_bwd(sheet, idx, target)
            }
          }
          for k in 0..<rects.length() {
            // Rectangles are normalised here, once, so every consumer
            // (precedent walk, affected-set expansion, provenance) can assume
            // lo <= hi.
            let raw = rects[k]
            let c1 = if raw.0 < raw.2 { raw.0 } else { raw.2 }
            let c2 = if raw.0 < raw.2 { raw.2 } else { raw.0 }
            let r1 = if raw.1 < raw.3 { raw.1 } else { raw.3 }
            let r2 = if raw.1 < raw.3 { raw.3 } else { raw.1 }
            let rd = RangeDep::{ target: idx, c1, r1, c2, r2, }
            let ri = alloc_range_slot(sheet)
            sheet.ranges[ri] = rd
            sheet.live_ranges = sheet.live_ranges + 1
            range_index_add(sheet, rd, ri)
            let head = sheet.ranges_head[idx]
            if head < 0 {
              sheet.ranges_head[idx] = ri
              sheet.ranges_tail[idx] = ri
            } else {
              let tail = sheet.ranges_tail[idx]
              sheet.slot_next_owned[tail] = ri
              sheet.ranges_tail[idx] = ri
            }
          }
        }
      }
      sheet.formulas[idx] = Some(ast)
      ""
    }
  }
}

///|
/// Precedents of a cell: direct references plus the cells of every rectangle that
/// targets it. Rectangles are looked up through the reverse index, so the cost is
/// proportional to *this cell's* rectangles, not to the sheet's total.
fn precedent_list(sheet : Sheet, node : Int32) -> Array[Int32] {
  let out : Array[Int32] = []
  match sheet.bwd[node] {
    Some(list) =>
      for k in 0..<list.length() {
        out.push(list[k])
      }
    None => ()
  }
  let mut rid = sheet.ranges_head[node]
  while rid >= 0 {
    let rd = sheet.ranges[rid]
    let mut r = rd.r1
    while r <= rd.r2 {
      let mut c = rd.c1
      while c <= rd.c2 {
        match cell_index(c, r, sheet.cols, sheet.rows) {
          Some(p) => out.push(p)
          None => ()
        }
        c = c + 1
      }
      r = r + 1
    }
    rid = sheet.slot_next_owned[rid]
  }
  out
}

///|
/// Cells that consume `node`: direct dependents plus every rectangle covering it.

///|
/// The cells the given cell reads directly. Returned as cell indices; the page
/// uses this to outline what feeds the selected cell.
pub fn direct_precedents(
  sheet : Sheet,
  col : Int32,
  row : Int32,
) -> Array[Int32] {
  if col < 0 || col >= sheet.cols || row < 0 || row >= sheet.rows {
    return []
  }
  precedent_list(sheet, row * sheet.cols + col)
}

///|
/// The cells that read the given cell directly.
pub fn direct_dependents(
  sheet : Sheet,
  col : Int32,
  row : Int32,
) -> Array[Int32] {
  if col < 0 || col >= sheet.cols || row < 0 || row >= sheet.rows {
    return []
  }
  dependents_of(sheet, row * sheet.cols + col)
}

///|
/// The cells whose dependency rectangle overlaps the given rectangle (normalised
/// and clamped to the sheet), deduplicated in row-major order. This is the 2D
/// counterpart of `direct_dependents`: the outer column interval tree prunes by
/// `c1 <= qc2` and `max_c2 >= qc1`, the inner row tree by `r1 <= qr2` and
/// `max_end >= qr1`.
pub fn ranges_overlapping(
  sheet : Sheet,
  col1 : Int32,
  row1 : Int32,
  col2 : Int32,
  row2 : Int32,
) -> Array[(Int32, Int32)] {
  let out : Array[(Int32, Int32)] = []
  if sheet.col_tree.root < 0 {
    return out
  }
  let qc1 = if col1 < col2 { col1 } else { col2 }
  let qc2 = if col1 < col2 { col2 } else { col1 }
  let qr1 = if row1 < row2 { row1 } else { row2 }
  let qr2 = if row1 < row2 { row2 } else { row1 }
  if qc2 < 0 || qc1 >= sheet.cols || qr2 < 0 || qr1 >= sheet.rows {
    return out
  }
  let cl = if qc1 < 0 { 0 } else { qc1 }
  let cr = if qc2 >= sheet.cols { sheet.cols - 1 } else { qc2 }
  let rl = if qr1 < 0 { 0 } else { qr1 }
  let rr = if qr2 >= sheet.rows { sheet.rows - 1 } else { qr2 }
  let slots = sheet.query_slots
  if slots.length() > 0 {
    slots.clear()
  }
  col_tree_overlap_query(sheet, sheet.col_tree.root, cl, cr, rl, rr, slots)
  if slots.length() == 0 {
    return out
  }
  let cells : Array[Int32] = []
  for k in 0..<slots.length() {
    cells.push(sheet.ranges[slots[k]].target)
  }
  cells.sort()
  let mut last = -1
  for k in 0..<cells.length() {
    let cell = cells[k]
    if cell != last {
      last = cell
      out.push((cell % sheet.cols, cell / sheet.cols))
    }
  }
  out
}

///|
fn dependents_of(sheet : Sheet, node : Int32) -> Array[Int32] {
  let out : Array[Int32] = []
  append_dependents(sheet, node, out)
  out
}

///|
/// Appends the direct dependents of `node` (forward edges, then rectangles) to
/// `out` without allocating a per-node result array. Used by the sweep's BFS
/// phases and by `dependents_of`.
fn append_dependents(sheet : Sheet, node : Int32, out : Array[Int32]) -> Unit {
  match sheet.fwd[node] {
    Some(list) =>
      for k in 0..<list.length() {
        out.push(list[k])
      }
    None => ()
  }
  if sheet.col_tree.root >= 0 {
    let col = node % sheet.cols
    let row = node / sheet.cols
    let slots = sheet.query_slots
    if slots.length() > 0 {
      slots.clear()
    }
    let root = sheet.col_tree.root
    let cnodes = sheet.col_tree.nodes
    let cnode = cnodes[root]
    if cnode.left < 0 && cnode.right < 0 {
      // Common case: one column span in the sheet. Skip the recursive walks;
      // with one row interval in that span too this is the whole query.
      if cnode.c1 <= col && col <= cnode.c2 {
        let tree = cnode.tree
        let r = tree.root
        if r >= 0 && tree.nodes[r].max_end >= row {
          let rnodes = tree.nodes
          let rnode = rnodes[r]
          if rnode.left < 0 && rnode.right < 0 {
            if rnode.r1 <= row && row <= rnode.r2 {
              let list = rnode.slots
              for k in 0..<list.length() {
                slots.push(list[k])
              }
            }
          } else {
            range_node_query(rnodes, r, row, slots)
          }
        }
      }
    } else {
      col_tree_query(sheet, root, col, row, slots)
    }
    // Deletion swap-removes slots inside a node, so sort to keep the old
    // registration-order output whenever more than one rectangle matches.
    if slots.length() > 1 {
      slots.sort()
    }
    for k in 0..<slots.length() {
      out.push(sheet.ranges[slots[k]].target)
    }
  }
}

///|
/// BFS from `roots` into the reusable `sweep_affected` / `sweep_queue`
/// buffers; `dependents_of`-style walks append into `sweep_deps` instead of
/// allocating a fresh array per visited node.
fn collect_affected(sheet : Sheet, roots : Array[Int32]) -> Unit {
  let affected = sheet.sweep_affected
  let queue = sheet.sweep_queue
  let seen = sheet.seen
  let fwd = sheet.fwd
  let gen = sheet.gen
  let tag = gen << 2
  affected.clear()
  queue.clear()
  for i in 0..<roots.length() {
    let r = roots[i]
    if seen[r] >> 2 != gen {
      seen[r] = tag
      queue.push(r)
    }
  }
  let mut head = 0
  if sheet.col_tree.root < 0 {
    // No rectangles live in this sheet: the BFS only walks direct forward
    // edges, so skip `append_dependents` and the `sweep_deps` scratch array.
    while head < queue.length() {
      let node = queue[head]
      head = head + 1
      affected.push(node)
      match fwd[node] {
        Some(list) =>
          for k in 0..<list.length() {
            let d = list[k]
            if seen[d] >> 2 != gen {
              seen[d] = tag
              queue.push(d)
            }
          }
        None => ()
      }
    }
  } else {
    let deps = sheet.sweep_deps
    while head < queue.length() {
      let node = queue[head]
      head = head + 1
      affected.push(node)
      if deps.length() > 0 {
        deps.clear()
      }
      append_dependents(sheet, node, deps)
      for k in 0..<deps.length() {
        let d = deps[k]
        if seen[d] >> 2 != gen {
          seen[d] = tag
          queue.push(d)
        }
      }
    }
  }
}

///|
fn mark_affected_col(sheet : Sheet, idx : Int32) -> Unit {
  let cols = sheet.cols
  let row = idx / cols
  let col = idx - row * cols
  if sheet.aff_col_stamp[col] != sheet.gen {
    sheet.aff_col_stamp[col] = sheet.gen
    sheet.aff_row_min[col] = row
    sheet.aff_row_max[col] = row
  } else {
    if row < sheet.aff_row_min[col] {
      sheet.aff_row_min[col] = row
    }
    if row > sheet.aff_row_max[col] {
      sheet.aff_row_max[col] = row
    }
  }
}

///|
fn set_cycle_flag(sheet : Sheet, node : Int32, flag : Bool) -> Unit {
  let old = sheet.in_cycle[node]
  if old != flag {
    sheet.in_cycle[node] = flag
    if flag {
      sheet.cycle_count = sheet.cycle_count + 1
    } else {
      sheet.cycle_count = sheet.cycle_count - 1
    }
  }
}

///|
fn mark_cycle(sheet : Sheet, stack : Array[Int32], from : Int32) -> Unit {
  // Everything on the current path from `from` to the top forms one cycle.
  let mut started = false
  for i in 0..<stack.length() {
    if stack[i] == from {
      started = true
    }
    if started {
      set_cycle_flag(sheet, stack[i], true)
    }
  }
  set_cycle_flag(sheet, from, true)
}

///|
/// Cells that merely *consume* a circular reference are reported as `#CYCLE!`
/// too, which is both the spreadsheet convention and the only way the incremental
/// engine and the naive oracle can be guaranteed to agree on error precedence
/// (a cell cannot observe `#PARSE!` from one precedent and `#CYCLE!` from another
/// and pick a winner without inventing a rule).
fn propagate_cycles(sheet : Sheet, affected : Array[Int32]) -> Unit {
  let queue = sheet.sweep_queue
  let deps = sheet.sweep_deps
  queue.clear()
  for k in 0..<affected.length() {
    let node = affected[k]
    if sheet.in_cycle[node] {
      queue.push(node)
    }
  }
  let mut head = 0
  while head < queue.length() {
    let node = queue[head]
    head = head + 1
    if deps.length() > 0 {
      deps.clear()
    }
    append_dependents(sheet, node, deps)
    for k in 0..<deps.length() {
      let d = deps[k]
      if sheet.seen[d] >> 2 == sheet.gen && !sheet.in_cycle[d] {
        set_cycle_flag(sheet, d, true)
        queue.push(d)
      }
    }
  }
}

///|
/// DFS postorder for a sheet with no live rectangles: rectangle cursors are
/// unnecessary, so this keeps only `stack` / `poss` and reads the packed
/// `seen` word directly (generation and DFS colour in one array).
fn dfs_order_direct(sheet : Sheet, affected : Array[Int32]) -> Array[Int32] {
  let order = sheet.sweep_order
  let stack = sheet.sweep_stack
  let poss = sheet.sweep_poss
  let seen = sheet.seen
  let bwd = sheet.bwd
  let in_cycle = sheet.in_cycle
  order.clear()
  stack.clear()
  poss.clear()
  let gen = sheet.gen
  let tag = gen << 2
  for k in 0..<affected.length() {
    let start = affected[k]
    let sv = seen[start]
    if sv >> 2 == gen && (sv & 3) != 0 {
      continue
    }
    // Most affected nodes (a literal root or a consumer whose precedent was
    // already finished) need no stack frame: check the precedent list once
    // and finish in place instead of pushing and popping two cursors.
    let mut ready = true
    match bwd[start] {
      Some(list) => {
        let mut i = 0
        while i < list.length() && ready {
          let p = list[i]
          let pv = seen[p]
          if pv >> 2 != gen {
            if in_cycle[p] {
              set_cycle_flag(sheet, start, true)
            }
          } else if (pv & 3) != 2 {
            ready = false
          }
          i = i + 1
        }
      }
      None => ()
    }
    if ready {
      seen[start] = tag | 2
      order.push(start)
      continue
    }
    stack.push(start)
    poss.push(0)
    seen[start] = tag | 1
    while stack.length() > 0 {
      let top = stack.length() - 1
      let node = stack[top]
      let mut pos = poss[top]
      let mut suspended = false
      match bwd[node] {
        Some(list) =>
          while pos < list.length() {
            let p = list[pos]
            pos = pos + 1
            let pv = seen[p]
            if pv >> 2 != gen {
              if in_cycle[p] {
                set_cycle_flag(sheet, node, true)
              }
            } else {
              let s = pv & 3
              if s == 0 {
                poss[top] = pos
                stack.push(p)
                poss.push(0)
                seen[p] = tag | 1
                suspended = true
                break
              } else if s == 1 {
                mark_cycle(sheet, stack, p)
              }
            }
          }
        None => ()
      }
      if suspended {
        continue
      }
      seen[node] = tag | 2
      order.push(node)
      ignore(stack.pop())
      ignore(poss.pop())
    }
  }
  if sheet.cycle_count > 0 {
    propagate_cycles(sheet, affected)
  }
  order
}

///|
fn dfs_order(sheet : Sheet, affected : Array[Int32]) -> Array[Int32] {
  if sheet.live_ranges == 0 {
    return dfs_order_direct(sheet, affected)
  }
  let order = sheet.sweep_order
  let stack = sheet.sweep_stack
  let modes = sheet.sweep_modes
  let poss = sheet.sweep_poss
  let rows_a = sheet.sweep_rows
  let cols_a = sheet.sweep_cols
  let seen = sheet.seen
  let bwd = sheet.bwd
  let in_cycle = sheet.in_cycle
  let ranges = sheet.ranges
  let ranges_head = sheet.ranges_head
  let slot_next_owned = sheet.slot_next_owned
  let aff_col_stamp = sheet.aff_col_stamp
  let aff_row_min = sheet.aff_row_min
  let aff_row_max = sheet.aff_row_max
  order.clear()
  stack.clear()
  // One cursor per stack level instead of a materialised `precedent_list`:
  // `modes` 0 reads `bwd[node]`, 1 walks the intrusive rectangle list
  // (`ranges_head[node]` + `slot_next_owned`).
  // In mode 1 `pos` is the rectangle index, `row`/`col` the next cell in
  // row-major order (`row < 0` means "start of this rectangle"). Bounds are
  // clamped once per rectangle and the index is `row * cols + col`, so the
  // per-cell work is the same seen/state checks the old DFS loop did — with no
  // Array[Int32] allocated or filled per visited node.
  modes.clear()
  poss.clear()
  rows_a.clear()
  cols_a.clear()
  let cols_n = sheet.cols
  let rows_n = sheet.rows
  let live_ranges = sheet.live_ranges
  let gen = sheet.gen
  let tag = gen << 2
  let mut aff_built = false
  for k in 0..<affected.length() {
    let start = affected[k]
    let sv = seen[start]
    if sv >> 2 == gen && (sv & 3) != 0 {
      continue
    }
    stack.push(start)
    modes.push(0)
    poss.push(0)
    rows_a.push(0)
    cols_a.push(0)
    seen[start] = tag | 1
    while stack.length() > 0 {
      let top = stack.length() - 1
      let node = stack[top]
      let mut mode = modes[top]
      let mut pos = poss[top]
      let mut row = rows_a[top]
      let mut col = cols_a[top]
      let mut suspended = false
      if mode == 0 {
        match bwd[node] {
          Some(list) =>
            while pos < list.length() {
              let p = list[pos]
              pos = pos + 1
              let pv = seen[p]
              if pv >> 2 != gen {
                // Precedent outside the sweep keeps its previous cycle status;
                // a still-cyclic precedent contaminates this node.
                if in_cycle[p] {
                  set_cycle_flag(sheet, node, true)
                }
              } else {
                let s = pv & 3
                if s == 0 {
                  modes[top] = 0
                  poss[top] = pos
                  stack.push(p)
                  modes.push(0)
                  poss.push(0)
                  rows_a.push(0)
                  cols_a.push(0)
                  seen[p] = tag | 1
                  suspended = true
                  break
                } else if s == 1 {
                  mark_cycle(sheet, stack, p)
                }
              }
            }
          None => ()
        }
        if suspended {
          continue
        }
        if live_ranges > 0 {
          let head_ri = ranges_head[node]
          if head_ri >= 0 {
            mode = 1
            pos = head_ri
            row = -1
          }
        }
      }
      if mode == 1 && live_ranges > 0 {
        let mut exhausted = false
        while !exhausted && !suspended {
          if pos < 0 {
            exhausted = true
          } else {
            let rd = ranges[pos]
            let cr1 = if rd.r1 < 0 { 0 } else { rd.r1 }
            let cr2 = if rd.r2 >= rows_n { rows_n - 1 } else { rd.r2 }
            let cc1 = if rd.c1 < 0 { 0 } else { rd.c1 }
            let cc2 = if rd.c2 >= cols_n { cols_n - 1 } else { rd.c2 }
            if cr1 > cr2 || cc1 > cc2 {
              pos = slot_next_owned[pos]
              row = -1
            } else {
              let mut limit = cr2
              let mut skip_rect = false
              if sheet.cycle_count == 0 {
                // No cycle anywhere: only affected cells need a visit, and the
                // per-column affected bracket bounds their rows. Built lazily on
                // the first rectangle visited, recomputed on resume, so no
                // extra per-stack-level array is needed.
                if !aff_built {
                  for j in 0..<affected.length() {
                    mark_affected_col(sheet, affected[j])
                  }
                  aff_built = true
                }
                let mut lo_hit = cr2 + 1
                let mut hi_hit = cr1 - 1
                let mut c = cc1
                while c <= cc2 {
                  if aff_col_stamp[c] == gen {
                    let a = aff_row_min[c]
                    let b = aff_row_max[c]
                    if a <= cr2 && b >= cr1 {
                      let l = if a > cr1 { a } else { cr1 }
                      let h = if b < cr2 { b } else { cr2 }
                      if l < lo_hit {
                        lo_hit = l
                      }
                      if h > hi_hit {
                        hi_hit = h
                      }
                    }
                  }
                  c = c + 1
                }
                if lo_hit > hi_hit {
                  skip_rect = true
                } else {
                  if row < 0 {
                    row = lo_hit
                    col = cc1
                  }
                  limit = hi_hit
                }
              } else if row < 0 {
                row = cr1
                col = cc1
              }
              if skip_rect {
                pos = slot_next_owned[pos]
                row = -1
              } else {
                let mut base = row * cols_n
                while !suspended && row <= limit {
                  while !suspended && col <= cc2 {
                    let p = base + col
                    col = col + 1
                    let pv = seen[p]
                    if pv >> 2 != gen {
                      if in_cycle[p] {
                        set_cycle_flag(sheet, node, true)
                      }
                    } else {
                      let s = pv & 3
                      if s == 0 {
                        modes[top] = 1
                        poss[top] = pos
                        rows_a[top] = row
                        cols_a[top] = col
                        stack.push(p)
                        modes.push(0)
                        poss.push(0)
                        rows_a.push(0)
                        cols_a.push(0)
                        seen[p] = tag | 1
                        suspended = true
                      } else if s == 1 {
                        mark_cycle(sheet, stack, p)
                      }
                    }
                  }
                  if !suspended {
                    row = row + 1
                    col = cc1
                    base = row * cols_n
                  }
                }
                if suspended {
                  break
                }
                pos = slot_next_owned[pos]
                row = -1
              }
            }
          }
        }
        if suspended {
          continue
        }
      }
      seen[node] = tag | 2
      order.push(node)
      ignore(stack.pop())
      ignore(modes.pop())
      ignore(poss.pop())
      ignore(rows_a.pop())
      ignore(cols_a.pop())
    }
  }
  if sheet.cycle_count > 0 {
    propagate_cycles(sheet, affected)
  }
  order
}

///|
fn any_range_precedent_changed(sheet : Sheet, node : Int32) -> Bool {
  if sheet.live_ranges == 0 {
    return false
  }
  let stamp = sheet.changed_col_stamp
  let gen = sheet.gen
  let row_min = sheet.changed_row_min
  let row_max = sheet.changed_row_max
  let ranges = sheet.ranges
  let slot_next_owned = sheet.slot_next_owned
  let cols = sheet.cols
  let mut rid = sheet.ranges_head[node]
  while rid >= 0 {
    let rd = ranges[rid]
    // A range column whose changed rows bracket the range's rows by the
    // column watermark: O(width). The bracket can only over-approximate
    // (two changes with the range between them), never miss a change.
    let mut c = rd.c1
    let c2 = if rd.c2 >= cols { cols - 1 } else { rd.c2 }
    while c <= c2 {
      if stamp[c] == gen && row_min[c] <= rd.r2 && row_max[c] >= rd.r1 {
        return true
      }
      c = c + 1
    }
    rid = slot_next_owned[rid]
  }
  false
}

///|
/// The core sweep: order the affected subgraph, then recompute with cutoff.
fn sweep(
  sheet : Sheet,
  roots : Array[Int32],
  full : Bool,
  parse_msg : String,
  parse_pos : Int32,
  want_trace : Bool,
) -> RecalcReport {
  sheet.gen = sheet.gen + 1
  let gen = sheet.gen
  let report = RecalcReport::{
    visited: 0,
    recomputed: 0,
    skipped: 0,
    changed: 0,
    cycles: 0,
    trace: [],
    changed_cells: [],
    parse_msg,
    parse_pos,
    gen,
    full,
    trace_on: want_trace,
  }
  for i in 0..<roots.length() {
    sheet.root_gen[roots[i]] = (gen << 2) | 1
  }
  let affected = sheet.sweep_affected
  if full {
    affected.clear()
    let cells = sheet.installed_cells
    for i in 0..<cells.length() {
      affected.push(cells[i])
    }
    for i in 0..<affected.length() {
      sheet.seen[affected[i]] = gen << 2
    }
  } else {
    collect_affected(sheet, roots)
  }
  if sheet.cycle_count > 0 {
    for k in 0..<affected.length() {
      let node = affected[k]
      if sheet.in_cycle[node] {
        set_cycle_flag(sheet, node, false)
      }
    }
  }
  let order = dfs_order(sheet, affected)
  let has_cycles = sheet.cycle_count > 0
  let has_ranges = sheet.live_ranges > 0
  let trace_cap = if want_trace { TRACE_CAP } else { 0 }
  // Every visited cell contributes one trace entry until the cap; reserving
  // the exact bound avoids the repeated grow-and-copy of the trace array on
  // wide sweeps, while tiny sweeps just take the single push allocation.
  if trace_cap > 0 {
    let kept = if order.length() < trace_cap {
      order.length()
    } else {
      trace_cap
    }
    if kept > 16 {
      report.trace.reserve_capacity(kept)
    }
  }
  if !full && order.length() > 16 {
    report.changed_cells.reserve_capacity(order.length())
  }
  let values = sheet.values
  let formulas = sheet.formulas
  let root_gen = sheet.root_gen
  let seen_a = sheet.seen
  let fwd = sheet.fwd
  let in_cycle_a = sheet.in_cycle
  let value_pages = sheet.value_page_nonblank
  let cols = sheet.cols
  let stamp = sheet.changed_col_stamp
  let row_min = sheet.changed_row_min
  let row_max = sheet.changed_row_max
  let mut recomputed = 0
  let mut skipped = 0
  let mut changed = 0
  let mut cycles = 0
  let mut total_recomputes = sheet.total_recomputes
  let mut trace_kept = 0
  for k in 0..<order.length() {
    let node = order[k]
    let in_cycle = if has_cycles { in_cycle_a[node] } else { false }
    let flags = root_gen[node]
    let is_root = flags >> 2 == gen && (flags & 1) != 0
    let mut must = is_root || full || in_cycle
    if !must {
      // A direct dependent of a cell that changed this sweep was marked with
      // seen low bits 3 when that cell finished; range dependents are still
      // answered by the per-column change watermark.
      must = (seen_a[node] & 3) == 3
      if !must && has_ranges {
        must = any_range_precedent_changed(sheet, node)
      }
    }
    if !must {
      skipped = skipped + 1
      if trace_kept < trace_cap {
        report.trace.push(TraceEntry::{ cell: node, why: TCutoff, })
        trace_kept = trace_kept + 1
      }
      continue
    }
    let old = values[node]
    let fresh = if in_cycle {
      VErr(ECycle)
    } else {
      match formulas[node] {
        Some(ast) =>
          match ast {
            ALit(v) => v
            AOmitted => VNum(0.0)
            ACall(_, _) => eval_formula(sheet, ast)
            _ => eval_ast(ast, values, cols)
          }
        None => VBlank
      }
    }
    recomputed = recomputed + 1
    total_recomputes = total_recomputes + 1
    if in_cycle {
      cycles = cycles + 1
    }
    if trace_kept < trace_cap {
      let why = if in_cycle { TCycle } else if is_root { TRoot } else { TInput }
      report.trace.push(TraceEntry::{ cell: node, why, })
      trace_kept = trace_kept + 1
    }
    let differs = match old {
      VNum(a) =>
        match fresh {
          VNum(b) => if a != a { b == b } else { a != b }
          _ => !value_eq(old, fresh)
        }
      _ => !value_eq(old, fresh)
    }
    if differs {
      values[node] = fresh
      if old is VBlank {
        let page = node / PAGED_PAGE
        value_pages[page] = value_pages[page] + 1
      } else if fresh is VBlank {
        let page = node / PAGED_PAGE
        value_pages[page] = value_pages[page] - 1
      }
      if flags >> 2 == gen {
        root_gen[node] = flags | 2
      } else {
        root_gen[node] = (gen << 2) | 2
      }
      if !full {
        match fwd[node] {
          Some(deps) => {
            let mark = (gen << 2) | 3
            for j in 0..<deps.length() {
              let d = deps[j]
              if seen_a[d] >> 2 == gen {
                seen_a[d] = mark
              }
            }
          }
          None => ()
        }
      }
      if has_ranges {
        let row = node / cols
        let col = node - row * cols
        if stamp[col] != gen {
          stamp[col] = gen
          row_min[col] = row
          row_max[col] = row
        } else {
          if row < row_min[col] {
            row_min[col] = row
          }
          if row > row_max[col] {
            row_max[col] = row
          }
        }
      }
      changed = changed + 1
      report.changed_cells.push(node)
    }
  }
  report.visited = affected.length()
  report.recomputed = recomputed
  report.skipped = skipped
  report.changed = changed
  report.cycles = cycles
  sheet.total_recomputes = total_recomputes
  report
}

///|
/// Writes one cell's text, rewires its dependencies, and recalculates the affected
/// subgraph. Returns what the sweep did, so the caller can show it.
pub fn set_cell(
  sheet : Sheet,
  col : Int32,
  row : Int32,
  text : String,
) -> RecalcReport {
  set_cell_with(sheet, col, row, text, true)
}

///|
/// Writes a cell addressed as A1 (`"C1"`): the same as `set_cell` with the
/// column/row parsed from the name. Invalid addresses change nothing and return
/// an empty report.
pub fn set_a1(sheet : Sheet, cell : String, text : String) -> RecalcReport {
  match parse_cell_name(cell) {
    Some(pos) => set_cell(sheet, pos.0, pos.1, text)
    None => empty_report()
  }
}

///|
/// `set_cell` without keeping the per-cell trace. The counters and changed cells
/// are identical; `trace_rows` is 0 and `trace_truncated` is false. For callers
/// that only read the four counters (batch jobs, benchmarks, background
/// recalculation) this skips up to 512 `TraceEntry` pushes per sweep.
pub fn set_cell_untraced(
  sheet : Sheet,
  col : Int32,
  row : Int32,
  text : String,
) -> RecalcReport {
  set_cell_with(sheet, col, row, text, false)
}

///|
fn set_cell_with(
  sheet : Sheet,
  col : Int32,
  row : Int32,
  text : String,
  want_trace : Bool,
) -> RecalcReport {
  match idx_of(sheet, col, row) {
    None => empty_report()
    Some(i) => {
      let msg = install_cell_idx(sheet, i, text, true, false)
      let pos = 0
      let roots = sheet.sweep_roots
      roots.clear()
      roots.push(i)
      sweep(sheet, roots, false, msg, pos, want_trace)
    }
  }
}

///|
/// Writes a batch of cells and recalculates once.
///
/// A paste or a fill-handle drag touches dozens of cells and the user made *one*
/// edit: running a sweep per cell would pay the affected-set walk and the trace
/// bookkeeping for every one of them, and the log would report forty edits where
/// one happened. `set_cell` is still the right call for a single cell — it skips
/// the extra index bookkeeping when the sheet bounds reject a coordinate.
///
/// The parse message of the first cell that fails is what the report carries; the
/// rest of the batch still lands, which is what a spreadsheet does.
pub fn set_cells(
  sheet : Sheet,
  edits : Array[(Int32, Int32, String)],
) -> RecalcReport {
  set_cells_with(sheet, edits, true)
}

///|
/// `set_cells` without keeping the per-cell trace (see `set_cell_untraced`).
pub fn set_cells_untraced(
  sheet : Sheet,
  edits : Array[(Int32, Int32, String)],
) -> RecalcReport {
  set_cells_with(sheet, edits, false)
}

///|
fn set_cells_with(
  sheet : Sheet,
  edits : Array[(Int32, Int32, String)],
  want_trace : Bool,
) -> RecalcReport {
  let roots = sheet.sweep_roots
  roots.clear()
  let mut msg = ""
  for k in 0..<edits.length() {
    let e = edits[k]
    match idx_of(sheet, e.0, e.1) {
      Some(i) => {
        let m = install_cell_idx(sheet, i, e.2, true, false)
        if m.length() > 0 && msg.length() == 0 {
          msg = m
        }
        roots.push(i)
      }
      None => ()
    }
  }
  if roots.length() == 0 {
    return empty_report()
  }
  sweep(sheet, roots, false, msg, 0, want_trace)
}

///|
/// Full recalculation: every formula cell, no cutoff. This is the control group
/// the UI compares an incremental edit against — the numbers come from the same
/// engine, never from an estimate.
pub fn recompute_all(sheet : Sheet) -> RecalcReport {
  let roots = sheet.sweep_roots
  roots.clear()
  sweep(sheet, roots, true, "", 0, true)
}

///|
/// `recompute_all` without keeping the per-cell trace.
pub fn recompute_all_untraced(sheet : Sheet) -> RecalcReport {
  let roots = sheet.sweep_roots
  roots.clear()
  sweep(sheet, roots, true, "", 0, false)
}

///|
/// Installs a batch of cells **without** recalculating — the caller runs
/// `recompute_all` afterwards, which is what the scenario loader does so building
/// a 100k cell demo does not pay for 100k sweeps. Use `set_cells` to install and
/// sweep once.
///
/// Returns the number of cells whose text failed to parse — not the number of
/// cells applied; that one is `cells.length()`.
pub fn load_cells(
  sheet : Sheet,
  cells : Array[(Int32, Int32, String)],
) -> Int32 {
  let mut errors = 0
  for i in 0..<cells.length() {
    let c = cells[i]
    let msg = install_cell_cached(sheet, c.0, c.1, c.2)
    if msg.length() > 0 {
      errors = errors + 1
    }
  }
  errors
}

///|
/// Edges among the cells one sweep touched: `(precedent, node)`. Restricted to
/// the trace so the cost is proportional to the work done, and so the graph shows
/// the propagation that actually happened rather than the whole sheet.
pub fn trace_edges(
  sheet : Sheet,
  report : RecalcReport,
) -> Array[(Int32, Int32)] {
  let out : Array[(Int32, Int32)] = []
  // Membership once, not once per precedent: `trace_has` inside this loop made
  // the export O(trace²) on a full 512-row trace, which is the common case.
  // Dense table when the trace lives in a small coordinate range; otherwise a
  // Map keeps big sparse sheets cheap.
  let trace_n = report.trace.length()
  let sheet_n = sheet.n
  let dense = sheet_n <= 8192 && sheet_n <= trace_n * 8
  let traced : Map[Int32, Bool] = Map([])
  let dense_cells : Array[Bool] = if dense {
    Array::make(sheet_n, false)
  } else {
    []
  }
  out.reserve_capacity(trace_n)
  for i in 0..<trace_n {
    let c = report.trace[i].cell
    if dense {
      if c >= 0 && c < sheet_n {
        dense_cells[c] = true
      }
    } else {
      traced[c] = true
    }
  }
  let cols = sheet.cols
  let rows = sheet.rows
  for i in 0..<trace_n {
    let node = report.trace[i].cell
    // The precedents are visited straight from the graph (bwd list, then the
    // clamped rectangles in row-major order) instead of allocating a fresh
    // `precedent_list` array for every traced cell.
    match sheet.bwd[node] {
      Some(list) =>
        for k in 0..<list.length() {
          let p = list[k]
          let hit = if dense {
            p >= 0 && p < sheet_n && dense_cells[p]
          } else {
            traced.get_or_default(p, false)
          }
          if hit {
            out.push((p, node))
          }
        }
      None => ()
    }
    let mut rid = sheet.ranges_head[node]
    while rid >= 0 {
      let rd = sheet.ranges[rid]
      let cr1 = if rd.r1 < 0 { 0 } else { rd.r1 }
      let cr2 = if rd.r2 >= rows { rows - 1 } else { rd.r2 }
      let cc1 = if rd.c1 < 0 { 0 } else { rd.c1 }
      let cc2 = if rd.c2 >= cols { cols - 1 } else { rd.c2 }
      let mut r = cr1
      while r <= cr2 {
        let base = r * cols
        let mut c = cc1
        while c <= cc2 {
          let p = base + c
          let hit = if dense {
            dense_cells[p]
          } else {
            traced.get_or_default(p, false)
          }
          if hit {
            out.push((p, node))
          }
          c = c + 1
        }
        r = r + 1
      }
      rid = sheet.slot_next_owned[rid]
    }
  }
  out
}

///|
/// How far the ring search may walk before giving up. A loop through the cell a
/// person selected is short; the bound keeps a pathological one from turning a
/// click into a full traversal.
const RING_WALK_CAP : Int32 = 256

///|
fn on_path(path : Array[Int32], node : Int32) -> Bool {
  for i in 0..<path.length() {
    if path[i] == node {
      return true
    }
  }
  false
}

///|
/// The loop that runs through this cell, in path order, starting at the cell
/// asked for. Empty when the cell is not on a ring — including when it is merely
/// *polluted* by one: `in_cycle` is true for both, and "on the loop" and "fed by
/// the loop" are different facts about a cell.
///
/// Derived rather than stored. A ring is a property of the current graph, not of
/// one sweep: storing the loop a sweep found would make the panel forget it the
/// next time an unrelated cell changed, while the `#CYCLE!` in the grid stayed.
/// So this walks precedents that are `in_cycle` and stops when an edge comes back
/// to the cell it started from; a polluted cell has no such edge and yields
/// nothing.
pub fn cycle_path(
  sheet : Sheet,
  col : Int32,
  row : Int32,
) -> Array[(Int32, Int32)] {
  let out : Array[(Int32, Int32)] = []
  let start = match idx_of(sheet, col, row) {
    Some(i) => i
    None => return out
  }
  if start >= sheet.in_cycle.length() || !sheet.in_cycle[start] {
    return out
  }
  let stack : Array[Int32] = [start]
  let cursor : Array[Int32] = [0]
  let precs : Array[Array[Int32]] = [precedent_list(sheet, start)]
  let mut steps = 0
  let mut found = false
  while stack.length() > 0 && !found && steps < RING_WALK_CAP {
    steps = steps + 1
    let top = stack.length() - 1
    let ci = cursor[top]
    let list = precs[top]
    if ci < list.length() {
      cursor[top] = ci + 1
      let p = list[ci]
      if p == start {
        // The path from the start back to the node plus this edge is the ring.
        found = true
      } else if p < sheet.in_cycle.length() &&
        sheet.in_cycle[p] &&
        !on_path(stack, p) {
        stack.push(p)
        cursor.push(0)
        precs.push(precedent_list(sheet, p))
      }
    } else {
      ignore(stack.pop())
      ignore(cursor.pop())
      ignore(precs.pop())
    }
  }
  if found {
    for node in stack {
      out.push((node % sheet.cols, node / sheet.cols))
    }
  }
  out
}

///|

///|
/// Walks the outer column interval tree for the point `col`: every node whose
/// exact column span contains `col` runs its inner row interval tree for `row`.
fn col_tree_query(
  sheet : Sheet,
  idx : Int32,
  col : Int32,
  row : Int32,
  slots : Array[Int32],
) -> Unit {
  if idx < 0 {
    return
  }
  let nodes = sheet.col_tree.nodes
  if nodes[idx].max_c2 < col {
    return
  }
  let c1 = nodes[idx].c1
  let l = nodes[idx].left
  if l >= 0 {
    col_tree_query(sheet, l, col, row, slots)
  }
  if c1 <= col {
    if col <= nodes[idx].c2 {
      range_tree_query(nodes[idx].tree, row, slots)
    }
    let r = nodes[idx].right
    if r >= 0 {
      col_tree_query(sheet, r, col, row, slots)
    }
  }
}

///|
/// Appends the slots of every interval node in `tree` that covers `row`.
/// Subtrees whose `max_end < row` are skipped whole; once `r1 > row` only the
/// left child can still hold keys at or before the queried row. Slots in the
/// tree are always live (deletion removes them eagerly).
fn range_tree_query(
  tree : RangeTree,
  row : Int32,
  slots : Array[Int32],
) -> Unit {
  let root = tree.root
  if root >= 0 && tree.nodes[root].max_end >= row {
    let nodes = tree.nodes
    if nodes[root].left < 0 && nodes[root].right < 0 {
      // Single-interval bucket (identical rectangles): skip the recursive call.
      if nodes[root].r1 <= row && row <= nodes[root].r2 {
        let list = nodes[root].slots
        for k in 0..<list.length() {
          slots.push(list[k])
        }
      }
    } else {
      range_node_query(nodes, root, row, slots)
    }
  }
}

///|
fn range_node_query(
  nodes : Array[RangeNode],
  idx : Int32,
  row : Int32,
  slots : Array[Int32],
) -> Unit {
  if idx < 0 || nodes[idx].max_end < row {
    return
  }
  let l = nodes[idx].left
  if l >= 0 {
    range_node_query(nodes, l, row, slots)
  }
  let r1 = nodes[idx].r1
  if r1 <= row {
    if row <= nodes[idx].r2 {
      let list = nodes[idx].slots
      for k in 0..<list.length() {
        slots.push(list[k])
      }
    }
    // The right subtree's keys are all >= r1, so when r1 > row none of them
    // can start at or before the queried row.
    let r = nodes[idx].right
    if r >= 0 {
      range_node_query(nodes, r, row, slots)
    }
  }
}

///|
/// Walks the outer column tree for spans overlapping `[qc1, qc2]` and runs the
/// row-tree overlap query on each matching column node.
fn col_tree_overlap_query(
  sheet : Sheet,
  idx : Int32,
  qc1 : Int32,
  qc2 : Int32,
  qr1 : Int32,
  qr2 : Int32,
  slots : Array[Int32],
) -> Unit {
  if idx < 0 {
    return
  }
  let nodes = sheet.col_tree.nodes
  if nodes[idx].max_c2 < qc1 {
    return
  }
  let l = nodes[idx].left
  if nodes[idx].c1 > qc2 {
    if l >= 0 {
      col_tree_overlap_query(sheet, l, qc1, qc2, qr1, qr2, slots)
    }
    return
  }
  if l >= 0 {
    col_tree_overlap_query(sheet, l, qc1, qc2, qr1, qr2, slots)
  }
  if nodes[idx].c2 >= qc1 {
    range_tree_overlap_query(nodes[idx].tree, qr1, qr2, slots)
  }
  let r = nodes[idx].right
  if r >= 0 {
    col_tree_overlap_query(sheet, r, qc1, qc2, qr1, qr2, slots)
  }
}

///|
/// Appends the slots in `tree` whose row interval overlaps `[qr1, qr2]`.
fn range_tree_overlap_query(
  tree : RangeTree,
  qr1 : Int32,
  qr2 : Int32,
  slots : Array[Int32],
) -> Unit {
  let root = tree.root
  if root < 0 || tree.nodes[root].max_end < qr1 {
    return
  }
  range_node_overlap_query(tree.nodes, root, qr1, qr2, slots)
}

///|
fn range_node_overlap_query(
  nodes : Array[RangeNode],
  idx : Int32,
  qr1 : Int32,
  qr2 : Int32,
  slots : Array[Int32],
) -> Unit {
  if idx < 0 {
    return
  }
  let r1 = nodes[idx].r1
  if r1 > qr2 {
    let l = nodes[idx].left
    if l >= 0 {
      range_node_overlap_query(nodes, l, qr1, qr2, slots)
    }
    return
  }
  if nodes[idx].max_end < qr1 {
    return
  }
  let l = nodes[idx].left
  if l >= 0 {
    range_node_overlap_query(nodes, l, qr1, qr2, slots)
  }
  if nodes[idx].r2 >= qr1 {
    let list = nodes[idx].slots
    for k in 0..<list.length() {
      slots.push(list[k])
    }
  }
  let r = nodes[idx].right
  if r >= 0 {
    range_node_overlap_query(nodes, r, qr1, qr2, slots)
  }
}

///|
/// What the console's self-check panel shows. O(column buckets), so a render
/// can read it without measuring something it disturbs.
pub fn sheet_stats(sheet : Sheet) -> SheetStats {
  let mut max_bucket = 0
  let mut buckets = 0
  let nodes = sheet.col_tree.nodes
  for i in 0..<nodes.length() {
    let count = nodes[i].tree.count
    if count > 0 {
      buckets = buckets + 1
      if count > max_bucket {
        max_bucket = count
      }
    }
  }
  SheetStats::{
    ranges: sheet.live_ranges,
    max_bucket,
    buckets,
    gen: sheet.gen.to_int(),
    recomputes: sheet.total_recomputes.to_int(),
  }
}

///|
test "the ring is reported in order and the pollution is not part of it" {
  let sheet = new_sheet(4, 4)
  ignore(set_cell(sheet, 0, 0, "=B1"))
  ignore(set_cell(sheet, 1, 0, "=C1"))
  ignore(set_cell(sheet, 2, 0, "=A1"))
  ignore(set_cell(sheet, 0, 1, "=A1+1"))
  let ring = cycle_path(sheet, 1, 0)
  assert_eq(ring.length(), 3)
  // Starts at the cell that was asked for, then follows the path.
  assert_eq(ring[0], (1, 0))
  assert_eq(ring[1], (2, 0))
  assert_eq(ring[2], (0, 0))
  // A2 consumes the loop and is #CYCLE!, but it is not on the loop.
  assert_eq(cycle_path(sheet, 0, 1).length(), 0)
  assert_true(is_error(value_at(sheet, 0, 1)))
}

///|
test "breaking the loop forgets the ring" {
  let sheet = new_sheet(3, 3)
  ignore(set_cell(sheet, 0, 0, "=B1"))
  ignore(set_cell(sheet, 1, 0, "=A1"))
  assert_eq(cycle_path(sheet, 0, 0).length(), 2)
  ignore(set_cell(sheet, 1, 0, "7"))
  assert_eq(cycle_path(sheet, 0, 0).length(), 0)
}

///|
test "stats count live rectangles and the busiest bucket" {
  let sheet = new_sheet(6, 8)
  for r in 0..<4 {
    ignore(set_cell(sheet, 0, r, "1"))
  }
  ignore(set_cell(sheet, 4, 0, "=SUM(A1:A4)"))
  ignore(set_cell(sheet, 4, 1, "=AVERAGE(A1:A4)"))
  let s = sheet_stats(sheet)
  assert_eq(s.ranges, 2)
  assert_eq(s.buckets, 1)
  assert_eq(s.max_bucket, 2)
  // Rewriting a formula deletes the old rectangle in place and reuses its slot.
  ignore(set_cell(sheet, 4, 1, "=SUM(A1:A4)"))
  let after = sheet_stats(sheet)
  assert_eq(after.ranges, 2)
  assert_true(after.recomputes > 0)
}

///|
/// Cells whose text or displayed value contains `needle`, case-insensitively,
/// row-major, capped at `limit`.
///
/// Two channels on purpose: a sheet where `=A1*2` shows 80 has to match both
/// "A1" and "80", because those are the two things a user types when looking for
/// it. Case folding is ASCII, like every other text function here.
pub fn find_all(
  sheet : Sheet,
  needle : String,
  limit : Int32,
) -> Array[(Int32, Int32)] {
  let out : Array[(Int32, Int32)] = []
  let wanted = map_case(needle, false)
  if wanted.length() == 0 || limit <= 0 {
    return out
  }
  let cols = sheet.cols
  let texts = sheet.texts
  let values = sheet.values
  // Formatted numbers repeat heavily in real columns (a copied formula often
  // shows the same value in every cell); remember the last number's text so
  // the value channel does not allocate a fresh String per cell.
  let mut last_num = 0.0
  let mut last_text = ""
  let mut have_last = false
  let mut i = 0
  while i < texts.length() && out.length() < limit.to_int() {
    let text = texts[i]
    if text.length() > 0 {
      let mut hit = contains_ci(text, wanted)
      if !hit && !(values[i] is VBlank) {
        let shown = match values[i] {
          VNum(x) =>
            if have_last && x == last_num {
              last_text
            } else {
              let t = fmt_num(x)
              last_num = x
              last_text = t
              have_last = true
              t
            }
          other => to_text(other)
        }
        hit = contains_ci(shown, wanted)
      }
      if hit {
        let r = i / cols
        out.push((i - r * cols, r))
      }
    }
    i = i + 1
  }
  out
}

///|
test "find matches the text and the displayed value, case-insensitively" {
  let sheet = new_sheet(4, 3)
  ignore(set_cell(sheet, 0, 0, "40"))
  ignore(set_cell(sheet, 1, 0, "=A1*2"))
  ignore(set_cell(sheet, 2, 0, "80"))
  // B1 shows 80 through its formula, C1 is a literal 80.
  assert_eq(find_all(sheet, "80", 10), [(1, 0), (2, 0)])
  // The formula's text, with a different case.
  assert_eq(find_all(sheet, "a1", 10), [(1, 0)])
  assert_eq(find_all(sheet, "40", 10), [(0, 0)])
  // No match, an empty needle, and a cap of one all behave.
  assert_eq(find_all(sheet, "zzz", 10).length(), 0)
  assert_eq(find_all(sheet, "", 10).length(), 0)
  assert_eq(find_all(sheet, "8", 1).length(), 1)
}

///|
/// How many provenance edges the panel is allowed to ask for. A rectangle over a
/// large area multiplies the frontier fast, so the walk is hard-capped instead of
/// trusting `depth` alone.
const PROV_CAP : Int32 = 200

///|
fn chain_has(out : Array[(Int32, Int32, Int32)], cell : Int32) -> Bool {
  for i in 0..<out.length() {
    if out[i].0 == cell {
      return true
    }
  }
  false
}

///|
/// Provenance chain for a cell: for each level, the cells feeding it. Bounded by
/// `depth` *and* by `PROV_CAP` so a pathological sheet cannot freeze the panel.
pub fn provenance(
  sheet : Sheet,
  col : Int32,
  row : Int32,
  depth : Int32,
) -> Array[(Int32, Int32, Int32)] {
  let out : Array[(Int32, Int32, Int32)] = []
  match idx_of(sheet, col, row) {
    None => out
    Some(start) => {
      let mut frontier : Array[Int32] = [start]
      let mut level = 0
      while level < depth && frontier.length() > 0 && out.length() < PROV_CAP {
        let next : Array[Int32] = []
        for k in 0..<frontier.length() {
          let node = frontier[k]
          let precs = precedent_list(sheet, node)
          for j in 0..<precs.length() {
            let p = precs[j]
            if p != start && out.length() < PROV_CAP && !chain_has(out, p) {
              out.push((p, level + 1, node))
              next.push(p)
            }
          }
        }
        frontier = next
        level = level + 1
      }
      out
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

///|
/// Evaluates a formula during a sweep. A top-level in-bounds `SUM(range)`
/// uses the per-page non-blank counters to skip all-blank pages; everything
/// else (and out-of-bounds ranges, whose first-error order matters) falls back
/// to `eval_ast`.
fn eval_formula(sheet : Sheet, ast : Ast) -> Value {
  match ast {
    ACall(name, args) =>
      if name == "SUM" && args.length() == 1 {
        match args[0] {
          ARange(c1, r1, c2, r2) => {
            let lo_c = if c1 < c2 { c1 } else { c2 }
            let hi_c = if c1 < c2 { c2 } else { c1 }
            let lo_r = if r1 < r2 { r1 } else { r2 }
            let hi_r = if r1 < r2 { r2 } else { r1 }
            if lo_c < 0 || lo_r < 0 || hi_c >= sheet.cols || hi_r >= sheet.rows {
              eval_ast(ast, sheet.values, sheet.cols)
            } else {
              sum_range_sheet(sheet, lo_c, hi_c, lo_r, hi_r)
            }
          }
          _ => eval_call(name, args, sheet.values, sheet.cols)
        }
      } else {
        eval_call(name, args, sheet.values, sheet.cols)
      }
    _ => eval_ast(ast, sheet.values, sheet.cols)
  }
}

///|
fn sum_range_sheet(
  sheet : Sheet,
  lo_c : Int32,
  hi_c : Int32,
  lo_r : Int32,
  hi_r : Int32,
) -> Value {
  let cols = sheet.cols
  let values = sheet.values
  let pages = sheet.value_page_nonblank
  let mut sum = 0.0
  // Small rectangles (the common `=SUM(B1:B2)` shape) are cheaper to walk
  // directly than to pay the per-row page index and the next-page division;
  // large ranges still take the blank-page skip below.
  if (hi_r - lo_r + 1) * (hi_c - lo_c + 1) <= 16 {
    if lo_c == hi_c {
      // The usual `=SUM(B1:B2)` shape is one column: a flat stride walk with
      // no inner column loop.
      let mut idx = lo_r * cols + lo_c
      let mut r = lo_r
      while r <= hi_r {
        match values[idx] {
          VNum(x) => sum = sum + x
          VErr(e) => return VErr(e)
          _ => ()
        }
        r = r + 1
        idx = idx + cols
      }
      return VNum(sum)
    }
    let mut r = lo_r
    while r <= hi_r {
      let base = r * cols
      let mut c = lo_c
      while c <= hi_c {
        match values[base + c] {
          VNum(x) => sum = sum + x
          VErr(e) => return VErr(e)
          _ => ()
        }
        c = c + 1
      }
      r = r + 1
    }
    return VNum(sum)
  }
  if lo_c == hi_c {
    // Single column: jump over whole pages with no non-blank value. The page
    // boundary is tracked so a non-blank page is a flat stride walk (no
    // division or page lookup per row); only crossing a page pays for one.
    let mut r = lo_r
    let mut idx = lo_r * cols + lo_c
    let mut page = idx / PAGED_PAGE
    let mut page_end = (page + 1) * PAGED_PAGE
    while r <= hi_r {
      if pages[page] == 0 {
        let next_idx = page_end - lo_c
        let mut next_r = (next_idx + cols - 1) / cols
        if next_r <= r {
          next_r = r + 1
        }
        r = next_r
        if r <= hi_r {
          idx = r * cols + lo_c
          page = idx / PAGED_PAGE
          page_end = (page + 1) * PAGED_PAGE
        }
      } else {
        while r <= hi_r && idx < page_end {
          match values[idx] {
            VNum(x) => sum = sum + x
            VErr(e) => return VErr(e)
            _ => ()
          }
          r = r + 1
          idx = idx + cols
        }
        if r <= hi_r {
          page = idx / PAGED_PAGE
          page_end = (page + 1) * PAGED_PAGE
        }
      }
    }
  } else {
    let mut r = lo_r
    while r <= hi_r {
      let base = r * cols
      let p0 = (base + lo_c) / PAGED_PAGE
      let p1 = (base + hi_c) / PAGED_PAGE
      let mut blank_row = true
      let mut p = p0
      while p <= p1 {
        if pages[p] != 0 {
          blank_row = false
          break
        }
        p = p + 1
      }
      if !blank_row {
        let mut c = lo_c
        while c <= hi_c {
          match values[base + c] {
            VNum(x) => sum = sum + x
            VErr(e) => return VErr(e)
            _ => ()
          }
          c = c + 1
        }
      }
      r = r + 1
    }
  }
  VNum(sum)
}
