# cutoff

一个增量重算内核：给它一张表（单元格坐标 + 文本或公式），改一个格子，它告诉你**哪些格子被重算了、哪些被跳过、为什么**。

它不是电子表格产品，不做 xlsx、图表、协同编辑。它只解决一件事——「上游变了，下游哪些要重算」，这也是构建工具、配置器、数据管线共有的问题。表格只是最直观的宿主。

## 安装

```bash
moon add shine-gengar/cutoff
```

已发布在 https://mooncakes.io/docs/shine-gengar/cutoff （Apache-2.0），下面是可以直接跑的用法。

## 最小用法

```moonbit nocheck
let sheet = new_sheet(12, 14)              // 12 列 14 行
ignore(set_cell(sheet, 0, 0, "40"))        // A1 = 40
ignore(set_cell(sheet, 1, 0, "=A1*2"))     // B1 = A1*2
let report = recompute_all(sheet)

// report.recomputed  真正求值了几格
// report.skipped     因值未变被 cutoff 的
// report.visited     受影响集合大小
// report.changed     值真正变了的

// 这次重算逐格的账本：cell,why,value,text,changed,stopped_by
let trace = trace_csv(sheet, report)

// trace 有 512 格上限：trace_rows / trace_truncated 告诉你手里是整次扫描还是它的前缀
let rows = trace_rows(report)
let partial = trace_truncated(report)

// 被跳过的格子：cutoff_reason(sheet, report, col, row) 返回停点/公式/值/跳数
// Value 实现了 Show：println(value_at(sheet, 1, 0)) 直接打印显示文本（同 to_text）
// RecalcReport / ErrKind 也实现了 Show，设置/重算报告和 to_num 结果可直接打印

// 另一半因果：这一格手里的错误从哪来（自己算的 / 上游哪一格 / 环上的谁）
let err = error_source(sheet, 3, 0)
```

一次编辑（`set_cell`）只在受影响的子图上工作，并返回同样结构的 `RecalcReport`：

```moonbit nocheck
///|
let report = set_cell(sheet, 0, 0, "41")
// B1 重算；如果 B1 的下游值没变，传播就在那里停住
```

## 命令行

```bash
moon run cmd/cutoff -- A1=40 B1==A1*2 --edit A1=41
```

从 `NAME=TEXT` 参数建一张小表，改一格，打印四个计数（加 `--trace` 还能打出这次重算的逐格账本）。引擎不碰 DOM，所以它和 `examples/recalc` 一样能编到 native 与 wasm-gc。

## 三个设计点

**区间依赖是矩形，不是边。** `=SUM(A1:A1000)` 存成 `{目标格, c1, r1, c2, r2}` 一条记录，再建两个方向的索引：按列回答「改了这一列，哪些矩形覆盖到我」，按目标格回答「重算这个格子，我要读哪些矩形」。一千条边变成一条记录。

**DFS 后序同时给出顺序和环。** 在受影响子图上走一次迭代式 DFS，后序天然满足「前驱先于后继」，不需要额外的拓扑排序；栈就是当前路径，遇到栈上节点即为环，并沿依赖链向下游污染 `#CYCLE!`。

**值没变就停止传播。** 每格算完与旧值比较，相等就不标记变化，下游整片跳过（Salsa / Bazel 里的 early cutoff）。收益来自局部性：改一个格子只影响几十个格子时才划算；影响面等于全表时，全量重算更快——这一条写在 [`docs/adr/0008`](../docs/adr/0008-known-limits-and-where-to-change.md)，没有藏起来。

## 验证方式

内核的主要防线是**差分对拍**：随机工作表 × 随机编辑序列，每一步都拿引擎与一份全量重算的朴素实现逐格比较（值、错误、空都要一致）。剪枝写错会立刻变成值不一致，而不是「看起来更快」。另有解析器的随机输入测试、CSV 往返测试和表格尺寸上限的边界测试；`moon test --target wasm-gc` 与 `moon test --target js` 跑同一批用例，`moon bench cutoff` 不需要 Node 就能跑那 40 个性能场景。

仓库里还有一个同样用 MoonBit 写的验证台，把每次重算的计数、耗时、传播子图和溯源链画出来——那些数字全部来自本库的返回值，没有预置数据。

## 边界

公式语言是子集（44 个函数、`A1:B3` 区间、8 类错误值）；不做协同编辑、xlsx、图表、条件格式、迭代计算；一张表上限 262144 格；区间索引是列/行两级区间树（外层按列跨度分组、内层按行区间分组，矩形只存一次）；公开查询有 `direct_dependents` 与矩形交叠查询 `ranges_overlapping`；删除直接回收槽位，没有墓碑与压缩。

三份 CSV（`csv_from_sheet` / `slice_csv` / `trace_csv`）默认带表头，表格导出裁到活跃矩形；`CsvOptions` 可关闭表头（`with_header(false)`）或导出完整表形（`with_full(true)`）。`set_name` 遇到同名会抛 `NameExists`，显式覆盖用 `redefine_name`；`letters_of_col` 返回 `Option[String]`（负列号为 `None`）。

完整说明见仓库的 `README.md`、`docs/design.md` 与 `docs/adr/`；最小可运行示例在 `examples/recalc`。
