// 2D rectangle index: an outer column interval tree over inner row interval trees.
//
// A rectangle is stored once regardless of its width; point and overlap queries
// walk the outer tree and delegate to the row tree of each covering column node.
// Split out of engine.mbt with package-level visibility unchanged.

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
