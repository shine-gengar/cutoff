// Sweep orchestration, the edit/recompute entry points, and the SUM(range)
// evaluation fast path. Split out of engine.mbt with package-level visibility
// unchanged.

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
