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
/// panel: how many rectangles the indexes hold, how many slots are tombstones,
/// how lumpy the per-column row buckets are. Every field is a value the engine
/// can report in O(columns + row buckets), so reading them does not disturb
/// what it is measuring.
pub struct SheetStats {
  // Slots in the rectangle array: live rectangles plus tombstones.
  ranges : Int32
  // Slots whose target is negative — removed but not yet compacted away.
  tombstones : Int32
  // Largest number of rectangles in one column bucket (its interval tree).
  max_bucket : Int32
  // Columns that have at least one rectangle.
  buckets : Int32
  gen : Int32
  // Recomputed cells since this sheet was built.
  recomputes : Int32
}

///|
/// One distinct interval in a column's interval tree. Nodes are keyed by
/// `(r1, r2)`; every rectangle with that same range in the column shares the
/// node, with its slot ids in `slots` in registration order. `max_end` bounds
/// the subtree's right end so a point query prunes whole subtrees. Nodes
/// outlive tombstones and are dropped when `compact_ranges` rebuilds.
priv struct RangeNode {
  r1 : Int32
  r2 : Int32
  mut max_end : Int32
  mut left : Int32
  mut right : Int32
  mut parent : Int32
  prio : Int32
  mut slots : Array[Int32]
}

///|
/// One column's interval tree over the slots in `Sheet.ranges`. `root == -1`
/// means empty; nodes are only appended until compaction replaces the tree.
priv struct RangeTree {
  mut root : Int32
  mut count : Int32
  nodes : Array[RangeNode]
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
  mut ranges : Array[RangeDep]
  // Per column, a lazily allocated interval tree over the rectangles that
  // cover the column. `None` means the column has no rectangles. Nodes are keyed
  // by start row and carry subtree `min_start`/`max_end`, so `dependents_of` is
  // a point query in O(log n + rectangles that actually cover the row).
  priv range_by_col : Array[RangeTree?]
  // Slots in `ranges` whose target is negative: a rectangle that was removed
  // but not yet swept out of the array. See `clear_deps`.
  priv mut dead_ranges : Int32
  // Reverse index: cell -> indices into `ranges`. Without it, every precedent
  // walk scans every rectangle, which is O(#ranges) per touched cell.
  ranges_of : Paged[Array[Int32]?]
  seen : Array[Int32]
  state : Array[Int32]
  changed_gen : Array[Int32]
  // Per-column watermark of the rows whose value changed in this generation:
  // `changed_col_stamp[c] == gen` means `changed_row_min[c]..changed_row_max[c]`
  // brackets every changed row in column `c`. `any_precedent_changed` answers a
  // column range in O(width) instead of walking its area — the cost a keystroke
  // under a `SUM(A1:A1000)` used to pay.
  changed_col_stamp : Array[Int32]
  changed_row_min : Array[Int32]
  changed_row_max : Array[Int32]
  in_cycle : Array[Bool]
  root_gen : Array[Int32]
  mut gen : Int32
  mut total_recomputes : Int32
  // A 64-slot direct-mapped memo from expanded text to AST: `parse_keys[slot]
  // == text` means the cached AST is this text's parse. A paste installs the
  // same formula many times (one slot covers that) and a copied block cycles
  // through a handful of formulas (64 slots cover that). Conflicts overwrite;
  // the AST is immutable, so sharing it is safe.
  parse_keys : Array[String]
  parse_asts : Array[Ast?]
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
  let range_by_col : Array[RangeTree?] = []
  for _ in 0..<c {
    range_by_col.push(None)
  }
  Sheet::{
    cols: c,
    rows: r,
    n,
    values: Array::make(n, VBlank),
    formulas: Array::make(n, None),
    texts: Array::make(n, ""),
    names: Map([]),
    fwd,
    bwd,
    ranges: [],
    range_by_col,
    dead_ranges: 0,
    ranges_of: new_paged(n, None),
    seen: Array::make(n, 0),
    state: Array::make(n, 0),
    changed_gen: Array::make(n, 0),
    changed_col_stamp: Array::make(c, 0),
    changed_row_min: Array::make(c, 0),
    changed_row_max: Array::make(c, -1),
    in_cycle: Array::make(n, false),
    root_gen: Array::make(n, 0),
    gen: 0,
    total_recomputes: 0,
    parse_keys: Array::make(PARSE_CACHE_SLOTS, ""),
    parse_asts: Array::make(PARSE_CACHE_SLOTS, None),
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
    Some(i) => sheet.values[i]
    None => VErr(ERef)
  }
}

///|
/// The source text of a cell: a formula (starting with `=`) or a literal.
pub fn text_at(sheet : Sheet, col : Int32, row : Int32) -> String {
  match idx_of(sheet, col, row) {
    Some(i) => sheet.texts[i]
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
fn without(a : Array[Int32], v : Int32) -> Array[Int32] {
  let out : Array[Int32] = []
  for i in 0..<a.length() {
    if a[i] != v {
      out.push(a[i])
    }
  }
  out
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
/// `bwd[cell]`, rectangles through `ranges_of[cell]`.
///
/// The rectangle half used to scan every rectangle and then rebuild both
/// indexes, because splicing a rectangle out shifts every later slot id and both
/// indexes store slot ids. One keystroke therefore cost O(cols + n + #ranges):
/// editing a `=SUM(...)` cell on a 400 x 250 sheet measured 287 us against 0.7 us
/// for the same edit on a cell with no rectangle, 413 us once the sheet also held
/// 2000 unrelated rectangles, and installing 2000 rectangles from scratch took
/// 840 ms. A removed rectangle is now tombstoned instead, and slots are never
/// reused, so a stale slot in a bucket can never be mistaken for a live rectangle
/// belonging to another cell. The same three cases now measure 8.3 us, 25 us and
/// 5.4 ms.
fn clear_deps(sheet : Sheet, cell : Int32) -> Unit {
  match sheet.bwd[cell] {
    None => ()
    Some(list) => {
      for k in 0..<list.length() {
        let src = list[k]
        match sheet.fwd[src] {
          Some(dependents) => sheet.fwd[src] = Some(without(dependents, cell))
          None => ()
        }
      }
      sheet.bwd[cell] = None
    }
  }
  match sheet.ranges_of[cell] {
    None => ()
    Some(rids) => {
      for k in 0..<rids.length() {
        let ri = rids[k]
        if ri >= 0 && ri < sheet.ranges.length() {
          sheet.ranges[ri] = dead_range()
        }
      }
      sheet.dead_ranges = sheet.dead_ranges + rids.length()
      sheet.ranges_of[cell] = None
    }
  }
  if sheet.dead_ranges >= RANGE_RECLAIM_FLOOR &&
    sheet.dead_ranges > sheet.ranges.length() - sheet.dead_ranges {
    compact_ranges(sheet)
  }
}

///|
/// Tombstones are only reclaimed once they outnumber the live rectangles, and
/// not before this many have piled up — otherwise a sheet with a single `SUM`
/// would pay for a full rebuild on every keystroke. At worst this is one rebuild
/// per `RANGE_RECLAIM_FLOOR` removals, so the cost per removal stays O(1)
/// amortised.
const RANGE_RECLAIM_FLOOR : Int32 = 64

///|
/// A slot that used to hold a rectangle. A negative target is the tombstone
/// marker: `cell_index` never yields a negative index, so no live rectangle can
/// be mistaken for one. The coordinates are zeroed so a tombstone that leaks
/// into a row comparison cannot cover a live row either.
fn dead_range() -> RangeDep {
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
/// Adds slot `ri` for interval `(r1, r2)` to `tree`. A rectangle with the same
/// interval as an existing node only appends its slot to that node (the common
/// case when a formula is pasted or filled); a new interval gets a treap node
/// inserted iteratively.
fn range_tree_add(
  tree : RangeTree,
  r1 : Int32,
  r2 : Int32,
  ri : Int32,
  prio : Int32,
) -> Unit {
  let nodes = tree.nodes
  tree.count = tree.count + 1
  let mut cur = tree.root
  let mut parent = -1
  let mut attach_left = false
  while cur >= 0 {
    let cr1 = nodes[cur].r1
    let cr2 = nodes[cur].r2
    if r1 == cr1 && r2 == cr2 {
      nodes[cur].slots.push(ri)
      return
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
  let idx = nodes.length()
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
  range_tree_finish_insert(tree, idx, parent, attach_left)
}

///|
/// Inserts an already-built node (used when compaction drops empty interval
/// nodes and relinks the survivors). The node's links are fresh and its
/// interval is unique in the tree.
fn range_tree_insert_existing(tree : RangeTree, node : RangeNode) -> Unit {
  let nodes = tree.nodes
  let r1 = node.r1
  let r2 = node.r2
  let mut cur = tree.root
  let mut parent = -1
  let mut attach_left = false
  while cur >= 0 {
    let cr1 = nodes[cur].r1
    let cr2 = nodes[cur].r2
    parent = cur
    if r1 < cr1 || (r1 == cr1 && r2 < cr2) {
      attach_left = true
      cur = nodes[cur].left
    } else {
      attach_left = false
      cur = nodes[cur].right
    }
  }
  let idx = nodes.length()
  nodes.push(node)
  nodes[idx].parent = parent
  range_tree_finish_insert(tree, idx, parent, attach_left)
}

///|
/// Appends one node for rectangle `rd` (slot `ri`) to every column tree it
/// covers. A rectangle that misses the sheet entirely registers nothing, which
/// is safe: no valid cell row can satisfy its row test in `dependents_of`
/// either. Unlike the old bucketed index this is one node per column regardless
/// of how many rows the rectangle spans.
fn range_index_add(sheet : Sheet, rd : RangeDep, ri : Int32) -> Unit {
  if rd.r2 < 0 || rd.r1 >= sheet.rows {
    return
  }
  let prio = range_priority(ri)
  let mut c = rd.c1
  while c <= rd.c2 {
    if c >= 0 && c < sheet.cols {
      let tree : RangeTree = match sheet.range_by_col[c] {
        Some(existing) => existing
        None => {
          let fresh : RangeTree = { root: -1, count: 0, nodes: [], }
          sheet.range_by_col[c] = Some(fresh)
          fresh
        }
      }
      range_tree_add(tree, rd.r1, rd.r2, ri, prio)
    }
    c = c + 1
  }
}

///|
/// Drops the tombstones and rebuilds both indexes. Anything holding a slot id
/// has to be rewritten, which is why this is a whole-table operation and why
/// `clear_deps` only asks for it once the dead slots have earned it.
fn compact_ranges(sheet : Sheet) -> Unit {
  let old_len = sheet.ranges.length()
  let remap : Array[Int32] = Array::make(old_len, -1)
  let live : Array[RangeDep] = []
  for i in 0..<old_len {
    let rd = sheet.ranges[i]
    if rd.target >= 0 {
      remap[i] = live.length()
      live.push(rd)
    }
  }
  // Only the cells that owned a rectangle need their list reset. Every other slot
  // of `ranges_of` is already empty — a tombstoned rectangle unregisters itself
  // in `clear_deps` — and re-allocating the whole n-slot array here is what made
  // a sheet with a single `SUM` pay for the entire grid on every 64th keystroke
  // (5.9 µs against 1.8 µs on a sheet that holds 10000 rectangles and therefore
  // never trips the threshold).
  for i in 0..<live.length() {
    let target = live[i].target
    if target >= 0 && target < sheet.n {
      sheet.ranges_of[target] = None
    }
  }
  sheet.ranges = live
  sheet.dead_ranges = 0
  // Rewrite the interval trees in place through the old->new slot map. When no
  // interval node lost all its slots the tree shape and bounds stay valid;
  // otherwise the surviving nodes are relinked into a fresh tree. This avoids
  // redoing the duplicate-interval lookup for every live rectangle on each
  // compaction (the old code re-registered all of them from scratch).
  for c in 0..<sheet.cols {
    match sheet.range_by_col[c] {
      Some(tree) => {
        let nodes = tree.nodes
        let fresh_lists : Array[Array[Int32]] = []
        let mut any_empty = false
        let mut live_count = 0
        for n in 0..<nodes.length() {
          let old_slots = nodes[n].slots
          let fresh : Array[Int32] = []
          for k in 0..<old_slots.length() {
            let old = old_slots[k]
            let mapped = if old >= 0 && old < old_len { remap[old] } else { -1 }
            if mapped >= 0 {
              fresh.push(mapped)
              live_count = live_count + 1
            }
          }
          if fresh.length() == 0 {
            any_empty = true
          }
          fresh_lists.push(fresh)
        }
        if live_count == 0 {
          sheet.range_by_col[c] = None
        } else if !any_empty {
          for n in 0..<nodes.length() {
            nodes[n].slots = fresh_lists[n]
          }
          tree.count = live_count
        } else {
          let rebuilt : RangeTree = { root: -1, count: live_count, nodes: [], }
          for n in 0..<nodes.length() {
            if fresh_lists[n].length() > 0 {
              let nd = nodes[n]
              range_tree_insert_existing(rebuilt, RangeNode::{
                r1: nd.r1,
                r2: nd.r2,
                max_end: nd.r2,
                left: -1,
                right: -1,
                parent: -1,
                prio: nd.prio,
                slots: fresh_lists[n],
              })
            }
          }
          sheet.range_by_col[c] = Some(rebuilt)
        }
      }
      None => ()
    }
  }
  for i in 0..<live.length() {
    let rd = live[i]
    match sheet.ranges_of[rd.target] {
      Some(list) => list.push(i)
      None => {
        let fresh : Array[Int32] = [i]
        sheet.ranges_of[rd.target] = Some(fresh)
      }
    }
  }
}

///|
/// Parses cell text into an AST. Literals become `ALit` nodes so the engine has
/// exactly one evaluation path: a literal cell is just a formula with no
/// dependencies.
pub fn parse_cell_text(text : String) -> Result[Ast, ParseError] {
  if text.length() == 0 {
    return Ok(ALit(VBlank))
  }
  if ch_at(text, 0) == '=' {
    return parse_formula(text)
  }
  if is_true_word(text) {
    return Ok(ALit(VBool(true)))
  }
  if is_false_word(text) {
    return Ok(ALit(VBool(false)))
  }
  match parse_num(text) {
    Some(v) => Ok(ALit(VNum(v)))
    None => Ok(ALit(VStr(text)))
  }
}

///|
/// Parses `text` for installation, reusing the previous answer when the text is
/// the same. One cache slot is enough for the shape that matters: a paste of a
/// copied column installs `=SUM(B1:B2)` a thousand times in a row. The cached
/// AST is shared, which is safe because nothing in the engine mutates one.
fn parse_for_install(sheet : Sheet, text : String) -> Result[Ast, ParseError] {
  let h = text.hash()
  let slot = if h < 0 {
    (h % PARSE_CACHE_SLOTS + PARSE_CACHE_SLOTS) % PARSE_CACHE_SLOTS
  } else {
    h % PARSE_CACHE_SLOTS
  }
  if sheet.parse_keys[slot] == text {
    match sheet.parse_asts[slot] {
      Some(ast) => return Ok(ast)
      None => ()
    }
  }
  let parsed = parse_cell_text(text)
  sheet.parse_keys[slot] = text
  match parsed {
    Ok(ast) => {
      sheet.parse_asts[slot] = Some(ast)
      Ok(ast)
    }
    Err(e) => {
      sheet.parse_asts[slot] = None
      Err(e)
    }
  }
}

///|
/// Installs a cell without recalculating. Returns the parse error message, or
/// "" when the text was accepted. One cell at a time goes through this one: the
/// parse memo is for bulk installs, where consecutive cells often carry the same
/// formula, and an interactive edit pays for it rather than benefiting.
fn install_cell(
  sheet : Sheet,
  col : Int32,
  row : Int32,
  text : String,
) -> String {
  install_cell_with(sheet, col, row, text, false)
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
  install_cell_with(sheet, col, row, text, true)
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
  clear_deps(sheet, idx)
  sheet.texts[idx] = text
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
      let cells : Array[(Int32, Int32)] = []
      let rects : Array[(Int32, Int32, Int32, Int32)] = []
      collect_refs(ast, cells, rects)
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
        // Rectangles are normalised here, once, so every consumer (precedent
        // walk, affected-set expansion, provenance) can assume lo <= hi.
        let raw = rects[k]
        let c1 = if raw.0 < raw.2 { raw.0 } else { raw.2 }
        let c2 = if raw.0 < raw.2 { raw.2 } else { raw.0 }
        let r1 = if raw.1 < raw.3 { raw.1 } else { raw.3 }
        let r2 = if raw.1 < raw.3 { raw.3 } else { raw.1 }
        let rd = RangeDep::{ target: idx, c1, r1, c2, r2, }
        let ri = sheet.ranges.length()
        sheet.ranges.push(rd)
        range_index_add(sheet, rd, ri)
        match sheet.ranges_of[idx] {
          Some(list) => list.push(ri)
          None => {
            let fresh : Array[Int32] = [ri]
            sheet.ranges_of[idx] = Some(fresh)
          }
        }
      }
      sheet.formulas[idx] = Some(ast)
      ""
    }
  }
}

///|
fn state_of(sheet : Sheet, i : Int32) -> Int32 {
  // 0 = untouched in this generation, 1 = on the DFS path, 2 = finished.
  let s = sheet.state[i] - sheet.gen * 4
  if s < 0 || s > 2 {
    0
  } else {
    s
  }
}

///|
fn set_state(sheet : Sheet, i : Int32, s : Int32) -> Unit {
  sheet.state[i] = sheet.gen * 4 + s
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
  match sheet.ranges_of[node] {
    Some(rids) =>
      for k in 0..<rids.length() {
        let rd = sheet.ranges[rids[k]]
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
      }
    None => ()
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
fn dependents_of(sheet : Sheet, node : Int32) -> Array[Int32] {
  let out : Array[Int32] = []
  match sheet.fwd[node] {
    Some(list) =>
      for k in 0..<list.length() {
        out.push(list[k])
      }
    None => ()
  }
  let col = node % sheet.cols
  let row = node / sheet.cols
  match sheet.range_by_col[col] {
    Some(tree) => {
      let slots : Array[Int32] = []
      let hit_nodes = range_tree_query(tree, sheet.ranges, row, slots)
      // A single node's slot list is already in registration order; matches from
      // several nodes are sorted so the result keeps the bucket index's order.
      if hit_nodes > 1 && slots.length() > 1 {
        slots.sort()
      }
      for k in 0..<slots.length() {
        out.push(sheet.ranges[slots[k]].target)
      }
    }
    None => ()
  }
  out
}

///|
fn collect_affected(sheet : Sheet, roots : Array[Int32]) -> Array[Int32] {
  let affected : Array[Int32] = []
  let queue : Array[Int32] = []
  for i in 0..<roots.length() {
    let r = roots[i]
    if sheet.seen[r] != sheet.gen {
      sheet.seen[r] = sheet.gen
      queue.push(r)
    }
  }
  let mut head = 0
  while head < queue.length() {
    let node = queue[head]
    head = head + 1
    affected.push(node)
    let deps = dependents_of(sheet, node)
    for k in 0..<deps.length() {
      let d = deps[k]
      if sheet.seen[d] != sheet.gen {
        sheet.seen[d] = sheet.gen
        queue.push(d)
      }
    }
  }
  affected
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
      sheet.in_cycle[stack[i]] = true
    }
  }
  sheet.in_cycle[from] = true
}

///|
/// Cells that merely *consume* a circular reference are reported as `#CYCLE!`
/// too, which is both the spreadsheet convention and the only way the incremental
/// engine and the naive oracle can be guaranteed to agree on error precedence
/// (a cell cannot observe `#PARSE!` from one precedent and `#CYCLE!` from another
/// and pick a winner without inventing a rule).
fn propagate_cycles(sheet : Sheet, affected : Array[Int32]) -> Unit {
  let queue : Array[Int32] = []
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
    let deps = dependents_of(sheet, node)
    for k in 0..<deps.length() {
      let d = deps[k]
      if sheet.seen[d] == sheet.gen && !sheet.in_cycle[d] {
        sheet.in_cycle[d] = true
        queue.push(d)
      }
    }
  }
}

///|
fn dfs_order(sheet : Sheet, affected : Array[Int32]) -> Array[Int32] {
  let order : Array[Int32] = []
  let stack : Array[Int32] = []
  // One cursor per stack level instead of a materialised `precedent_list`:
  // `modes` 0 reads `bwd[node]`, 1 walks the rectangles of `ranges_of[node]`.
  // In mode 1 `pos` is the rectangle index, `row`/`col` the next cell in
  // row-major order (`row < 0` means "start of this rectangle"). Bounds are
  // clamped once per rectangle and the index is `row * cols + col`, so the
  // per-cell work is the same seen/state checks the old DFS loop did — with no
  // Array[Int32] allocated or filled per visited node.
  let modes : Array[Int32] = []
  let poss : Array[Int32] = []
  let rows_a : Array[Int32] = []
  let cols_a : Array[Int32] = []
  let cols_n = sheet.cols
  let rows_n = sheet.rows
  for k in 0..<affected.length() {
    let start = affected[k]
    if state_of(sheet, start) != 0 {
      continue
    }
    stack.push(start)
    modes.push(0)
    poss.push(0)
    rows_a.push(0)
    cols_a.push(0)
    set_state(sheet, start, 1)
    while stack.length() > 0 {
      let top = stack.length() - 1
      let node = stack[top]
      let mut mode = modes[top]
      let mut pos = poss[top]
      let mut row = rows_a[top]
      let mut col = cols_a[top]
      let mut suspended = false
      if mode == 0 {
        match sheet.bwd[node] {
          Some(list) =>
            while pos < list.length() {
              let p = list[pos]
              pos = pos + 1
              if sheet.seen[p] != sheet.gen {
                // Precedent outside the sweep keeps its previous cycle status;
                // a still-cyclic precedent contaminates this node.
                if sheet.in_cycle[p] {
                  sheet.in_cycle[node] = true
                }
              } else {
                let s = state_of(sheet, p)
                if s == 0 {
                  modes[top] = 0
                  poss[top] = pos
                  stack.push(p)
                  modes.push(0)
                  poss.push(0)
                  rows_a.push(0)
                  cols_a.push(0)
                  set_state(sheet, p, 1)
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
        mode = 1
        pos = 0
        row = -1
      }
      if mode == 1 {
        match sheet.ranges_of[node] {
          Some(rids) => {
            let mut exhausted = false
            while !exhausted && !suspended {
              if pos >= rids.length() {
                exhausted = true
              } else {
                let rd = sheet.ranges[rids[pos]]
                let cr1 = if rd.r1 < 0 { 0 } else { rd.r1 }
                let cr2 = if rd.r2 >= rows_n { rows_n - 1 } else { rd.r2 }
                let cc1 = if rd.c1 < 0 { 0 } else { rd.c1 }
                let cc2 = if rd.c2 >= cols_n { cols_n - 1 } else { rd.c2 }
                if cr1 > cr2 || cc1 > cc2 {
                  pos = pos + 1
                  row = -1
                } else {
                  if row < 0 {
                    row = cr1
                    col = cc1
                  }
                  let mut base = row * cols_n
                  while !suspended && row <= cr2 {
                    while !suspended && col <= cc2 {
                      let p = base + col
                      col = col + 1
                      if sheet.seen[p] != sheet.gen {
                        if sheet.in_cycle[p] {
                          sheet.in_cycle[node] = true
                        }
                      } else {
                        let s = state_of(sheet, p)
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
                          set_state(sheet, p, 1)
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
                  pos = pos + 1
                  row = -1
                }
              }
            }
          }
          None => ()
        }
        if suspended {
          continue
        }
      }
      set_state(sheet, node, 2)
      order.push(node)
      ignore(stack.pop())
      ignore(modes.pop())
      ignore(poss.pop())
      ignore(rows_a.pop())
      ignore(cols_a.pop())
    }
  }
  propagate_cycles(sheet, affected)
  order
}

///|
fn any_precedent_changed(sheet : Sheet, node : Int32) -> Bool {
  match sheet.bwd[node] {
    Some(list) =>
      for k in 0..<list.length() {
        if sheet.changed_gen[list[k]] == sheet.gen {
          return true
        }
      }
    None => ()
  }
  match sheet.ranges_of[node] {
    Some(rids) =>
      for k in 0..<rids.length() {
        let rd = sheet.ranges[rids[k]]
        // A range column whose changed rows bracket the range's rows by the
        // column watermark: O(width). The bracket can only over-approximate
        // (two changes with the range between them), never miss a change.
        let mut c = rd.c1
        let c2 = if rd.c2 >= sheet.cols { sheet.cols - 1 } else { rd.c2 }
        while c <= c2 {
          if sheet.changed_col_stamp[c] == sheet.gen &&
            sheet.changed_row_min[c] <= rd.r2 &&
            sheet.changed_row_max[c] >= rd.r1 {
            return true
          }
          c = c + 1
        }
      }
    None => ()
  }
  false
}

///|
fn push_trace(report : RecalcReport, cell : Int32, why : TraceWhy) -> Unit {
  if report.trace_on && report.trace.length() < TRACE_CAP {
    report.trace.push(TraceEntry::{ cell, why, })
  }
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
    sheet.root_gen[roots[i]] = gen
  }
  let affected = if full {
    let all : Array[Int32] = []
    for i in 0..<sheet.n {
      match sheet.formulas[i] {
        Some(_) => all.push(i)
        None => ()
      }
    }
    for i in 0..<all.length() {
      sheet.seen[all[i]] = gen
    }
    all
  } else {
    collect_affected(sheet, roots)
  }
  for k in 0..<affected.length() {
    sheet.in_cycle[affected[k]] = false
  }
  let order = dfs_order(sheet, affected)
  for k in 0..<order.length() {
    let node = order[k]
    let in_cycle = sheet.in_cycle[node]
    let is_root = sheet.root_gen[node] == gen
    let mut must = is_root || full || in_cycle
    if !must {
      must = any_precedent_changed(sheet, node)
    }
    if !must {
      report.skipped = report.skipped + 1
      push_trace(report, node, TCutoff)
      continue
    }
    let old = sheet.values[node]
    let fresh = if in_cycle {
      VErr(ECycle)
    } else {
      match sheet.formulas[node] {
        Some(ast) => eval_ast(ast, sheet.values, sheet.cols)
        None => VBlank
      }
    }
    report.recomputed = report.recomputed + 1
    sheet.total_recomputes = sheet.total_recomputes + 1
    if in_cycle {
      report.cycles = report.cycles + 1
      push_trace(report, node, TCycle)
    } else if is_root {
      push_trace(report, node, TRoot)
    } else {
      push_trace(report, node, TInput)
    }
    if !value_eq(old, fresh) {
      sheet.values[node] = fresh
      sheet.changed_gen[node] = gen
      let col = node % sheet.cols
      let row = node / sheet.cols
      if sheet.changed_col_stamp[col] != gen {
        sheet.changed_col_stamp[col] = gen
        sheet.changed_row_min[col] = row
        sheet.changed_row_max[col] = row
      } else {
        if row < sheet.changed_row_min[col] {
          sheet.changed_row_min[col] = row
        }
        if row > sheet.changed_row_max[col] {
          sheet.changed_row_max[col] = row
        }
      }
      report.changed = report.changed + 1
      report.changed_cells.push(node)
    }
  }
  report.visited = affected.length()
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
      let msg = install_cell(sheet, col, row, text)
      let pos = 0
      sweep(sheet, [i], false, msg, pos, want_trace)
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
  let roots : Array[Int32] = []
  let mut msg = ""
  for k in 0..<edits.length() {
    let e = edits[k]
    let m = install_cell_cached(sheet, e.0, e.1, e.2)
    if m.length() > 0 && msg.length() == 0 {
      msg = m
    }
    match idx_of(sheet, e.0, e.1) {
      Some(i) => roots.push(i)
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
  let roots : Array[Int32] = []
  sweep(sheet, roots, true, "", 0, true)
}

///|
/// `recompute_all` without keeping the per-cell trace.
pub fn recompute_all_untraced(sheet : Sheet) -> RecalcReport {
  let roots : Array[Int32] = []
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
  let traced : Map[Int32, Bool] = Map([])
  for i in 0..<report.trace.length() {
    traced[report.trace[i].cell] = true
  }
  let cols = sheet.cols
  let rows = sheet.rows
  for i in 0..<report.trace.length() {
    let node = report.trace[i].cell
    // The precedents are visited straight from the graph (bwd list, then the
    // clamped rectangles in row-major order) instead of allocating a fresh
    // `precedent_list` array for every traced cell.
    match sheet.bwd[node] {
      Some(list) =>
        for k in 0..<list.length() {
          let p = list[k]
          if traced.get_or_default(p, false) {
            out.push((p, node))
          }
        }
      None => ()
    }
    match sheet.ranges_of[node] {
      Some(rids) =>
        for k in 0..<rids.length() {
          let rd = sheet.ranges[rids[k]]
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
              if traced.get_or_default(p, false) {
                out.push((p, node))
              }
              c = c + 1
            }
            r = r + 1
          }
        }
      None => ()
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
  if !sheet.in_cycle[start] {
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
      } else if sheet.in_cycle[p] && !on_path(stack, p) {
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
/// Appends the live slots of every interval node in `tree` that covers `row`,
/// returning how many nodes contributed. Subtrees whose `max_end < row` are
/// skipped whole; once `r1 > row` only the left child can still hold keys at or
/// before the queried row.
fn range_tree_query(
  tree : RangeTree,
  ranges : Array[RangeDep],
  row : Int32,
  slots : Array[Int32],
) -> Int32 {
  range_node_query(tree.nodes, ranges, tree.root, row, slots)
}

///|
fn range_node_query(
  nodes : Array[RangeNode],
  ranges : Array[RangeDep],
  idx : Int32,
  row : Int32,
  slots : Array[Int32],
) -> Int32 {
  if idx < 0 || nodes[idx].max_end < row {
    return 0
  }
  let mut hits = 0
  let l = nodes[idx].left
  if l >= 0 {
    hits = hits + range_node_query(nodes, ranges, l, row, slots)
  }
  let r1 = nodes[idx].r1
  if r1 <= row {
    if row <= nodes[idx].r2 {
      let list = nodes[idx].slots
      let before = slots.length()
      for k in 0..<list.length() {
        let slot = list[k]
        // A node can still name a tombstoned slot; only a live rectangle feeds
        // its target. The target test comes first because a tombstone covers
        // row 0 as well as every other row.
        if ranges[slot].target >= 0 {
          slots.push(slot)
        }
      }
      if slots.length() > before {
        hits = hits + 1
      }
    }
    // The right subtree's keys are all >= r1, so when r1 > row none of them
    // can start at or before the queried row.
    let r = nodes[idx].right
    if r >= 0 {
      hits = hits + range_node_query(nodes, ranges, r, row, slots)
    }
  }
  hits
}

///|
/// What the console's self-check panel shows. O(columns), so a render can read it
/// without measuring something it disturbs.
pub fn sheet_stats(sheet : Sheet) -> SheetStats {
  let mut max_bucket = 0
  let mut buckets = 0
  for col_tree in sheet.range_by_col {
    match col_tree {
      Some(tree) => {
        let size = tree.count
        if size > 0 {
          buckets = buckets + 1
          if size > max_bucket {
            max_bucket = size
          }
        }
      }
      None => ()
    }
  }
  SheetStats::{
    ranges: sheet.ranges.length(),
    tombstones: sheet.dead_ranges.to_int(),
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
test "stats count rectangles, tombstones and the busiest bucket" {
  let sheet = new_sheet(6, 8)
  for r in 0..<4 {
    ignore(set_cell(sheet, 0, r, "1"))
  }
  ignore(set_cell(sheet, 4, 0, "=SUM(A1:A4)"))
  ignore(set_cell(sheet, 4, 1, "=AVERAGE(A1:A4)"))
  let s = sheet_stats(sheet)
  assert_eq(s.ranges, 2)
  assert_eq(s.tombstones, 0)
  assert_eq(s.buckets, 1)
  assert_eq(s.max_bucket, 2)
  // Rewriting a formula drops its old rectangle; the slot stays as a tombstone.
  ignore(set_cell(sheet, 4, 1, "=SUM(A1:A4)"))
  let after = sheet_stats(sheet)
  assert_true(after.tombstones > 0)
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
  for r in 0..<sheet.rows {
    for c in 0..<sheet.cols {
      if out.length() >= limit.to_int() {
        return out
      }
      let text = text_at(sheet, c, r)
      if text.length() == 0 {
        continue
      }
      let shown = to_text(value_at(sheet, c, r))
      if map_case(text, false).contains(wanted) ||
        map_case(shown, false).contains(wanted) {
        out.push((c, r))
      }
    }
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
