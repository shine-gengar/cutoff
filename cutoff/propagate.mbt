// Affected-set collection, cycle marking, and demand DFS ordering for a sweep.
// Split out of engine.mbt with package-level visibility unchanged.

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
