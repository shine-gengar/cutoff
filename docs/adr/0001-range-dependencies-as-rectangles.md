# 0001 · 区间依赖存成矩形，而不是逐格边

- 状态：已采纳
- 影响：`cutoff/engine.mbt`（`ranges` / `range_by_col` / `ranges_of`）、`cutoff/refs.mbt`

## 背景

一条 `=SUM(A1:A1000)` 如果按「每个被引用的格子一条边」来存，就是一千条边；几百个汇总公式就是几十万条。改一个格子时，为了找出「谁依赖我」，得扫过这些边，编辑延迟随表的规模线性上涨——而这正是表格最常见的写法。

## 决定

把区间依赖当作一等节点存成一个矩形：`{target, c1, r1, c2, r2}`，并在装入时归一化（`B5:A1` 与 `A1:B5` 同一条）。再建两个方向的索引：

- `range_by_col[c]`：改了这一列的某格，哪些矩形覆盖到我；
- `ranges_of[cell]`：重算这个格子，我要读哪些矩形。

少任何一个，另一头就退化成扫全部矩形。第一版只做了前者，是写测试时补上后者的。

## 代价

- **前驱方向仍然要展开**：`SUM` 终归得把那一千个格子读一遍。省掉的是依赖边的数量，不是读取的数据量。
- **索引的形态可以替换**：现在是列/行两级区间树与侵入式目标格链表（0.3.32 从每列一棵行树换过来；设计见 [0012](0012-2d-interval-tree-and-direct-deletion.md) 与 [0008](0008-known-limits-and-where-to-change.md)）。
- **摘掉一条矩形不能就地删除**：两个索引存的都是槽位号，抽走中间一个会让后面全部失效，所以摘除走「墓碑 + 批量压缩」（见 [0009](0009-tombstoned-rectangles.md)）。

## 验证

`engine_wbtest.mbt` 的「many rectangle formulas share one column」「rectangle consumers are reached through the column index」直接测两个索引；`diff_wbtest.mbt` 的随机对拍里包含区间公式，索引写错会立刻表现为值不一致。
