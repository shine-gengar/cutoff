# 决策记录

每条 ADR 记一件事：当时面对什么、决定了什么、付出了什么代价、哪条测试或基准在守着它。写这些不是为了证明决策正确，而是为了让人能**反对**它们——反对一个写下来的取舍，比猜一个没写下来的取舍容易。

| # | 决策 | 一句话 |
| --- | --- | --- |
| [0001](0001-range-dependencies-as-rectangles.md) | 区间依赖存成矩形，而不是逐格边 | `SUM(A1:A1000)` 是一条记录，不是一千条边 |
| [0002](0002-dfs-postorder-instead-of-topological-sort.md) | 一次 DFS 后序，同时得到顺序与环 | 不需要第二趟拓扑排序 |
| [0003](0003-cycles-pollute-downstream.md) | 环向下游污染 | 增量与全量对同一张表给出同一个值 |
| [0004](0004-early-cutoff-stops-propagation.md) | 值不变就停止传播 | 局部性带来的收益，也是页面上最直观的一屏 |
| [0005](0005-generation-numbers-instead-of-clearing.md) | 代际号代替每轮清空 | 十万格时，清空比真正的工作还贵 |
| [0006](0006-page-reads-the-report-directly.md) | 页面直接读 `RecalcReport` | 字符串协议是对外接口，不是内部边界 |
| [0007](0007-number-formatting-and-json-in-house.md) | 数字格式化与 JSON 自己做 | 两个后端打出同一串字符，对拍才有意义 |
| [0008](0008-known-limits-and-where-to-change.md) | 已知边界与改动点 | 限制写清楚，比假装没有限制可信 |
| [0009](0009-tombstoned-rectangles.md) | 摘掉的矩形留墓碑，批量压缩 | 一次按键应该是 O(这条公式)，不是 O(整张表) |
| [0010](0010-named-ranges-by-substitution.md) | 命名区间在解析前替换成 A1 文本 | 求值器一行改，依赖、环、增量全自动跟上 |
| [0011](0011-trace-report-is-the-trace.md) | 传播报告直接导出 sweep 的 trace | 报告与子图、计数不可能互相矛盾 |
| [0012](0012-2d-interval-tree-and-direct-deletion.md) | 列/行两级区间树、直接删除、侵入式 ranges_of | 矩形只存一次；摘掉就删并复用槽位，没有墓碑与压缩 |

## 格式

每条记录四段：**背景**（当时的问题是什么）、**决定**（做了什么）、**代价**（放弃了什么，这一段不许省）、**验证**（哪条测试或基准在守着它）。

## 相关

- [`../design.md`](../design.md)：一次编辑的流程、复杂度、代码地图。
- [`../../README.md`](../../README.md)：功能、性能表、怎么跑起来。
