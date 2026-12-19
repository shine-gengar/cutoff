// Where an error came from.
//
// `cutoff_reason` explains a cell that was skipped. This explains the other half
// of the same panel: a cell that recomputed and ended up holding an error. The
// engine already knows which cells hold errors and which cells feed them, so
// "did this error start here, or did it arrive from upstream, and from which
// cell?" is one short walk up the precedent edges — bounded, deterministic, and
// derived from the same graph the sweep used, not from a second evaluation.
//
// A cell *owns* its error when none of its precedents holds the same error: that
// is the cell where the error was computed. A cell on a cycle owns `#CYCLE!` by
// definition — a ring has no first cell, and every member's precedents hold the
// same error, so walking would go round forever without an answer.

///|
pub struct ErrorSource {
  // The cell that owns the error, normalised.
  col : Int32
  row : Int32
  // The error as the grid prints it (`#DIV/0!`).
  code : String
  // The owner's own text, so a caller can quote the formula without a lookup.
  text : String
  // Precedent edges from the asked cell up to the owner; 0 means the cell itself.
  steps : Int32
  // Whether the owner sits on a cycle, and the ring through it in path order.
  cycle : Bool
  ring : Array[(Int32, Int32)]
}

///|
fn err_at(sheet : Sheet, node : Int32) -> ErrKind? {
  match value_at_index(sheet, node) {
    VErr(e) => Some(e)
    _ => None
  }
}

///|
/// Whether this cell's error could have arrived from one of its precedents.
fn inherits_error(sheet : Sheet, node : Int32, target : ErrKind) -> Bool {
  for p in precedent_list(sheet, node) {
    if err_at(sheet, p) is Some(e) && err_eq(e, target) {
      return true
    }
  }
  false
}

///|
fn source_at(
  sheet : Sheet,
  node : Int32,
  target : ErrKind,
  steps : Int32,
  ring : Array[(Int32, Int32)],
) -> ErrorSource {
  let col = node % sheet.cols
  let row = node / sheet.cols
  ErrorSource::{
    col,
    row,
    code: err_code(target),
    text: text_at(sheet, col, row),
    steps,
    cycle: ring.length() > 0,
    ring,
  }
}

///|
/// How many cells one walk may look at. A pathological sheet (a wide fan-in that
/// feeds an error) should cost a bounded answer, not a freeze; past the cap the
/// walk gives up and the caller says it could not find the source.
const CAUSE_CAP : Int32 = 512

///|
/// The cell that owns the error `(col, row)` holds, or `None` when the cell holds
/// no error (or the walk gave up).
///
/// The nearest owner wins; among owners at the same distance the smaller cell
/// index wins, so the answer does not depend on map iteration order.
pub fn error_source(sheet : Sheet, col : Int32, row : Int32) -> ErrorSource? {
  let start = match idx_of(sheet, col, row) {
    Some(i) => i
    None => return None
  }
  let target = match err_at(sheet, start) {
    Some(e) => e
    None => return None
  }
  // `in_cycle` is also true for a cell the ring merely pollutes, so the ring
  // itself is the test: only a cell whose precedents lead back to it owns the
  // `#CYCLE!`; a polluted cell inherits it from its nearest ring member.
  let start_ring = cycle_path(sheet, col, row)
  if start_ring.length() > 0 {
    return Some(source_at(sheet, start, target, 0, start_ring))
  }
  if !inherits_error(sheet, start, target) {
    return Some(source_at(sheet, start, target, 0, []))
  }
  let seen : Map[Int32, Bool] = Map([])
  seen[start] = true
  let mut frontier : Array[Int32] = [start]
  let mut steps = 0
  let mut budget = 0
  while frontier.length() > 0 && budget < CAUSE_CAP {
    let next : Array[Int32] = []
    let mut best = -1
    for node in frontier {
      for p in precedent_list(sheet, node) {
        if seen.get(p) is Some(true) {
          continue
        }
        seen[p] = true
        budget = budget + 1
        if err_at(sheet, p) is Some(e) && err_eq(e, target) {
          let ring = cycle_path(sheet, p % sheet.cols, p / sheet.cols)
          if ring.length() > 0 || !inherits_error(sheet, p, target) {
            if best < 0 || p < best {
              best = p
            }
          } else {
            next.push(p)
          }
        }
      }
    }
    steps = steps + 1
    if best >= 0 {
      let ring = cycle_path(sheet, best % sheet.cols, best / sheet.cols)
      return Some(source_at(sheet, best, target, steps, ring))
    }
    frontier = next
  }
  None
}

///|
test "an error names the cell that owns it" {
  let sheet = new_sheet(4, 2)
  ignore(set_cell(sheet, 0, 0, "0"))
  ignore(set_cell(sheet, 1, 0, "=1/A1"))
  ignore(set_cell(sheet, 2, 0, "=B1+1"))
  ignore(set_cell(sheet, 3, 0, "=C1*2"))
  ignore(recompute_all(sheet))
  // D1 inherited the error twice; the owner is B1, two edges up.
  match error_source(sheet, 3, 0) {
    Some(src) => {
      assert_eq((src.col, src.row), (1, 0))
      assert_eq(src.code, "#DIV/0!")
      assert_eq(src.steps, 2)
      assert_true(!src.cycle)
    }
    None => fail("D1 should name B1")
  }
  // B1's own division produced it, so the walk stops there and quotes the formula.
  match error_source(sheet, 1, 0) {
    Some(src) => {
      assert_eq(src.steps, 0)
      assert_eq(src.text, "=1/A1")
    }
    None => fail("B1 owns its error")
  }
  // A number is not an error, so there is nothing to explain.
  assert_true(error_source(sheet, 0, 0) is None)
}

///|
test "a cycle owns its #CYCLE!, and the walk hands back the ring" {
  let sheet = new_sheet(3, 2)
  ignore(set_cell(sheet, 0, 0, "=B1"))
  ignore(set_cell(sheet, 1, 0, "=A1"))
  ignore(set_cell(sheet, 2, 0, "=A1+1"))
  ignore(recompute_all(sheet))
  // C1 is fed by the ring: the nearest ring member owns the error.
  match error_source(sheet, 2, 0) {
    Some(src) => {
      assert_eq(src.code, "#CYCLE!")
      assert_eq(src.steps, 1)
      assert_true(src.cycle)
      assert_true(src.ring.length() >= 2)
    }
    None => fail("C1 should name the ring")
  }
  // A ring member owns it at distance 0, and its ring starts at itself.
  match error_source(sheet, 0, 0) {
    Some(src) => {
      assert_eq(src.steps, 0)
      assert_true(src.cycle)
      assert_eq(src.ring[0], (0, 0))
    }
    None => fail("A1 is on the ring")
  }
}
