# 0012 · 列/行两级区间树、直接删除与侵入式 ranges_of

- 状态：已采纳（0.3.32，取代 [0009](0009-tombstoned-rectangles.md) 的墓碑/压缩方案）
- 影响：`cutoff/engine.mbt`（`col_tree` / `range_nodes` / `RangeTree` / `ranges_head` / `clear_deps` / `range_index_add` / `remove_range_slot`）

## 背景

0.3.31 结束时还剩三条边界：

1. 区间索引是**每列一棵行区间树**：列跨度 `[c1, c2]` 的矩形要往覆盖的每一列各登记一次，宽区间的登记成本随列数线性增长，也不能回答跨列的二维点查询。
2. `ranges_of` 仍是**每格一个 `Array[Int32]` 列表**（Paged）：每装一个公式格就分配一个小数组。
3. 删除仍是**墓碑 + 批量压缩**（0009）：槽位永不复用，`ranges` 会膨胀到「活矩形 × 2 + 64」，每次压缩还要重建/重映射。

## 决定

1. **2D 区间索引**：外层是列区间树（`ColTree`，treap，节点按 `(c1, c2)` 分组相同列跨度，带子树 `max_c2`），每个列节点挂一棵内层行区间树（`RangeTree`，节点按 `(r1, r2)` 分组相同行区间，带 `max_end`）。一个矩形只在其列跨度对应的**一个**列节点里登记一次，与列宽、行高都无关；点查询 `(col,row)` 沿列树剪枝，在每个覆盖 `col` 的列节点查行树，复杂度 O(log 列节点 × log 行区间 + k)。单列单区间（常见粘贴/汇总）有快速路径，避免递归调用。
2. **直接删除 + 槽位复用**：每个槽位记录 `slot_col_node` / `slot_node` / `slot_pos`。删除时在节点 `slots` 里 swap-remove（同步被移动槽位的 `slot_pos`），空行节点旋转下沉后回收索引（`RangeTree.free_nodes`），空列节点同样从列 treap 删除并回收（`ColTree.free_nodes`），槽位 id 退回 `free_slots`。`dead_ranges` / `compact_ranges` / `RANGE_RECLAIM_FLOOR` / `dead_range` 全部删除；`SheetStats.ranges` 是活矩形数，`tombstones` 字段保留但恒为 0（兼容旧读者）。
3. **侵入式 `ranges_of`**：`ranges_head` / `ranges_tail : Paged[Int32]`（默认 -1）加每槽位 `slot_next_owned`。同格的多个矩形按解析顺序 append O(1)，`clear_deps` 沿链表逐个直接删除，`precedent_list`、`dfs_order` 游标、`any_precedent_changed`、`trace_edges` 全部沿链表遍历；不再为每个公式格分配小数组。

## 代价 / 边界

- 外层/内层 treap 的插入/删除是期望 O(log 不同跨度数) / O(log 不同行区间数)；相同跨度/相同行区间只追加槽位 O(1)，所以粘贴一列车相同公式仍走快路径。
- 删除是即时的：单次编辑成本随这条公式自己的矩形数增长（不再有摊还的压缩步骤），本轮 bench-gate 对所有既有基准 ≤109%。
- `buckets` / `max_bucket` 按活跃列节点（列跨度桶）统计，宽矩形的列不再按列重复计数；恒 0 的 `SheetStats.tombstones` 字段在 0.3.33 已删除。
- 公开查询：0.3.33 新增 `ranges_overlapping(sheet, col1, row1, col2, row2)` 做轴对齐矩形交叠查询（只返回矩形依赖，按目标格去重排序）；任意非轴对齐/几何查询不在公开 API 里。

## 验证

- `moon test --target wasm-gc cutoff` 与 `--target js cutoff` 125/125（`range_index_wbtest.mbt` 覆盖跨列范围、多个外层节点与间隙列剪枝、删除/复用）。
- `scripts/bench-gate.mjs --base e5030b3 --rounds 2`：`GATE: ok`，最大 109%；`dependents` 三基准 83%–93%，`a sheet holding 10000 rectangles` 98%、`install 2000` 100%、`paste 2000` 94%–99%、`full recalculation of 2000 formulas` 97%。
- 新基准 `install 2000 wide rectangle formulas (100 columns)`：0.3.31 的 6.1–6.6 ms → 0.3.32 的 3.6 ms（矩形只在列跨度节点登记一次）。
- 收敛性（10,000 条编辑序列）、100,000 轮差分与 100,000 条 fuzz 全绿。
