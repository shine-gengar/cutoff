# 设计说明

这份文档讲的是「一次编辑到底发生了什么」。每条**为什么这么选**的取舍拆到了 [`docs/adr/`](adr/)，这里只留流程、复杂度和代码地图——如果你想反对某个设计，去对应的 ADR 里反对，那里写了代价。

## 1. 问题

表格的语义是：每个公式格是其他格子的纯函数。改一个格子，只有依赖它的格子可能变。朴素做法是每次改动全表重算，公式一多就慢。

要解决的是「改一个格子之后，按什么顺序、重算哪些格子」，并且要能回答两个问题：

- 哪些格子真的被重算了，哪些被跳过了？
- 每个格子为什么被重算（直接依赖变了，还是上游重算后值变了）？

## 2. 一次编辑的完整流程

`set_cell(c, r, text)` 做四件事：

1. **写入与重建边**：更新 `text[c,r]`，先摘掉这个格子原有的依赖（单元格边 + 矩形），再解析新文本、装上新依赖。区间矩形在装入时归一化成 `lo ≤ hi`，反向区间（`B5:A1`）也按正向处理。
2. **收集受影响集合**：从改动格出发，沿反向边做 BFS，得到所有下游格。这里用 `seen` / `gen` 去重。
3. **排序**：在受影响子图上做一次迭代式 DFS 后序。后序天然满足「前驱先于后继」，所以不需要额外的拓扑排序；栈同时充当路径，遇到栈上节点就判定为环。
4. **重算**：按后序逐个求值。每算完一个格子与旧值比较：相等就不标记变化，它的下游也不再被唤醒。环上的格子标记为 `#CYCLE!`，并向下游传播。

`report` 由此得到四个计数：`visited`（受影响集合大小）、`recomputed`（真正求值的格数）、`skipped`（因值未变被跳过的）、`changed`（值发生变化的），外加逐格 trace。

每一步的取舍见 ADR：[矩形依赖](adr/0001-range-dependencies-as-rectangles.md)、[DFS 后序](adr/0002-dfs-postorder-instead-of-topological-sort.md)、[环的语义](adr/0003-cycles-pollute-downstream.md)、[early cutoff](adr/0004-early-cutoff-stops-propagation.md)、[代际号](adr/0005-generation-numbers-instead-of-clearing.md)。

## 3. 复杂度

设受影响子图有 V 个节点、E 条边，区间数量为 R：

| 操作 | 复杂度 |
| --- | --- |
| `set_cell` 摘边/装边 | O(该格引用的区间数 + 覆盖该格的区间数) |
| 摘掉一条矩形 | 期望 O(log 跨度) 直接删除，槽位进 free list 复用；无墓碑、无压缩（[ADR-0012](adr/0012-2d-interval-tree-and-direct-deletion.md)） |
| 收集受影响集合 | O(V + E)，BFS |
| 排序 | O(V + E)，迭代 DFS，无递归深度限制 |
| 重算 | O(V · 单格求值) |
| 全量重算 | O(n + 全表边数) |

内存是 O(n + 边数)，区间用矩形存储后边数通常远小于 n。

**实测**（`node scripts/bench.mjs` 与 `moon bench cutoff`，Windows）：

- 10 万格、6016 个非空格，改一格重算 7 格：0.11–0.26 ms；全量 2.9–5.0 ms；
- 5000 深链：改动 16 ms，全量 2.6 ms；
- 单输入 5000 消费者：8.4 ms，全量 1.6 ms。

这三行连同「什么时候增量反而更慢」写在 [ADR-0008](adr/0008-known-limits-and-where-to-change.md) 里。

## 4. 正确性怎么守住

**early cutoff 是安全的**：值是纯函数，没有副作用，也没有随机或时间依赖。所以「某格重算后值不变」意味着它的所有下游输入都没变，下游的结果必然不变。这不是近似，是等价的。

**后序即拓扑序**：DFS 后序保证一个节点出栈时，所有能从它到达的后继都已出栈；在这张图上就是「前驱先算」。

**环的判定**：DFS 的栈就是当前路径。从 `u` 走到一个仍在栈上的 `v`，说明存在 `v → … → u → v` 的环。

**与朴素实现的对拍**：`cutoff/oracle.mbt` 是一个每轮全量重算的朴素实现，`diff_wbtest.mbt` 用随机工作表 × 随机编辑逐格对比两者的值（含错误值）。这条测试是引擎正确性的主要保障——任何剪枝写错都会在这里暴露成值不一致，而不是「看起来更快」。

## 5. 代码地图

| 文件 | 职责 |
| --- | --- |
| `cutoff/engine.mbt` | 表模型、报告类型、依赖边与读写访问器 |
| `cutoff/range_index.mbt` | 两级区间树、槽位管理、点/交叠查询 |
| `cutoff/install.mbt` | 单元格解析与安装 |
| `cutoff/propagate.mbt` | 受影响集合、环标记、DFS 序 |
| `cutoff/sweep.mbt` | sweep、编辑/重算入口、`SUM(range)` 求值快路径 |
| `cutoff/queries.mbt` | 前驱/后继、矩形交叠、环、搜索与错误溯源 |
| `cutoff/refs.mbt` | 从 AST 提取依赖（单元格 + 区间） |
| `cutoff/parser.mbt` / `lexer.mbt` | 递归下降解析、优先级、深度上限 |
| `cutoff/eval.mbt` | 求值、聚合、比较与 `IF` |
| `cutoff/criteria.mbt` | `SUMIF`/`COUNTIF` 条件判据 |
| `cutoff/functions.mbt` | 文本、统计与其余函数 |
| `cutoff/value.mbt` | 值类型、错误、比较与格式化 |
| `cutoff/csv.mbt` | CSV 导入导出（不依赖 DOM，所以留在引擎侧） |
| `cutoff/oracle.mbt` | 朴素全量实现，只用于对拍 |
| `cutoff/api.mbt` | 字符串协议（`set` / `bulk` / `full` / `trace` …），给基准脚本和第三方用 |
| `cutoff/bench_engine_wbtest.mbt` | `moon bench cutoff` 的 40 个场景，不需要 Node |
| `webui/*.mbt` | 页面：状态/编辑（`main`）、动作（`actions`）、输入与事件（`input`）、启动（`boot`）、渲染（`view`）、面板（`panels`）与 DOM 绑定 |
| `examples/recalc/` | 最小可运行示例 |
| `tools/xlsx-check/` | 独立包 `shine-gengar/xlsx-check`：mbtexcel 读 xlsx → Cutoff 体检/切片/trace 报告（纯前端 / CLI / GitHub Action，不进发布包） |
| `scripts/*.mjs` | 构建、静态服务、基准、冒烟、GIF 生成 |

## 6. 已知边界

哪些场景会变慢、哪些功能故意不做、要改时从哪里下手，全部集中在 [ADR-0008](adr/0008-known-limits-and-where-to-change.md)。

## 7. 参考

early cutoff 的思路来自 Salsa 和 Bazel 的增量计算；环检测是教科书里的 DFS 着色。两者在源码注释里都注明了。除此之外没有复制任何第三方实现——解析、求值、索引、调度都是这个仓库里自己写的。
