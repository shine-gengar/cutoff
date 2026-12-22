// Why a cell was skipped, as a value rather than a sentence to reconstruct.
//
// `RecalcReport` already carries the trace and the cells whose value changed.
// What it did not carry is the *causal* link a reader wants: for a skipped
// cell, which upstream cell recomputed and landed on the same value? The graph
// knows the edges, so the answer is a short walk, not a second evaluation.
//
// The walk is done once for all cells: every cell that recomputed but did not
// change is a stop, and a breadth-first walk from those stops labels the cutoff
// cells below them with the nearest stop and the number of hops. A cutoff cell
// with two stops at the same distance takes the smaller cell index, so the
// answer is deterministic.

///|
/// The upstream cell that stopped a wave, with what it held when it did.
pub struct CutoffReason {
  // The stop cell, normalised: `col`/`row`.
  col : Int32
  row : Int32
  // Its source text and current value, so a caller can print the certificate
  // without a second lookup.
  text : String
  value : String
  // Edges from the asked cell to the stop; 0 means the asked cell is the stop.
  steps : Int32
}

///|
fn reason_at(sheet : Sheet, cell : Int32, steps : Int32) -> CutoffReason {
  let row = cell / sheet.cols
  let col = cell - row * sheet.cols
  CutoffReason::{
    col,
    row,
    text: text_at(sheet, col, row),
    value: to_text(value_at(sheet, col, row)),
    steps,
  }
}

///|
/// The nearest stop for every cutoff cell, given the sweep's edges.
///
/// Split from `stoppers` so a caller that already has the edges (the JSON report
/// builds them for its own output) does not make `trace_edges` compute them a
/// second time — that call is a `precedent_list` per traced cell.
///
/// Compact adjacency over trace indices (head / edge_to / edge_next) instead of
/// a map of per-node arrays: a 512-row chain used to allocate 511 one-element
/// arrays plus two lookup maps.
fn stoppers_with(
  edges : Array[(Int32, Int32)],
  report : RecalcReport,
) -> Array[(Int32, Int32)] {
  let trace = report.trace
  let n = trace.length()
  // The result is aligned with `report.trace` (`(distance, stop cell)`, or
  // `(-1, -1)` where there is no stop), so callers index it directly instead
  // of hashing into a result Map for every row.
  if report.full {
    return Array::make(n, (-1, -1))
  }
  // Dense cell -> trace index table when the trace lives in a small coordinate
  // range: one array lookup per edge and stop check instead of hashing every
  // traced cell into a fresh Map on each export.
  let mut max_cell = -1
  for i in 0..<n {
    let c = trace[i].cell
    if c > max_cell {
      max_cell = c
    }
  }
  let dense = max_cell >= 0 && max_cell <= 8192 && max_cell <= n * 8
  let index : Map[Int32, Int32] = Map([])
  let dense_index : Array[Int32] = if dense {
    Array::make(max_cell + 1, -1)
  } else {
    []
  }
  for i in 0..<n {
    if dense {
      dense_index[trace[i].cell] = i
    } else {
      index[trace[i].cell] = i
    }
  }
  let head : Array[Int32] = Array::make(n, -1)
  let edge_to : Array[Int32] = []
  let edge_next : Array[Int32] = []
  edge_to.reserve_capacity(n)
  edge_next.reserve_capacity(n)
  for edge in edges {
    let fi = if dense {
      let c = edge.0
      if c >= 0 && c <= max_cell {
        dense_index[c]
      } else {
        -1
      }
    } else {
      index.get_or_default(edge.0, -1)
    }
    let ti = if dense {
      let c = edge.1
      if c >= 0 && c <= max_cell {
        dense_index[c]
      } else {
        -1
      }
    } else {
      index.get_or_default(edge.1, -1)
    }
    if fi >= 0 && ti >= 0 {
      edge_to.push(ti)
      edge_next.push(head[fi])
      head[fi] = edge_to.length() - 1
    }
  }
  let changed_list = report.changed_cells
  let changed_small = changed_list.length() <= 16
  let changed : Map[Int32, Bool] = Map([])
  if !changed_small {
    for c in changed_list {
      changed[c] = true
    }
  }
  let stops : Array[Int32] = []
  for i in 0..<n {
    // A root that recomputed and kept its value is a stop too: typing the same
    // value back leaves the root unchanged and cuts its whole downstream off.
    let is_stop = match trace[i].why {
      TInput | TRoot => true
      _ => false
    }
    if is_stop {
      let cell = trace[i].cell
      let was_changed = if changed_small {
        changed_list.contains(cell)
      } else {
        changed.get_or_default(cell, false)
      }
      if !was_changed {
        stops.push(i)
      }
    }
  }
  stops.sort_by((a, b) => trace[a].cell.compare(trace[b].cell))
  let dist : Array[Int32] = Array::make(n, -1)
  let stop_of : Array[Int32] = Array::make(n, -1)
  let queue : Array[Int32] = []
  queue.reserve_capacity(n)
  for si in stops {
    if dist[si] < 0 {
      dist[si] = 0
      stop_of[si] = si
      queue.push(si)
    }
  }
  let mut head_q = 0
  while head_q < queue.length() {
    let node = queue[head_q]
    head_q = head_q + 1
    let nd = dist[node] + 1
    let ns = stop_of[node]
    let mut e = head[node]
    while e >= 0 {
      let nxt = edge_to[e]
      if dist[nxt] < 0 && trace[nxt].why is TCutoff {
        dist[nxt] = nd
        stop_of[nxt] = ns
        queue.push(nxt)
      }
      e = edge_next[e]
    }
  }
  let result : Array[(Int32, Int32)] = Array::make(n, (-1, -1))
  for i in 0..<n {
    if dist[i] >= 0 {
      result[i] = (dist[i], trace[stop_of[i]].cell)
    }
  }
  result
}

///|
/// The trace entry for one cell, or `None` when the sweep never reached it (or
/// the trace hit its cap before reaching it).
fn why_of(report : RecalcReport, cell : Int32) -> TraceWhy? {
  for entry in report.trace {
    if entry.cell == cell {
      return Some(entry.why)
    }
  }
  None
}

///|
/// Why `(col, row)` was skipped, or `None` when it was not a cutoff.
///
/// A cell that recomputed and kept its value is itself the stop (`steps = 0`) —
/// an `input_changed` cell or the edited root when the same value is typed
/// back. A cell below it reports the nearest such cell and the number of edges
/// to it. A root whose value changed, cycles, and cells outside the sweep
/// return `None`: they were not stopped by an unchanged value, and saying
/// otherwise would be a story.
pub fn cutoff_reason(
  sheet : Sheet,
  report : RecalcReport,
  col : Int32,
  row : Int32,
) -> CutoffReason? {
  let cell = match idx_of(sheet, col, row) {
    Some(cell) => cell
    None => return None
  }
  let why = match why_of(report, cell) {
    Some(why) => why
    None => return None
  }
  // Forced work is not stopped work: in a full recompute `TInput` only means
  // "recomputed, not a root", so an unchanged cell would otherwise be read as a
  // stop that never happened.
  if report.full {
    return None
  }
  if why is TRoot {
    // Editing a cell to its current value recomputes the root and keeps its
    // value; that is the same stop as an unchanged `input_changed` cell, with
    // the root as the stop cell. A root that changed is the trigger, not a stop.
    let changed = report.changed_cells.contains(cell)
    return if changed { None } else { Some(reason_at(sheet, cell, 0)) }
  }
  if why is TInput {
    let changed = report.changed_cells.contains(cell)
    return if changed { None } else { Some(reason_at(sheet, cell, 0)) }
  }
  if !(why is TCutoff) {
    return None
  }
  // Walk *up* from the asked cell instead of building a table for every stop and
  // walking down from all of them: the nearest stop above this cell is the stop
  // the forward walk would have assigned it, and the walk only touches the path
  // (a handful of cells) rather than the whole trace. Ties go to the smaller cell
  // index, which is what the forward walk's sorted stop queue did.
  // Lookup of the trace's why per cell. When the sheet is small relative to
  // the trace (one chain on a modest grid), a dense array replaces hashing
  // the whole trace into a Map on every `why` call.
  let trace_n = report.trace.length()
  let dense = sheet.n <= 8192 && sheet.n <= trace_n * 8
  let trace_why : Map[Int32, TraceWhy] = Map([])
  let dense_why : Array[Int32] = if dense {
    Array::make(sheet.n, -1)
  } else {
    []
  }
  for entry in report.trace {
    if dense {
      if entry.cell >= 0 && entry.cell < sheet.n {
        dense_why[entry.cell] = match entry.why {
          TRoot => 0
          TInput => 1
          TCutoff => 2
          TCycle => 3
        }
      }
    } else {
      trace_why[entry.cell] = entry.why
    }
  }
  let changed_small = report.changed_cells.length() <= 32
  let changed_set : Map[Int32, Bool] = Map([])
  if !changed_small {
    for c in report.changed_cells {
      changed_set[c] = true
    }
  }
  let seen : Map[Int32, Bool] = Map([])
  seen[cell] = true
  let mut frontier : Array[Int32] = [cell]
  let mut steps = 0
  while frontier.length() > 0 && steps < TRACE_CAP {
    let next : Array[Int32] = []
    let mut best = -1
    for node in frontier {
      for p in precedent_list(sheet, node) {
        if seen.get(p) is Some(true) {
          continue
        }
        seen[p] = true
        let why_code = if dense {
          dense_why[p]
        } else {
          match trace_why.get(p) {
            Some(TRoot) => 0
            Some(TInput) => 1
            Some(TCutoff) => 2
            Some(TCycle) => 3
            None => -1
          }
        }
        if why_code == 0 || why_code == 1 {
          let was_changed = if changed_small {
            report.changed_cells.contains(p)
          } else {
            changed_set.get_or_default(p, false)
          }
          if !was_changed && (best < 0 || p < best) {
            best = p
          }
        } else if why_code == 2 {
          next.push(p)
        }
      }
    }
    steps = steps + 1
    if best >= 0 {
      return Some(reason_at(sheet, best, steps))
    }
    frontier = next
  }
  None
}

///|
test "a skipped cell names the upstream cell that stopped the wave" {
  let sheet = new_sheet(10, 2)
  ignore(set_cell(sheet, 0, 0, "10"))
  ignore(set_cell(sheet, 1, 0, "=A1-A1+5"))
  for c in 2..<10 {
    ignore(set_cell(sheet, c, 0, "=\{cell_name(c - 1, 0)}+1"))
  }
  let report = set_cell(sheet, 0, 0, "42")
  let near = cutoff_reason(sheet, report, 2, 0)
  assert_true(near is Some(_))
  if near is Some(reason) {
    assert_eq((reason.col, reason.row), (1, 0))
    assert_eq(reason.text, "=A1-A1+5")
    assert_eq(reason.value, "5")
    assert_eq(reason.steps, 1)
  }
  let far = cutoff_reason(sheet, report, 9, 0)
  if far is Some(reason) {
    assert_eq((reason.col, reason.row), (1, 0))
    assert_eq(reason.steps, 8)
  } else {
    fail("J1 should name B1")
  }
  // B1 is the stop itself; A1 is the trigger, not a stop.
  match cutoff_reason(sheet, report, 1, 0) {
    Some(reason) => assert_eq(reason.steps, 0)
    None => fail("B1 is the stop")
  }
  assert_true(cutoff_reason(sheet, report, 0, 0) is None)
}

///|
test "a changed cell and a cell outside the sweep have no cutoff reason" {
  let sheet = new_sheet(4, 2)
  ignore(set_cell(sheet, 0, 0, "1"))
  ignore(set_cell(sheet, 1, 0, "=A1+1"))
  let report = set_cell(sheet, 0, 0, "2")
  assert_true(cutoff_reason(sheet, report, 1, 0) is None)
  assert_true(cutoff_reason(sheet, report, 3, 1) is None)
  // A cycle is not a cutoff, and a full recompute has no cutoff cells.
  let cyclic = new_sheet(2, 2)
  ignore(set_cell(cyclic, 0, 0, "=B1"))
  ignore(set_cell(cyclic, 1, 0, "=A1"))
  let cyclic_report = recompute_all(cyclic)
  assert_true(cutoff_reason(cyclic, cyclic_report, 0, 0) is None)
  let full = new_sheet(2, 2)
  ignore(set_cell(full, 0, 0, "1"))
  ignore(set_cell(full, 1, 0, "=A1+1"))
  let full_report = recompute_all(full)
  assert_true(cutoff_reason(full, full_report, 1, 0) is None)
}

///|
/// Two stops at the same distance: the smaller cell index wins, which is what the
/// forward walk's sorted stop queue used to decide.
test "a tie between two stops goes to the smaller cell" {
  let sheet = new_sheet(5, 2)
  ignore(set_cell(sheet, 0, 0, "1"))
  ignore(set_cell(sheet, 1, 0, "=A1-A1+5"))
  ignore(set_cell(sheet, 2, 0, "=A1-A1+7"))
  ignore(set_cell(sheet, 3, 0, "=B1+C1"))
  ignore(set_cell(sheet, 4, 0, "=D1+1"))
  let report = set_cell(sheet, 0, 0, "9")
  // D1 is one edge below two stops; E1 is two edges below both.
  match cutoff_reason(sheet, report, 3, 0) {
    Some(reason) => {
      assert_eq((reason.col, reason.row), (1, 0))
      assert_eq(reason.steps, 1)
    }
    None => fail("D1 should name B1")
  }
  match cutoff_reason(sheet, report, 4, 0) {
    Some(reason) => {
      assert_eq((reason.col, reason.row), (1, 0))
      assert_eq(reason.steps, 2)
    }
    None => fail("E1 should name B1")
  }
}

///|
test "typing the same value back still names the root as the stop" {
  let sheet = new_sheet(4, 1)
  ignore(set_cell(sheet, 0, 0, "2"))
  ignore(set_cell(sheet, 1, 0, "=A1-A1+5"))
  ignore(set_cell(sheet, 2, 0, "=B1*2"))
  let report = set_cell(sheet, 0, 0, "2")
  assert_eq(report.recomputed, 1)
  assert_eq(report.skipped, 2)
  assert_eq(report.changed, 0)
  // The root recomputed and kept its value; it is the stop (steps = 0).
  match cutoff_reason(sheet, report, 0, 0) {
    Some(reason) => {
      assert_eq((reason.col, reason.row), (0, 0))
      assert_eq(reason.value, "2")
      assert_eq(reason.steps, 0)
    }
    None => fail("A1 should be the stop")
  }
  // B1 and C1 were skipped; they name the root at 1 and 2 hops.
  match cutoff_reason(sheet, report, 1, 0) {
    Some(reason) => {
      assert_eq((reason.col, reason.row), (0, 0))
      assert_eq(reason.steps, 1)
    }
    None => fail("B1 should name A1")
  }
  match cutoff_reason(sheet, report, 2, 0) {
    Some(reason) => {
      assert_eq((reason.col, reason.row), (0, 0))
      assert_eq(reason.value, "2")
      assert_eq(reason.steps, 2)
    }
    None => fail("C1 should name A1")
  }
}
