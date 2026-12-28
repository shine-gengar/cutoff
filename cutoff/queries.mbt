// Read-only dependency queries: precedents/dependents, overlapping rectangles,
// cycle paths, text search and error provenance.
// Split out of engine.mbt with package-level visibility unchanged.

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
