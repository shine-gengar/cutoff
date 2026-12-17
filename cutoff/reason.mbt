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
  let col = cell % sheet.cols
  let row = cell / sheet.cols
  CutoffReason::{
    col,
    row,
    text: text_at(sheet, col, row),
    value: to_text(value_at(sheet, col, row)),
    steps,
  }
}

///|
fn push_edge(
  edges : Map[Int32, Array[Int32]],
  from : Int32,
  to : Int32,
) -> Unit {
  if edges.contains(from) {
    edges.at(from).push(to)
  } else {
    edges[from] = [to]
  }
}

///|
/// The nearest stop for every cutoff cell, given the sweep's edges.
///
/// Split from `stoppers` so a caller that already has the edges (the JSON report
/// builds them for its own output) does not make `trace_edges` compute them a
/// second time — that call is a `precedent_list` per traced cell.
fn stoppers_with(
  edges : Array[(Int32, Int32)],
  report : RecalcReport,
  changed : Map[Int32, Bool],
) -> Map[Int32, (Int32, Int32)] {
  // A full recompute has no frontier: every formula was forced, so an unchanged
  // cell is not a stop, it is just a cell that produced the same value again.
  if report.full {
    return Map([])
  }
  let why : Map[Int32, TraceWhy] = Map([])
  for entry in report.trace {
    why[entry.cell] = entry.why
  }
  let outgoing : Map[Int32, Array[Int32]] = Map([])
  for edge in edges {
    push_edge(outgoing, edge.0, edge.1)
  }
  let stops : Array[Int32] = []
  for entry in report.trace {
    // A root that recomputed and kept its value is a stop too: typing the same
    // value back leaves the root unchanged and cuts its whole downstream off.
    let is_stop = match entry.why {
      TInput | TRoot => true
      _ => false
    }
    if is_stop && !changed.get_or_default(entry.cell, false) {
      stops.push(entry.cell)
    }
  }
  stops.sort()
  let result : Map[Int32, (Int32, Int32)] = Map([])
  let queue : Array[(Int32, Int32, Int32)] = []
  for stop in stops {
    result[stop] = (0, stop)
    queue.push((stop, 0, stop))
  }
  let no_nexts : Array[Int32] = []
  let mut head = 0
  while head < queue.length() {
    let (node, distance, stop) = queue[head]
    head = head + 1
    let nexts = outgoing.get_or_default(node, no_nexts)
    for next in nexts {
      if !result.contains(next) && why.get_or_default(next, TInput) is TCutoff {
        result[next] = (distance + 1, stop)
        queue.push((next, distance + 1, stop))
      }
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
        match why_of(report, p) {
          Some(w) =>
            match w {
              TInput | TRoot =>
                if !report.changed_cells.contains(p) && (best < 0 || p < best) {
                  best = p
                }
              TCutoff => next.push(p)
              _ => ()
            }
          None => ()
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
