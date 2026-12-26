# 性能

数字全部来自本机同一次运行。这里写清三件事：怎么复现、每个数字量的是什么、哪些情况下增量**反而更慢**。

## 怎么复现

两种口径，互相独立：

```bash
moon bench cutoff       # 只测引擎，不需要 Node、不需要浏览器
node scripts/bench.mjs  # 引擎 + 页面产物，需要 Node 和无头浏览器
```

`moon bench` 跑的是 `cutoff/bench_engine_wbtest.mbt` 里的场景：字面量编辑、改一个拥有矩形的格子、在已有 2000 条矩形的表上编辑、从空表装 2000 条矩形、沿 200 格链传播、2000 格全量重算，以及**两张上万条矩形的表**（见下）。它和测试走同一套公开 API（`new_sheet` / `load_cells` / `set_cell` / `recompute_all`），不读页面、不碰 DOM。**这一条以前不存在**：性能数字只能通过 `scripts/bench.mjs` 复现，评审没装 Node 就只能选择相信。

`scripts/bench.mjs` 用的是刚构建出来的 `web/vendor/cutoff.mjs`，所以跑之前要先 `node scripts/build-web.mjs`。

环境（下面「数字」那张表就是这台机器上跑出来的）：Windows，Node 24，`moon build --target js --release`。`moon bench` 的绝对值和它相差 20% 以内（harness 不同、不是 release），倍率一致。

## 数字

| 场景 | 单次编辑 | 全量重算 |
| --- | --- | --- |
| 发票 12×14，40 个非空格 | 重算 7 格，0.4–1.0 ms | 40 格，约 0.5 ms |
| cutoff 链 12×6 | 重算 2 格，跳过 10 格 | — |
| 10 万格，6016 个非空格 | 重算 7 格，0.11–0.26 ms | 6016 格，2.9–5.0 ms |
| 深链 5000 格（A1 → A5000） | 5000 格全重算，16 ms | 2.6 ms |
| 单输入 5000 个消费者（A1 → B1..B5000） | 5001 格全重算，8.4 ms | 1.6 ms |

## 上万条矩形：该不该现在就换成区间树

ADR-0008 写着「区间索引是两级桶，上万条矩形要换区间树」。2026-12 加了两张表来量这件事：

> 2026-12（0.3.31）更新：评审表最后一项达标后，列桶已换成每列区间树；下面的「现在不换」保留当时的量法与结论，新数字见文末「0.3.31：列桶换成区间树」。

| 场景（`moon bench`） | 单次 |
| --- | --- |
| 一张 25×25 = 10000 条矩形的表上，改写其中一条（旧矩形墓碑 + 装新矩形 + 一次扫描） | **1.71 µs**（0.3.2 前 2.66） |
| 同一张表以外，从空表装 2000 条矩形（打开文件 / 粘贴一列） | 5.53 ms |
| 在已有 2000 条矩形的表上改一个不拥有矩形的格子 | 456 ns |
| 改一个拥有矩形的格子（400 × 250，全表只有这一条） | **1.87 µs**（0.3.2 前 5.88） |

结论先说：**现在不换**。用户能感觉到的是按键那一下，而它在 1 万条矩形的表上是 2.66 µs；换区间树改善的是这个数字的一个因子，不是量级，而代价是把两个索引（按列分桶 + 按目标格）三处用法（前驱展开、覆盖查找、摘除）全部重写。真正变慢的是「一次性装入」——2000 条 7.62 ms，1 万条按同一个斜率大约是 40 ms，那是打开文件/粘贴的瞬间，不是交互。

**上一条原本写的是「装入慢是因为每条都重建一次索引，改成批末重建一次就行」——量过之后这个判断不成立，已经改掉了。** `install_cell` 并不做整表重建：它把新矩形追加进该列的桶、把槽号追加进目标格的反向索引，每条都是 O(宽度)。7.62 ms / 2000 条 = 3.81 µs 一条，恰好等于单条安装的成本（同一台机器上「改一个拥有矩形的格子」是 6.76 µs，含摘除与一次扫描），也就是**线性**，没有二次项可拆。所以「不存在的优化」比「存在一个更好的优化」更值得写下来：批末重建能省的是零。

什么时候该回来换：当一次装入上万条矩形开始出现在**交互路径**上（比如粘贴一整列 `=SUM`），或者当 `ranges_of` 的单格条目数让某一次 `set_cell` 超过 50 µs。这两个条件都能量，不需要猜。

## 2026-12 复跑：一张表只有一个 `SUM` 的时候

上面那张表里有一行不对劲：「改一个拥有矩形的格子（空表）6.76 µs」比「1 万条矩形里改一条 2.66 µs」还慢——**矩形越多反而越快**，这不可能。用一层层缩小的基准把它剖开之后，原因不在矩形本身，在**压缩的触发条件**：

- 摘除只在「墓碑数 ≥ 64 **且** 多于活矩形」时触发压缩。表里只有一条活矩形时，第二个条件在 64 次按键之后就永远成立，于是**每 64 次按键就有一次整表重建**；1 万条矩形的表里活矩形远多于墓碑，压缩根本不会触发。
- 而旧的重建是 O(格子数)：它 `Array::make(n, None)` 重新分配整个 `ranges_of`。100k 格的表上，这个摊到每 64 次里的那一下就是 ~4 µs/键。

修法是把重建从「重新分配 `ranges_of`」降成「只清理那些拥有矩形的格子，再按新槽号重填」——活矩形最多 `live` 条，所以重建是 O(live + 列数)，不再是 O(格子数)。语义没变（重建本来就是纯重索引）。

| 场景（`moon bench`，400 × 250） | 修前 | 修后 | 倍率 |
| --- | --- | --- | --- |
| 改一个拥有矩形的格子（全表只有这一条） | 5.88 µs | **1.87 µs** | 3.1× |
| 改写「1 万条矩形里的一条」 | 1.78 µs | 1.71 µs | — |
| 字面量编辑 / 全量重算 2000 格 | 406 ns / 393 µs | 391 ns / 415 µs | 在噪声内 |

顺带把上一节那个「改一个拥有矩形的格子 6.76 µs」比「1 万条 2.66 µs」的矛盾抹平了：三个场景现在都在 1.7–1.9 µs。这条是**自己的基准互相打架**发现的，不是对拍也不是测试——所以基准除了看绝对值，还要看它跟邻居比合不合理。

## 每个数字量的是什么

- **单次编辑**：`set_cell` 的耗时，从写入文本、摘边装边、收集受影响集合、排序，到重算完最后一个格子。**不含** DOM 重建——页面上的"本次增量 0.30 ms"和这里是同一个口径，`apply_cell` 在 `refresh_all` 之前就停表。所以它是偏乐观的，不要拿它当整体交互延迟。
- **全量重算**：`recompute_all`，会把字面量一起重算。这是"完全不跟踪依赖"的实际成本，不是只算公式格。
- **重算 N 格**：`report.recomputed`，不是「受影响 N 格」。后者是 `visited`，包含被 cutoff 跳过的。

## 重算之外的那笔账：矩形索引的维护

上面那张表全是**重算**的成本。还有一笔发生在重算之前：改一个格子，引擎要先把它上一条公式留下的依赖摘干净。

区间依赖存成矩形（[ADR-0001](adr/0001-range-dependencies-as-rectangles.md)），而按列索引和按目标格索引存的都是矩形在数组里的槽位号。所以「摘掉一条矩形」曾经只能这样写：扫描整张矩形表，留下幸存者，再重建两个索引——因为把槽位从中间抽走会让后面每一个槽位号都失效。一次按键于是是 O(列数 + 格子数 + 矩形数)：

| 场景（400 × 250，10 万格，js 后端） | 改前 | 改后 | 倍率 |
| --- | --- | --- | --- |
| 改一个拥有矩形的格子（`=SUM(A2:A9)`） | 287 µs | 8.3 µs | 35× |
| 同上，表里另有 2000 条无关矩形 | 413 µs | 24.7 µs | 17× |
| 从空表装 2000 条矩形 | 840 ms | 5.4 ms | 155× |
| 改一个没有矩形的格子（对照） | 0.7 µs | 0.7 µs | — |

改前那一列是同一段探针在旧代码上的一次测量；旧代码已经不在仓库里，所以它无法用 `moon bench` 复现，只有改后那一列可以。改后与 `moon bench` 的对应项差 20% 以内（7.0 µs / 7.5 ms）。

现在摘除只按这个格子自己拥有的矩形计费，被摘掉的槽位留作墓碑，等墓碑多于活矩形再整体压缩一次（[ADR-0009](adr/0009-tombstoned-rectangles.md)）。`moon bench` 里还有一条：在已有 2000 条矩形的表上改一个**没有**矩形的格子，0.56 µs——邻居不再产生任何成本。

## 为什么有些场景增量更慢

表里最后两行是刻意留着的：改动的影响面就是整张表时，增量除了重算还要记账——维护受影响集合、后序栈、逐格 trace——这些全是纯开销，而全量重算只做重算。

**收益来自局部性。** 改一个格子只影响几十个格子时，增量划算；影响面等于全表时，直接全量更省。这条写进了 [ADR-0008](adr/0008-known-limits-and-where-to-change.md)，`bench.mjs` 里可以直接复现。

## 三个不要过度解读的地方

1. **单机数字。** 换 CPU、换 Node 版本、换后端（wasm-gc 与 js 的数值表现不同），绝对值会变；倍率比绝对值稳定。
2. **小表上增量没有优势。** 12×14 的发票里，固定开销占大头（0.4–1.0 ms 里大部分是建图与簿记）。增量是为大表和深依赖准备的。
3. **页面里看到的耗时只到引擎为止。** 渲染不在里面。不过渲染也不再是整张表重写：结构（表形状、可见列数、首列）不变时，一次渲染只写文本、值类型、选中态或依赖高亮真的变了的格子，写了几格直接显示在工作簿标题上——10 万格场景改一格写 **1 格**（之前 3000 格），168 格的发票上改一格写 3–8 格。这条不是自评：`scripts/ui-smoke.mjs` 在无头 Chromium 里断言那两个数字。

## 2026-12 复跑：粘贴一列相同的公式

`set_cells` 是粘贴与填充的入口：一次扫描、一条报告。粘贴一列复制下来的 `=SUM(B1:B2)` 时，同一段文本会被安装几千次，而**解析占一次安装的大半**（约 0.75 µs 里的 0.6）。所以 `install_cell_cached` 多带一格记忆：上一次展开后的文本与它解析出的 AST。AST 是不可变的，直接共享。

一格记忆就够了，因为要命中的正是「同一段文本连续出现」这个形状。它**只挂在批量入口上**（`set_cells`、恢复工作簿、重装名字的用户），单格 `set_cell` 走不带缓存的版本——交互路径不该为一个它用不上的东西付一次字符串比较。

| 场景（`moon bench`，400 × 250） | 0.3.2 | 加了记忆 | |
| --- | --- | --- | --- |
| `set_cells` 一次粘贴 2000 格相同公式 | 4.67 ms | **2.90 ms** | 1.6× |
| 单格改一个拥有矩形的格子 | 1.73 µs | 1.73 µs | 不变 |
| 单格在 1 万条矩形里改一条 | 1.65 µs | 1.65 µs | 不变 |
| 2000 格全量重算 | 390 µs | 390 µs | 不变 |

两个数字是同一天背靠背量的：左边跑发布版 0.3.2，右边跑工作树，同一个 wasm-gc 后端。

**这台机器的基准会漂。** 同一段代码在不同时间能差 50%（一次跑出 700 µs 的全量重算，下一次 390 µs），所以上表的比较是**背靠背**做的，而不是拿今天的数和上周的数比。写在 2026-12 这条下面，免得以后有人拿两次不同时间的绝对值下结论。

## 哪些数字是门禁，哪些不是

`scripts/bench.mjs` 打出来的东西分两类：

- **计数**（`invoice` 40 个公式、`chain` visited 12 / recomputed 2 / skipped 10、`grid` 6016 个公式而单次编辑只重算 7、两条 5000 格压力线）——它们是确定的，写进脚本里当记录值，CI 跑 `node scripts/bench.mjs --check` 逐条比对，动一个就红。这守的是「增量只碰该碰的」，不是速度。
- **时间**（µs / ms / ratio）——它们随机器、负载和这一天的运气变，**不做门禁**。上面那段「同一段代码能差 50%」就是理由；把它们钉死只会制造假红。**唯一的时间类门禁是一个无量纲比率**：`open a 400 x 250 sheet ÷ allocate 100000 Int32` ≤ 1.0（`scripts/bench-gate.mjs` 对 head 绝对检查，机器快慢在分子分母约掉；见 0.3.44 节）。

为什么计数值得门禁：一个把受影响集合改宽的重构**不会改变任何一次求值的答案**，值类测试全绿，只有这类断言会叫。0.3.13 的 `closure_wbtest.mbt` 在小表上守同一件事，这里是 10 万格与 5000 深链上的版本。

## 0.3.21：列水位早停，以及把建表从粘贴里拆出来

一份外部性能分析（白盒探针，按场景给了数字）指出四个热点。这一版先做两项最小、可验证的：

- **列水位早停**：`any_precedent_changed` 原来对每个范围**逐格扫面积**判断「这一代有没有东西变」，现在按列维护本代变化行的水位（stamp / min / max），范围查询是 O(宽) 而不是 O(面积)。`moon bench cutoff` 的 `same-value edit under SUM(A1:A1000)`：**28.4 → 22.4 µs**；100 格版 3.7 → 3.2 µs。
- 剩下的 ~20 µs 不在这个函数里：`dfs_order` 的 `precedent_list` 仍按面积枚举范围单元（P3 类问题），改它必须同时重组 `in_cycle` 污染检查，不在这一版里。
- **拆开建表**：`paste 2000` 与 `install 2000` 两条基准原来把 `new_sheet` 包在计时闭包里，读起来像「粘贴 2000 格要 4–7 ms」；现在建表单独一条基准（`open a 400 x 250 sheet`，3.2 ms），粘贴本身 1.96 ms。

## 0.3.22：一个区间不再被物化两次

外部性能分析把 `SUM(A1:A1000)` 的一次编辑逐段拆开：同一个矩形在拓扑排序里被 `precedent_list` 展开成 1000 元素 `Array[Int32]`，在求值里又被 `collect_values` 展开成 1000 元素 `Array[Value]`；真正「算」的 1000 次累加反倒最便宜。

- **DFS 不再展开区间**：`dfs_order` 的栈上每层改存游标（`bwd` 下标 / 矩形下标 + 行 / 列），矩形按表尺寸夹紧后按行主序直接用 `row * cols + col` 取格，不再为每个被访问节点分配 `Array[Int32]`；产出顺序、越界跳过与环标记与旧实现一致（121 测试 + `bench --check` 计数不动）。
- **聚合直接吃矩形**：`SUM`/`AVERAGE`/`AVG`/`MIN`/`MAX`/`COUNT`/`COUNTA` 直接在矩形上累加，不再先建中间 `Array[Value]`；越界格仍按 `#REF!` 喂入、顺序不变。其他函数（`SUMIF` 等）仍走原来的展开。
- 数字（`moon bench cutoff`，wasm-gc，本机）：`same-value edit under SUM(A1:A1000)` 12.1 → **5.5 µs**；新增的 `change a literal cell under SUM(A1:A1000)`（真重算）22.2 → **11.4 µs**；100 格版 1.85 → 1.17 µs；`full recalculation of 2000 formulas` 446 → 368 µs；`propagate along a 200-cell chain` 31.2 → 28.7 µs。

## 0.3.23：64 槽解析缓存，以及更瘦的 trace_csv

- **解析缓存**：`parse_for_install` 原来只有 `last_text/last_ast` 一格；粘贴一块交替出现的公式（例如复制下来的 8 种 SUM 循环）每一格都会重新解析。现在按 `String::hash` 直接映射到 64 个槽（冲突覆盖；解析错误不缓存），AST 仍然不可变、可共享。`moon bench cutoff` 新增 `paste 2000 cells carrying eight different formulas`：**3.14 → 0.84 ms**（与同式粘贴的 0.89 ms 基本持平）；同式基准 0.89 → 0.88 ms 不变。
- **`trace_csv`**：复用 changed 集合（`stoppers_with` 不再自建一份）、`StringBuilder(capacity=…)` 预分配、`write_cell_name` 直写地址（不再每行建 `letters` 与数字字符串）、`get_or_default` 去掉每行 `Map.get` 的 Option 分配、`trace_edges` 直接走 `bwd`/矩形不再为每个 trace 格分配 `precedent_list`。新增 `export a 512-row trace_csv` 基准：**421.8 → 241.8 µs**（其中 `trace_edges` 41.8 → 23.2 µs、导出循环 154 → 104 µs）；输出逐字节不变（两条精确字符串测试 + 69 项冒烟）。

## 0.3.26：SUMIF / AVERAGEIF / COUNTIF 直读矩形

0.3.22 已经让 `SUM`/`AVERAGE`/`MIN`/`MAX`/`COUNT`/`COUNTA` 直接遍历矩形；`SUMIF`/`AVERAGEIF`/`COUNTIF` 仍走 `collect_values`，每次编辑都把 1000 格范围展开成 `Array[Value]`。

- `eval_criteria_fn` 对 `ARange` 走夹紧后的矩形（越界格本来就是 `#REF!`，`crit_match` 对错误永远 false，跳过它们不改变命中与求和顺序）；带第三参数且两个矩形形状相同时同步遍历两个矩形，形状不同仍回退到原来的 `collect_values`（按位置配对、长度检查）。
- 新基准（`moon bench cutoff`，wasm-gc，本机同一轮）：`change a literal cell under SUMIF over A1:A1000` **20.04 → 11.28 µs**；`change a literal cell under COUNTIF over A1:A1000` **17.98 → 11.83 µs**。
- 边界：`SUMIFS`/`COUNTIFS`、`PRODUCT`、`MEDIAN`、`CONCAT` 仍走 `collect_values`，未改。

## 0.3.27：剩余 collect_values 收尾、want_trace、new_sheet 惰性分页

- **`SUMIFS`/`COUNTIFS`**：所有范围参数都是同形状 `ARange` 时同步遍历各矩形（不同形状仍回退旧的位置配对路径）；`SUMIFS` 的 `sum_range` 越界且命中时返回 `#REF!`。
- **`PRODUCT`/`MEDIAN`/`CONCAT`**：`ARange` 直接遍历矩形，越界返回 `#REF!`，其余参数逐个 `eval_ast`；不再先展成 `Array[Value]`。
- 数字（`moon bench cutoff`，wasm-gc，本机同一轮）：

| 基准 | 0.3.26 | 0.3.27 |
|---|---|---|
| change a literal cell under SUMIFS over A1:B1000 | 34.84 µs | **24.59 µs** |
| change a literal cell under COUNTIFS over A1:A1000 | 20.39 µs | **18.63 µs** |
| change a literal cell under PRODUCT over A1:A1000 | 14.67 µs | **7.77 µs** |
| change a literal cell under MEDIAN over A1:A1000 | 21.57 µs | **15.63 µs** |
| change a literal cell under CONCAT over A1:A1000 | 17.70 µs | **12.29 µs** |

- **`want_trace` 开关**：`RecalcReport` 加 `trace_on`；`set_cell_untraced` / `set_cells_untraced` / `recompute_all_untraced` 不记录逐格 trace（`trace_rows == 0`、`trace_truncated == false`，计数与 changed 集合相同）。5000 消费者宽表上 trace 只占约 1%（`1.05 ms` vs `1.04 ms`，在噪声内），这个开关主要给只读计数器的批处理/后台路径用。
- **`new_sheet` 惰性分页**：新增 `Paged[T]`（256 格/页；读缺失页返回默认值，首次写入才分配页）；`formulas`、`texts`、`fwd`、`bwd`、`ranges_of` 改为分页列（10 万格省去约 4 MB 零初始化），`values` 仍是密集 `Array[Value]`（`eval_ast` 的签名要求）。`open a 400 x 250 sheet`：**2.35 → 1.04 ms**（约 2.3×）。

## 0.3.28：收紧分页范围（修 0.3.27 的全量重算回归）

0.3.27 把 `formulas` 与 `texts` 也改成 `Paged[T]` 之后，用「HEAD vs base commit、同一台机器同一轮」的对比脚本量出两处退化（对照 0.3.26）：

- `full recalculation of 2000 formulas` 384.7 → **675.0 µs**：全量重算要扫 `0..<n` 的 `formulas[i]` 找非空格，10 万次分页读把这一步放大了。
- `edit a literal cell on a 400 x 250 sheet` 402.3 → **473.1 ns**：每次 `install_cell` 都写 `texts[idx]` / `formulas[idx]`，分页写的除法 + 分支进了最热路径。

这一版把分页只保留在稀疏的 `fwd` / `bwd` / `ranges_of`（省 2.4 MB 零初始化），`formulas` / `texts` 回到密集 `Array`：

| 基准（对 0.3.26 基线） | base | 0.3.28 | 比值 |
|---|---|---|---|
| open a 400 x 250 sheet | 2.41 ms | **1.65 ms** | 68% |
| full recalculation of 2000 formulas | 359.6 µs | 369.5 µs | 103% |
| edit a literal cell on a 400 x 250 sheet | 441.7 ns | 477.7 ns | 108% |
| same-value edit under SUM(A1:A1000) | 5.40 µs | 5.84 µs | 108% |

所有既有基准都在 15% 门限内；回归本身记入 `docs/validation.md` 第 36 条。

## 0.3.29：计时门禁（同机同轮对比 base commit）

`scripts/bench-gate.mjs`：把 `--base <git-ref>` 检出到临时 git worktree，在 base 与 HEAD 上**交替**跑 `moon bench cutoff --target wasm-gc`（`--rounds` 默认 2，每个基准取两次中最好的一次 mean），逐项比较。HEAD 的 mean 超过 base 的 `1 + tolerance`（默认 **15%**）就失败；只比较两边都有的基准。若 base..HEAD 之间引擎源文件（`cutoff/*.mbt`，忽略 `api.mbt` 的版本串与 `*_test.mbt`）没有改动（纯文档/脚本/版本号 PR），直接跳过并 exit 0。

- `.github/workflows/ci.yml` 新增 `bench-gate` job：只在 `pull_request` 事件跑，`fetch-depth: 0`，`--base "${{ github.event.pull_request.base.sha }}" --tolerance 0.15 --rounds 2`；push 到 main 不跑（同代码两次也会抖动）。
- 本地验证（base=`aa6c047` 0.3.26，对 0.3.28）：`GATE: ok`，最大既有基准比 108%（`edit a literal cell` 与 `same-value edit under SUM(A1:A1000)`），`open a 400 x 250 sheet` 68%，`full recalculation of 2000 formulas` 103%，`propagate along a 200-cell chain` 107%，`export a 512-row trace_csv` 94%。
- 为什么不用「入库绝对基线」：同一台机器同一代码两轮可漂 50%（见上面 0.3.20 的说明）；同机同轮的相对比较把机器速度约掉，且门限就是评审要的 15%。计数门禁（`bench.mjs --check`）保持不变。

## 0.3.30：列桶加第二级行桶

评审性能表最后一项：列桶 1 万条时 `dependents_of` ≤ 2 µs。`range_by_col` 每列只有一个桶，`dependents_of` 要扫完这一列的全部矩形再比行区间（原报告 27.8 µs；0.3.29 上的新增基准 37.10 µs）。

- **行桶第二级**：`range_by_col[c]` 变成按 `RANGE_ROW_BUCKET = 16` 行切分的行桶（列级 `None` 惰性分配，没有矩形的列不分配行桶数组）；插入 / 压缩时矩形登记到覆盖的每个列 × 行桶，`dependents_of` 只扫 `range_by_col[col][row / 16]`，仍过滤墓碑（`target >= 0`）并检查行区间，结果顺序与语义不变。
- **`sheet_stats`**：`buckets` 仍是有矩形的列数；`max_bucket` 现在是一个列 × 行桶里的最大矩形数（文档同步）。
- 数字（`moon bench cutoff`，wasm-gc，本机同一轮）：新增基准 `dependents of A1 with 10000 rectangles in column A`（11×1000 表，1 万条矩形只有约 10 条覆盖 A1）：**37.10 µs → 0.71 µs**（约 52×；bench-gate 热态 1.16 µs）。现有基准无退化：以 0.3.29（`e1e455d`）为 base 的 `scripts/bench-gate.mjs` 得 `GATE: ok`，最大比值 109%（`export a 512-row trace_csv`），其余 ≤106%。
- **顺带修掉 bench-gate 的冷启动偏差**：同一台机器上，空闲后的第一次整套 `moon bench` 会把前六条基准跑快约 1.5×，紧接着的第二次慢回来；交替轮次 + best-of-2 会把唯一一次「冷」运行永远留给先跑的 base，本机实测因此出现 6 项假退化（`edit a literal cell` 456 ns → 766 ns，与单跑 443 ns 矛盾）。现在在计轮之前先丢弃一次预热运行（`runBench(repo)`），之后 base / head 都从热态开始；CI 时间多一轮整套基准（约 20–30 s）。

## 0.3.31：列桶换成区间树

ADR-0008 的替换点结案。0.3.30 的「列 × 16 行桶」仍有两类结构性成本：同一行桶里 1 万条不覆盖查询行的矩形要全扫（如 1 万条 `=SUM(A1:A1)` 查 A16、1 万条 `=SUM(A2:A2)` 查 A1），且矩形按覆盖行桶数重复登记（宽度 × 行桶跨度）。

- **每列一棵区间树**（`range_by_col : Array[RangeTree?]`，没有矩形的列 `None`）：节点按 `(r1, r2)` 装一个**不同的区间**，相同区间的矩形共用节点，槽号按登记顺序放在节点的 `slots` 里（粘贴/填充一列相同公式只往列表追加，O(1)）。节点是 treap（按槽号哈希的确定性优先级），带子树 `max_end`；查询点在 `max_end < row` 时整棵剪枝，`r1 > row` 时只往左走，命中节点再过滤墓碑（`target >= 0`）。单节点 `slots` 已按槽号有序，多个节点命中时排序，输出顺序与旧桶一致。
- **插入迭代化**：父指针 + 旋转，`max_end` 只在祖先尚未覆盖 `r2` 时向上传播。第一版递归 + 每个祖先都刷新 `max_end`，且优先级用了对顺序槽号单调的 xorshift，`install 2000` 一度退化 10 倍、相同区间粘贴也退化；bench-gate 把它们挡住后，改成「按优先级哈希的 treap + 相同区间合并节点 + 就地压缩改号」才回到门限内。
- **压缩就地改号**：`compact_ranges` 不再清空所有树后重插活矩形，而是按旧→新槽号映射原地重写各节点 `slots`；只有出现空节点时才用存活节点重建树。
- 数字（`moon bench cutoff`，wasm-gc，同机同轮）：

| 基准 | 0.3.30 | 0.3.31 |
|---|---|---|
| dependents of A1 with 10000 rectangles in column A | 0.72 µs | **0.21 µs** |
| dependents of A16 with 10000 rectangles over A1 | 39.59 µs | **15.6 ns** |
| dependents of A1 with 10000 rectangles over A2 | 35.46 µs | **17.1 ns** |

- `scripts/bench-gate.mjs --base 8a15eb9 --rounds 2`：`GATE: ok`，最大 108%（`edit a cell on a sheet holding 2000 rectangles`），其余 ≤106%；`install 2000` 98%、`a sheet holding 10000 rectangles` 98%、`rewrite one` 101%、`paste 2000` 同式 102% / 8 种 103%。
- `sheet_stats`：`buckets` 仍是有矩形的列数；`max_bucket` 仍是单列里的矩形条目数（树节点按 `slots` 累计，`RangeTree.count` 维护，不按不同区间节点数）。

## 0.3.32：列/行两级区间树、直接删除、侵入式 ranges_of

0.3.31 留下的三条边界一次收掉：

- **2D 索引**：外层列区间树（`ColTree`，treap，节点按 `(c1,c2)` 分组相同列跨度，子树带 `max_c2`）每个列节点挂一棵内层行区间树（按 `(r1,r2)` 分组，`max_end`）。矩形只登记 **1 次**，与列宽、行高无关；点查询沿列树剪枝，在每个覆盖 `col` 的列节点查行树。单列单区间有快速路径跳过递归。新基准 `install 2000 wide rectangle formulas (100 columns)`（120×250 表，2000 条 `=SUM(A1:CV2)`）：**6.11–6.60 ms → 3.64 ms**（约 1.7–1.8×；0.3.31 按覆盖的 100 列各登记一次）。
- **直接删除 + 槽位复用**：槽位记录 `slot_col_node`/`slot_node`/`slot_pos`；节点 `slots` swap-remove 并同步 `slot_pos`；空行节点从 treap 旋转删除、空列节点从列 treap 删除，数组索引进 `free_nodes` 复用；槽位进 `free_slots` 复用。`clear_deps` 不再写墓碑，`dead_ranges`/`compact_ranges`/`RANGE_RECLAIM_FLOOR`/`dead_range` 全部消失；`SheetStats.ranges` 是活矩形数，`tombstones` 字段保留但恒 0。
- **`ranges_of` 侵入式链表**：`ranges_head`/`ranges_tail : Paged[Int32]`（默认 -1）+ `slot_next_owned`；同格多个矩形按解析顺序 append O(1)，`clear_deps` 沿链表直接删除，`precedent_list` / `dfs_order` 游标 / `any_precedent_changed` / `trace_edges` 改走链表；不再为每个公式格分配小数组。
- 数字（`moon bench` + bench-gate，base 0.3.31 `e5030b3`，同机同轮）：`GATE: ok`，最大 109%（`edit a cell that owns a rectangle`），其余 ≤105%；`dependents of A1 with 10000 rectangles in column A` 330→308 ns（93%），`over A2` 29.0→24.0 ns（83%），`A16 over A1` 25.9→20.4 ns（79%）；`a sheet holding 10000 rectangles` 98%、`install 2000` 100%、`paste 2000` 94%–99%、`full recalculation of 2000 formulas` 97%。
- `sheet_stats` 的 `buckets` / `max_bucket` 改为按活跃列节点（列跨度桶）统计；宽矩形不再按列重复计数。
- 文档：新增 [ADR-0012](adr/0012-2d-interval-tree-and-direct-deletion.md)，[ADR-0009](adr/0009-tombstoned-rectangles.md) 标为被取代。

## 0.3.33：矩形交叠查询与去掉墓碑字段

- **`ranges_overlapping(sheet, col1, row1, col2, row2)`**：0.3.32 的列/行两级区间树补上公开的矩形交叠查询。查询矩形归一化并夹到表内；外层列树用 `c1 <= qc2 && max_c2 >= qc1` 剪枝，内层行树用 `r1 <= qr2 && max_end >= qr1` 剪枝；槽位来自活矩形，目标格按行主序排序去重。新基准 `ranges overlapping A1:A10 with 10000 rectangles`（11×1000 表、10000 条单行矩形）：**5.33 µs**，返回 100 个目标格；`range_index_wbtest.mbt` 覆盖跨列、多区间、空交与越界。
- **删除 `SheetStats.tombstones`**：直接删除后该字段恒 0，0.3.33 从公开结构移除；`webui/view.mbt` 去掉墓碑显示分支，`sheet_stats` 只报告活矩形数、活跃列桶、最大桶、generation、累计重算。
- 验证：125 测试（wasm-gc + js）、`bench.mjs --check` 五组计数、70 项冒烟全绿；`scripts/bench-gate.mjs --base a8fde2b --rounds 2` `GATE: ok`，最大 106%（`paste 2000 cells carrying the same formula`），其余 ≤105%，`dependents` 三基准 98%/96%/83%。

## 0.3.34：sweep 暂存数组复用与 append_dependents

- **sweep 暂存数组**：`collect_affected` / `dfs_order` / `propagate_cycles` / `sweep` 原先每次编辑都新分配 `affected`、`queue`、`order`、`stack`、`modes`/`poss`/`rows`/`cols`；现在这些都是 `Sheet` 上的私有 `sweep_*` 数组，每次开头 `clear()` 后复用容量。`set_cell_with` / `set_cells_with` / `recompute_all` / `recompute_all_untraced` 的根集合也放进 `sweep_roots`（单格编辑不再分配 `[i]`）。
- **`append_dependents`**：`dependents_of` 拆成 append 版本 + 返回新数组的包装；`collect_affected` / `propagate_cycles` 的 BFS 改用 `sweep_deps`，不再为每个被访问节点分配结果数组；公开 `direct_dependents` / `dependents_of` 行为不变。
- 验证：`scripts/bench-gate.mjs --base c821ae5 --rounds 2` `GATE: ok`，最大 113%（`install 2000 wide rectangle formulas (100 columns)`，2.09 → 2.37 ms；与本次改动无关的同机波动），其次 110%（`full recalculation of 2000 formulas`）；编辑路径：`edit a literal cell on a 400 x 250 sheet` 465.3 ns → 326.5 ns（70%）、`propagate along a 200-cell chain` 32.72 µs → 23.81 µs（73%）、`edit a cell on a sheet holding 2000 rectangles` 511.3 ns → 394.0 ns（77%）、`same-value edit under SUM(A1:A100)` 86%、`edit the only rectangle on a 100k-cell sheet` 90%。只读基准（`dependents` 三条、`ranges overlapping`、`a sheet holding 10000 rectangles`）91%–102%。
- 边界：暂存数组随 `Sheet` 常驻（容量等于历史最大扫描规模），同一个 `Sheet` 不能重入 `sweep`；125 测试（wasm-gc + js）与 `bench.mjs --check` 不变。

## 0.3.35：单格安装复用 parse memo 与引用列表暂存

- **单格安装也走 parse memo**：`install_cell` 原先走 `parse_cell_text`，重复安装同一公式文本（列填充、重写公式、重复按键）每次都要重新 lex/parse；现在和批量路径一样走 `parse_for_install` 的 64 槽缓存（键是展开命名区间后的文本，AST 只读共享）。
- **引用列表暂存**：`install_cell_with` 原先每次分配 `cells` / `rects` 两个数组调用 `collect_refs`；现在用 `Sheet.install_cells_scratch` / `install_rects_scratch` 清空后复用，`ALit` / `AOmitted` 直接跳过 `collect_refs`（字面量编辑不再分配两个空数组）。
- 验证：`scripts/bench-gate.mjs --base 8bb6de0 --rounds 2` `GATE: ok`，无退化（最大 107%，ns 级 `dependents` 噪声）；`a sheet holding 10000 rectangles` 8.61 → 2.28 ms（26%）、`install 2000 rectangle formulas` 2.73 → 0.72 ms（26%）、`install 2000 wide rectangle formulas (100 columns)` 2.17 → 0.31 ms（14%）、`edit a cell that owns a rectangle` 1.53 µs → 525.6 ns（34%）、`rewrite one rectangle on a sheet holding 10000 of them` 1.60 µs → 530.9 ns（33%）、`rewrite the only rectangle on a 100k-cell sheet` 1.70 µs → 589.2 ns（35%）、`edit a cell on a sheet holding 2000 rectangles` 324.4 → 144.4 ns（45%）、`edit a literal cell on a 400 x 250 sheet` 281.7 → 120.3 ns（43%）；`paste 2000` 同式 91% / 8 种 90%、`same-value edit under SUM(A1:A100)` 81%、`full recalculation of 2000 formulas` 94%。
- 边界：安装暂存数组随 `Sheet` 常驻（容量保留历史最大值），不可重入；parse memo 对唯一文本多一次 hash 与槽位比较（本轮无退化）。125 测试（wasm-gc + js）与 `bench.mjs --check` 不变。

## 0.3.36：DFS 矩形扫描按受影响行水位剪枝与全量重算跳过空槽

- **矩形扫描剪枝**：`dfs_order` 原先对每个区间前驱逐格检查整个矩形（`SUM(A1:A1000)` 每次编辑扫 1000 格）。现在 `Sheet` 按列维护本次受影响集合的行水位（`aff_col_stamp` / `aff_row_min` / `aff_row_max`，首次遇到矩形时惰性构建），无环（`cycle_count == 0`）时只扫受影响行与矩形相交的行区间，没有受影响格则跳过整个矩形；有环时回退旧的逐格扫描以保留环污染检查。栈上不再增加数组，恢复时重算行上限。
- **全量重算不扫空槽**：`install_cell_with` 在 `formulas` 槽首次变成 `Some` 时把格号追加到 `installed_cells`；`recompute_all` 遍历该列表而不是 `0..<n`。
- 验证：`scripts/bench-gate.mjs --base a075780 --rounds 2` `GATE: ok`，最大 113%；`same-value edit under SUM(A1:A1000)` 5.23 µs → 271.8 ns（5%）、`same-value edit under SUM(A1:A100)` 742.0 ns → 273.7 ns（37%）、`change a literal cell under SUM(A1:A1000)` 10.49 → 5.44 µs（52%）、`SUMIF` 11.94 → 6.26 µs（52%）、`SUMIFS` 28.27 → 14.78 µs（52%）、`COUNTIF` 11.12 → 6.47 µs（58%）、`COUNTIFS` 16.89 → 11.99 µs（71%）、`PRODUCT` 7.48 → 2.55 µs（34%）、`MEDIAN` 14.72 → 10.19 µs（69%）、`CONCAT` 11.86 → 6.64 µs（56%）、`full recalculation of 2000 formulas` 375.14 → 258.91 µs（69%）；其余基准 94%–113%（`edit a literal cell on a 400 x 250 sheet`、`5000 consumers` 等热路径与 `dependents` ns 级噪声）。
- 边界：行水位是过近似（同列 min..max），多受影响格分散时会多扫中间行；有环时退回全矩形扫描；全量重算访问顺序为安装顺序而非格号顺序（值与计数不变）。125 测试（wasm-gc + js）与 `bench.mjs --check` 不变。

## 0.3.37：单格求值快速路径与无区间/无环短路

- **求值固定开销**：`read_cell` 用 `col >= cols` + `row * cols + col < values.length()` 替代 `rows_of` 除法与 `cell_index` Option；`arith` 对 `(VNum, VNum)` 走快速路径（跳过两次 `to_num` 与 `Result` 匹配）；`SUM` 走专用 `sum_args`（不建 `Acc`、不逐格函数调用，保持首错/空白/文本/出界语义），`aggregate_args` 对 `SUM` 直接分派。
- **无区间/无环短路**：`live_ranges == 0` 时 `dfs_order` 跳过 mode 1 的 `ranges_head` 查询与矩形循环、`any_precedent_changed` 在直接引用后直接返回 false；`cycle_count == 0` 时跳过 `propagate_cycles`；`sweep` 只在 `live_ranges > 0` 时更新按列变化水位（省掉变化格的 `%`/`/`）。
- 验证：`scripts/bench-gate.mjs --base a1f6faa --rounds 2` `GATE: ok`，无退化（最大 105%，ns 级 `dependents` 噪声）；`edit one input with 5000 consumers` 843.52 → 723.55 µs（86%）、untraced 851.07 → 688.30 µs（81%）、`propagate along a 200-cell chain` 38.04 → 33.18 µs（87%）、`change a literal cell under SUM(A1:A1000)` 8.75 → 5.63 µs（64%）、`change a literal cell under SUMIF over A1:A1000` 12.05 → 10.16 µs（84%）；`edit a literal cell on a 400 x 250 sheet` 94%、`paste 2000` 93%、`full recalculation of 2000 formulas` 102%。
- 文档：`docs/validation.md` 第 37 条（PR #44 CI bench-gate 抓到 literal edit 115%，跳过无环复位后回到 104%）；`docs/scope.md` `ui.mjs` 过时大小 582 KB / gzip 71 KB → 705 KB / gzip 88 KB，验证记录 36 → 37 条。125 测试（wasm-gc + js）与 `bench.mjs --check` 不变。

## 0.3.38：稀疏 SUM 页跳过、单格成本拆分与 nightly 收敛

### 200 格链单格成本（同机同轮 `moon bench cutoff`，ns/格）

| 路径 | 一次耗时 | 每格 |
|---|---:|---:|
| 增量编辑 `propagate along a 200-cell chain` | 22.8–23.5 µs | **115–117 ns** |
| 同一 200 格链全量重算 `full recalculation of a 200-cell chain` | 15.4–15.8 µs | **77–79 ns** |
| 只求值 `evaluate a 200-cell chain directly (no sweep)` | 3.53–3.67 µs（199 格） | **18 ns** |

增量单格比全量贵约 48%–50%，差值来自增量路径的 `collect_affected` BFS 与逐格 `any_precedent_changed` 检查，**不是依赖重建**：`clear_deps` 只在编辑根的 `install_cell_with` 调用（`set_cell` / `set_cells` / 名字重装），传播中重算的格子公式未变、不碰依赖边。只求值的 ~18 ns/格是剩余下限；后续动 `value_eq` 比较或存储布局前先对照这张表。

### 稀疏 SUM

- **页级非空计数**：`Sheet.value_page_nonblank`（每 256 格一页）只在值空白↔非空切换时更新；`eval_formula` 对顶层表内 `SUM(单一区域)` 走 `sum_range_sheet`：单列按页跳过空页（整页计数为 0 时直接跳到下一页首行），多列跳过整行覆盖页全空的页；其余与越界回退 `eval_ast`，首个错误保持行主序。
- 基准（与 0.3.37 交替两轮取最好）：`SUM over 1000 mostly blank cells under a changed literal` **3.63 µs → 0.807 µs**（22%，4.5×）、`change a literal cell under SUM(A1:A1000)` **3.86 → 3.30 µs**（85%）；`propagate` / `full 200-chain` / `evaluate direct` 分别 103% / 98% / 104%（同机噪声）。
- **50,000 种子 nightly**：`convergence_wbtest.mbt` 新增 `#skip` 的 50,000 序列测试（默认 125 测试不变），`.github/workflows/nightly.yml` 用 `--include-skipped` 运行；本机 `moon test --target wasm-gc cutoff --include-skipped` 126/126 通过，4.8 s。
- **版本说明**：见 `CHANGELOG.md` 顶部（0.3.17–0.3.38 同一轮性能/验证迭代；0.3.x 公开 API 冻结）。

## 0.3.39：扫掠戳列合并、同值写回停点与 Value 的 Show

### 建表：两条 per-cell 戳列合并进现有列

外部评审的形状拆解是 400×250 / 30×1000 / 1000×100 / 100×1000（成本只随格子数走，指向 `new_sheet` 的 per-cell 稠密数组）。本机先核对基线：`bench-gate --base 5af86f1`（0.3.34）的 `open a 400 x 250 sheet` 是 104%（1.61 → 1.67 ms），没有复现外部报的 1.80 → 5.68–6.14 ms。

照建议把 `state` / `changed_gen` 改成 256 格/页的 `Paged` 先试了一轮：
- 泛型 `Paged[Int32]` 版：`edit one input with 5000 consumers` 131%–134%、`propagate along a 200-cell chain` 136%、`full recalculation of a 200-cell chain` 126%、`same-value edit under SUM(A1:A1000)` 124%。
- 专写非泛型 `PagedInt` 版：`5000 consumers` 132%–143%、`full recalculation of a 200-cell chain` 138%、`propagate` 126%、`same-value edit under SUM(A1:A100)` 121%。
逐边查页在 `dfs_order` / `any_precedent_changed` 的热循环里加了一次页表索引与分支，抵消了省下的建表时间；所以改成**去掉数组本身**：`state` 折进 `seen` 的低两位（高比特存代际），`changed_gen` 折进 `root_gen` 的 bit1（bit0 root）。`new_sheet` 少两条 10 万格 `Array[Int32]`，热路径仍是一维数组下标 + 位移/掩码，没有页表。

| 基准（本机） | 0.3.38 | 0.3.39 |
|---|---:|---:|
| `open a 400 x 250 sheet`（wasm-gc，单跑） | 1.58 ms | **1.23–1.40 ms** |
| `open a 400 x 250 sheet`（默认 js，单跑） | 2.36 ms | **1.83 ms** |
| `open a 400 x 250 sheet`（bench-gate 同轮） | 1.65 ms | **1.38 ms（84%）** |

- 本机 `bench-gate` 抖动大（未改动的 `evaluate a 200-cell chain directly (no sweep)` 单独连跑 4 次是 3.50–5.60 µs），所以同一轮里会有噪声项越过 15%；最终以 CI 的 `bench timing gate` 和上表单跑为准。
- `bench-gate` 同时挂到 main 的 push（`base=github.event.before`），PR 上仍失败，main 上 `continue-on-error` + `::warning::`。

### 同值写回：root 也是停点

把同一个值再敲一遍（`A1: "2" → "2"`）时 trace 是 `A1 root ... changed=no`，下游 B1 / C1 是 `cutoff`；原先 `stoppers_with` / `cutoff_reason` 只把 `input_changed && changed=false` 当停点，于是 C1 的 `cutoff_reason` 是 `None`。现在条件扩为 `(input_changed 或 root) && changed=false`：`cutoff_reason(C1)` → `stop=A1, steps=2`，`cutoff_reason(A1)` → `steps=0`，`trace_csv` / `report_json` 的 `stopped_by` 也指向 `A1`；root 值真变时仍 `None`。`Value` 新增 `pub impl Show for Value`（复用 `to_text`），`println(value)` 与字符串插值直接可用。

- 验证：`cutoff/reason.mbt`、`cutoff/trace_report.mbt`、`cutoff/api.mbt`、`cutoff/value.mbt` 各补断言；测试 125 → 127（wasm-gc / js 各 127/127）。

## 0.3.40：无矩形表的直边快路径与打包位直读

0.3.38 的单格成本表把增量单格 ~115 ns 拆成 ~18 ns 求值 + sweep 排序/记账 + BFS/cutoff 检查。这一轮针对「无活矩形」的常见表（200 格链、5000 消费者、字面量编辑、批量粘贴）把固定开销往下压：

- **BFS**：`collect_affected` 在 `col_tree.root < 0` 时不经过 `append_dependents` 与 `sweep_deps`，直接遍历 `fwd`；`gen` 与 `gen << 2` 提到循环外。
- **DFS**：`dfs_order` 在 `live_ranges == 0` 时走新的 `dfs_order_direct`，只保留 `stack` / `poss` 两条游标栈（删掉 `modes`/`rows`/`cols` 与矩形分支）；有区间的表保留原路径。两条路径都直接读写 `sheet.seen` 的打包位（高比特代际、低两位 DFS 颜色），`state_of`/`set_state` 不再存在。
- **sweep**：`cycle_count == 0` 时跳过每格 `in_cycle` 读取；`live_ranges` 提到循环外；无区间时在循环内直接检查 `bwd` 的 changed 位（不调 `any_precedent_changed`）；trace push 内联；`set_cell` / `set_cells` 只做一次 `idx_of`。

| 基准（本机，0.3.39 vs 0.3.40 同轮交替两次取最好） | 0.3.39 | 0.3.40 | 比值 |
|---|---:|---:|---:|
| `edit a literal cell on a 400 x 250 sheet` | 150.4 ns | **111.8 ns** | **74%** |
| `propagate along a 200-cell chain` | 25.21 µs | **20.10 µs** | **80%** |
| `edit one input with 5000 consumers` | 579.9 µs | **369.1 µs** | **64%** |
| `edit one input with 5000 consumers, untraced` | 521.8 µs | **347.9 µs** | **67%** |
| `full recalculation of a 200-cell chain` | 16.02 µs | **11.59 µs** | **72%** |
| `evaluate a 200-cell chain directly (no sweep)` | 3.74 µs | 3.74 µs | 100% |
| `same-value edit under SUM(A1:A1000)` | 333 ns | 330 ns | 99% |
| `full recalculation of 2000 formulas` | 228.6 µs | 236.1 µs | 103%（噪声内） |

- 验证：127 测试（wasm-gc + js）、`--include-skipped` 128/128、`bench.mjs --check` 五组计数、70 项冒烟；`evaluate direct` 不改动代码作为对照保持 100%，说明本机这一轮读数没有整体漂移。
- CI bench-gate（PR #52）首跑除 `full recalculation of 2000 formulas` 报 125%（本地交替探针是 103%，重跑后 7/7 全绿，其余 32 项首跑即 ok，改动项 64–80%）外全部通过；该条记为 runner 噪声。

## 0.3.41：同文本重装跳过、小矩形 SUM 快路径与 sweep 局部计数

重复把同一个值 / 同一条公式写回同一格是最常见的操作：文本没有变，AST 和依赖边也不会变，但 `install_cell_idx` 每次都 `clear_deps`、解析（memo 命中仍要哈希）、`collect_refs`，再把矩形从列/行两级区间树删掉再插回；`a sheet holding 10000 rectangles` 每次重写 1 万条相同 `=SUM(A1:A2)` 都在付这笔钱。

- **同文本重装跳过**：`install_cell_idx(..., force)` 在 `texts[idx] == text` 且已有非 `#PARSE!` AST 时直接返回 `""`；`set_cell` / `set_cells` 传 `force = false`，名称重装（`reinstall_name_users` → `install_cell_cached`）传 `force = true`。sweep 不变，所以 `visited / recomputed / skipped / changed` 与 trace 与原行为一致。
- **小矩形 SUM**：`sum_range_sheet` 面积 ≤16 时直接逐格累加，不为 `=SUM(B1:B2)` 这类形状付页索引与跨页除法；`SUM(A1:A1000)` 等大范围仍走空页跳过。
- **sweep 局部计数**：`report` 的四个计数与 `sheet.total_recomputes` 在循环里累积到局部变量，结束时一次写回；`trace_cap` 提前计算。

| 基准（本机，0.3.40 vs 0.3.41 同轮交替两次取最好） | 0.3.40 | 0.3.41 | 比值 |
|---|---:|---:|---:|
| `edit a cell that owns a rectangle` | 562.0 ns | **229.3 ns** | **41%** |
| `install 2000 rectangle formulas` | 789.2 µs | **482.7 µs** | **61%** |
| `a sheet holding 10000 rectangles` | 2.54 ms | **1.56 ms** | **61%** |
| `edit a literal cell on a 400 x 250 sheet` | 117.8 ns | 112.8 ns | 96% |
| `same-value edit under SUM(A1:A1000)` | 325.1 ns | 306.8 ns | 94% |
| `full recalculation of 2000 formulas` | 238.6 µs | 242.4 µs | 102%（噪声） |
| `edit one input with 5000 consumers` | 353.3 µs | 361.1 µs | 102%（噪声） |
| `export a 512-row trace_csv` | 276.9 µs | 271.1 µs | 98% |
| `rewrite one rectangle on a sheet holding 10000 of them` | 568.6 ns | 597.0 ns | 105%（噪声） |
| `evaluate a 200-cell chain directly (no sweep)`（未改动对照） | 3.62 µs | 3.73 µs | 103%（噪声） |

- 验证：127 测试（wasm-gc + js）、`--include-skipped` 128/128、`bench.mjs --check` 五组计数、70 项冒烟；名字重装/解析错误/环等差分与收敛测试全部通过。

## 0.3.42：清空/连续同文本解析快路径与 trace 导出紧凑化

- **空文本与同文本解析**：`install_cell_idx` 对 `text == ""` 跳过 `expand_names` 和解析记忆，直接清依赖并写 `ALit(VBlank)`；`parse_for_install` 增加私有的一格 `parse_last_text` / `parse_last_ast`，连续同文本安装只做字符串比较，64 槽哈希记忆仍在，槽位命中时也更新这一格。
- **`stoppers_with` 紧凑邻接**：按 trace 下标建 `head` / `edge_to` / `edge_next` 与 `dist` / `stop_of` 数组，替代原来按格号的三张 Map 与每节点 `Array[Int32]`（512 格链少分配 511 个小数组）；最后仍组装返回 `Map[Int32, (Int32, Int32)]`，stop 排序/同距取小语义不变。
- **`trace_csv` 行循环**：直接读 `sheet.values[node]` / `sheet.texts[node]`，一次除法拆 `row`/`col`；同一拆分方式用于 `mark_affected_col`、`sweep` 变化格与 `reason_at`。

| 基准（本机交替探针，两次/三次取最好） | 0.3.41 | 0.3.42 | 比值 |
|---|---:|---:|---:|
| `export a 512-row trace_csv` | 231.5 µs | **195.4 µs** | **84%** |
| `paste 2000 cells carrying the same formula` | 722.1 µs | **668.2 µs** | **93%** |
| `edit a literal cell on a 400 x 250 sheet` | 95.5 ns | **86.9 ns** | **91%** |
| `edit one input with 5000 consumers` | 334.3 µs | 326.2 µs | 98% |
| `full recalculation of 2000 formulas` | 338.8 µs | **326.6 µs** | **96%** |
| `evaluate a 200-cell chain directly (no sweep)`（未改动对照） | 3.18 µs | 3.17 µs | 100% |

- 验证：127 测试（wasm-gc + js）、`--include-skipped` 128/128、`bench.mjs --check` 五组计数、70 项冒烟；`trace_report` 的精确 CSV、`report_html`、`reason` 的 tie 用例都通过。

## 0.3.43：判据/聚合快路径、trace stops 对齐与 JSON 直写

- **判据与聚合**：`eval_criteria_fn` 两参数数值判据把 `op`/`num` 提出循环、用 `x - target` 直接比较并同轮累加 `hits/sum/numeric`；三参数同形且在界内时预算行基址。`eval_criteria_multi` 在界内预算各区间左上索引，单判据走专用快路径。`MEDIAN` 非 NaN 走三路 quickselect，含 NaN 回退旧 `sort_by`。`sum_range_sheet` 单列大范围按页边界跟踪，小矩形单列平铺步长。
- **trace 与 JSON**：`stoppers_with` 返回与 `report.trace` 对齐的 `Array[(Int32, Int32)]`；`trace_csv`/`trace_html` 行带 trace 下标；`report_json`/`cells_json`/`demo_json`/`bulk_json` 与 `cells` 命令用单个 `StringBuilder` 直写 JSON。
- **字符串/数字与扫描**：`upper_of`/`lower_of` 走 `Char::to_ascii_*`，`letter_value`/`digit_value` 码点算术；`upper_string` 全大写原样返回，`is_true_word`/`is_false_word` 不分配；`parse_num` 单次取字符、`parse_cell_text` 先试数字；`fmt_num` 拆出 `write_fmt_num` 直写 builder（无 `Array[Int32]`），`write_value_text` 用于 CONCAT/trace CSV；`used_box`/`find_all`/`lint_sheet`/`slice_cells` 扁平扫描与 Map seen；`cutoff_reason` 一次建 trace-why Map。

| 基准（本机交替探针，两次取最好） | 0.3.42 | 0.3.43 | 比值 |
|---|---:|---:|---:|
| `change a literal cell under SUM(A1:A1000)` | 4.91 µs | **2.96 µs** | **60%** |
| `change a literal cell under SUMIF over A1:A1000` | 10.22 µs | **6.89 µs** | **67%** |
| `change a literal cell under SUMIFS over A1:B1000` | 23.60 µs | **10.06 µs** | **43%** |
| `change a literal cell under COUNTIFS over A1:A1000` | 18.40 µs | **6.87 µs** | **37%** |
| `export a 512-row trace_csv` | 337.6 µs | **260.5 µs** | **77%** |
| `change a literal cell under MEDIAN over A1:A1000` | 15.74 µs | **13.78 µs** | **88%** |
| `SUM over 1000 mostly blank cells under a changed literal` | 1.32 µs | **1.07 µs** | **81%** |
| `edit a literal cell on a 400 x 250 sheet` | 91.0 ns | 90.7 ns | 100% |
| `evaluate a 200-cell chain directly (no sweep)`（未改动对照） | 5.23 µs | 5.37 µs | 103%（噪声） |

- 过程中被 bench-gate 抓到的回退：把 `crit_match` 的两级判断内联进循环让 SUMIF/COUNTIF 变为 130–136%（短 helper 被编译器处理得更好），已回退 helper 布局并改为在数值判据循环外提 `op`/`target`；`full recalc 2000` 两次 bench-gate 分别为 97% 与 93%。
- 验证：127 测试（wasm-gc + js）、`--include-skipped` 128/128、`bench.mjs --check` 五组计数、70 项冒烟；`trace_report` / `report_html` / `reason` 的精确输出与 API roundtrip 全通过。

## 0.3.44：把开表拆成机器无关的比率，并把六条稠密列改成行高水位

审查提了四件事：开表数字换机器就不可比；要公开 `Array::make(10 万)` 的单价；如果真想让开表便宜就按已安装格子的高水位增长；`edit a literal cell` 其实一直在写同一个 `"1"`。

### 建表成本拆开：六条稠密列 = 六个 `Array::make`

0.3.43 及以前，`new_sheet(400, 250)`（10 万格）在 `new_sheet` 里一次分配六条 n 格稠密列：`values` / `formulas` / `texts` / `seen` / `root_gen` / `in_cycle`。同一轮 `moon bench cutoff`（wasm-gc）把它们逐条量出来：

| 量什么 | 单次耗时 |
|---|---:|
| `open a 400 x 250 sheet`（0.3.43） | 1.60 ms |
| `Array::make(100000, VBlank)`（values） | 387 µs |
| `Array::make(100000, None)`（formulas） | 376 µs |
| `Array::make(100000, "")`（texts） | 371 µs |
| `Array::make(100000, 0)`（seen / root_gen 各一条） | 219 µs × 2 |
| `Array::make(100000, false)`（in_cycle） | 97 µs |
| 六条相加 | 1.67 ms（与 1.60 ms 的实测吻合） |

所以以前的开表时间是 O(格子数) 的纯分配：每条 `Array::make(10 万)` 在这台机器上约 0.1–0.4 ms，六条约 1.6 ms。外部机器报 6 ms 并不是引擎哪里退化了——同一份代码在那台机器上把每条分配都放慢约 5.7 倍，`open ÷ Array::make(10 万 Int32)` 的比值仍在 **7–9** 左右。这个比值与机器无关，`scripts/bench-gate.mjs` 现在把它作为独立的开表门禁：**`open a 400 x 250 sheet` ÷ `allocate 100000 Int32` ≤ 1.0**，不依赖 base commit 的绝对时间，也不随 runner 快慢变化。

### 为什么 0.3.27 的分页反而更贵，而高水位不会

0.3.27 曾把 `formulas`/`texts` 改成 256 格一页的 `Paged`：建表省了，但每次读写都要多一次页表索引与分支；0.3.28 实测全量重算 2000 从 384.7 → 675.0 µs（175%），于是回退到稠密数组。0.3.44 改成**按行高水位增长**：`values` / `formulas` / `texts` / `seen` / `root_gen` / `in_cycle` 初始为空，安装格子和安装公式时把六条列一起扩到「已安装格或公式引用到的最大行 + 1」整行（未写的尾部行不分配，容量按几何增长），因此：

- 热循环仍是 `values[i]` 这样的一维下标，没有页表查表；
- 行对齐的长度让 `values.length() / cols` 继续等于物化行数，求值器 `rows_of` 不用改；
- 空表开表不再分配任何 n 格列，只剩页表与元数据。

| 基准（本机，wasm-gc） | 0.3.43 | 0.3.44 |
|---|---:|---:|
| `open a 400 x 250 sheet` | 1.60 ms | **4.2–6.9 µs** |
| `open ÷ allocate 100000 Int32`（机器无关比值） | ~7.3 | **0.02–0.03**（门禁上限 1.0） |
| `Array::make(100000, 0)`（机器速度尺） | 219 µs | 181–244 µs（随机器波动） |

代价 / 边界：`Sheet.values` / `formulas` / `texts`（以及 `seen` / `root_gen` / `in_cycle`）的 `length()` 现在是已物化整行数 × `cols`，可能小于 `n`；`value_at` / `text_at` 与所有公开读取函数仍按表尺寸回答（未物化尾部当空白 / 空串），直接按 `0..<n` 下标读这些字段的调用方需要改用公开函数或先判长度。含大范围的公式会把列扩到该范围在表内的最大行（因此读范围时没有逐格边界分支），只有全空表的开表才完全不随格子数走。

### 基准口径两处修正

- `edit a literal cell on a 400 x 250 sheet` 原来每次都写同一个 `"1"`（同文本跳过路径），已拆成两条：`write the same literal value on a 400 x 250 sheet`（同值写回，约 97–105 ns）与 `alternate a literal cell on a 400 x 250 sheet`（真交替编辑，约 134–135 ns，差约 40 ns）；旧名字移除，bench-gate 不会把两条不同口径混成一条。
- `moon add` 冷启动的样本从 3 次扩到 6 次（29–448 秒，波动 15 倍，纯看网络与 registry 索引克隆）：README / publishing 的说明改成「几十秒到七分钟，取决于到 GitHub 的链路；全程静默，别 Ctrl+C」，不再写一个看起来像 SLO 的区间。

- 验证：127 测试（wasm-gc + js）、`--include-skipped` 128/128、`bench.mjs --check` 五组计数、70 项冒烟；本地 `bench-gate --base 339c62d --rounds 2` 无退化且 open/alloc ratio 0.028 ≤ 1.0。

## 0.3.46：清理重复资源，并把 sweep / 求值 / 搜索的热点再压一轮

0.3.45 之后基准与审计指出四处仍可压：

- sweep 每节点还在重复读 `Sheet` 的数组引用、四大游标数组（`modes` / `poss` / `rows` / `cols`）对每个节点压栈再弹栈、`dfs_order_direct` 对已无未完成前驱的节点也走完整栈循环；
- `eval_ast` 对 `=A1+1` 的 `ARef` / `ALit` 叶子做两次递归；`eval_formula` 还多套一层 `eval_sum_range`；
- `find_all` 对每个数字格重新 `fmt_num` 分配显示文本；`MEDIAN` 对复制列（全等）还跑两遍 quickselect；`trace_csv` 先造 512 个三元组再排序；
- 仓库里有 4 个字节完全相同的重复文件（`docs/demo.gif` / `web/demo.gif`、`docs/screenshot-grid.png` / `web/grid.png`、`web/LICENSE`、`web/NOTICE`），而且截图/GIF 脚本只写 `docs/`，线上 `web/` 图不会刷新；README 还写着旧的「37 条」。

这一版：

- 删除 4 个重复文件（约 1.2 MB）：图片与许可证只保留 `web/` 下页面真正引用的那一份（`web/demo.gif`、`web/grid.png`、`web/LICENSE.txt`、`web/NOTICE.txt`）；`scripts/shots.py`、`scripts/make-demo-gif.mjs`/`.py` 改为直接写 `web/`，`scripts/build-web.mjs` 只复制 `.txt`，`scripts/check-bundles.mjs` 同步校验；README「37 条」改为「46 条」。
- sweep / DFS：`collect_affected`、`dfs_order_direct`、`dfs_order`、`any_range_precedent_changed`、`sweep` 缓存数组引用；`dfs_order_direct` 对已 finished 前驱的节点直接完成不压栈；值变化的节点把直接依赖者的 `seen` 低两位标 3，sweep 用 O(1) 标志判断直连输入变化，矩形依赖仍由列水位回答；宽 sweep 只在 >16 节点时预留 trace/changed 容量；`clear_deps` / `remove_range_slot` / `alloc_range_slot` 缓存槽位数组。
- 求值 / 搜索 / 导出：`eval_ast` 的 `ABinary` 内联 `ARef` / `ALit` 叶子；`eval_formula` 吸收 `eval_sum_range` 并删除该包装；`MEDIAN` 全等非 NaN 直接返回；`find_all` 记住最近数字的显示文本；`trace_csv` 只对未排序 trace 排序并改用 `Int32` 下标数组；`stoppers_with` 去掉 `why` 副本并只预留真正用到的边/队列；整表重算的 `report` 跳过 stops 数组。
- 被实测否决的改法：把四处重复的数值判据比较抽成 `#inline fn crit_num_match` 后，`SUMIF` 4.7 → 7.8 µs（165%）、`COUNTIF` 7.4 → 11.9 µs（160%）、`SUMIFS` 9.7 → 14.0 µs（144%）、`COUNTIFS` 6.6 → 10.9 µs（165%），已整段回退；`CONCAT` 预算容量的额外遍历也慢约 5%，回退。

| 基准（本机 `bench-gate --base 64a374c --rounds 2` 同轮最好值） | 0.3.45 | 0.3.46 | 比值 |
|---|---:|---:|---:|
| `find 1000 formula cells on a 400 x 250 sheet` | 79.0 µs | **47.1 µs** | **60%** |
| `evaluate a 200-cell chain directly (no sweep)` | 5.15 µs | **3.85 µs** | **75%** |
| `full recalculation of a 200-cell chain` | 16.65 µs | **13.20 µs** | **79%** |
| `edit one input with 5000 consumers` | 516.8 µs | **432.6 µs** | **84%** |
| `edit one input with 5000 consumers, untraced` | 552.0 µs | **416.4 µs** | **75%** |
| `change a literal cell under MEDIAN over A1:A1000` | 13.23 µs | **12.10 µs** | **91%** |
| `propagate along a 200-cell chain` | 25.81 µs | **21.66 µs** | **84%** |
| `write the same literal value on a 400 x 250 sheet` | 131.3 ns | **129.4 ns** | **99%** |
| `full recalculation of 2000 formulas` | 292.95 µs | 295.78 µs | 101% |
| `export a 512-row trace_csv` | 187.61 µs | **181.62 µs** | **97%** |
| `open ÷ allocate 100000 Int32`（门禁 ≤ 1.0） | 0.026 | **0.025** | 通过 |

- 其余相对门禁基准均 ≤ 103%（`install 2000 rectangle formulas` 103%、`ranges overlapping A1:A10` 103%、`rewrite the only rectangle on 100k` 103%），`GATE: ok`。
- 验证：127 测试（wasm-gc + js）、`--include-skipped` 128/128、`bench.mjs --check` 五组计数、70 项冒烟；`ui.mjs` 由 782,347 B 到 783,675 B（gzip 96,383 → 96,774 B，文档 764 → 765 KB / 94 → 95 KB），`cutoff.mjs` 557,695 B（gzip 63,546 B）；source hash 见 `web/vendor`。

## 0.3.45：协议全量直写、零分配搜索与小表稠密 trace 索引

0.3.43 把 `report` / `cells` / `demo` / `bulk` 改成了单 `StringBuilder` 直写，但 `why` / `cause` / `explain` / `cycle` / `prov` / `names` / `trace` / `new` / `get` / `ping` 还在套 `jobj` / `jpair` / `jstr` 拼数组和中间串；`find_all` 对每个非空格与显示值复制一份 `map_case` 小写串再 `contains`；`trace_csv` / `why` 在 512 行的小表上每次都要新建 `Map[Int32, ...]`，表只有约 1k 格时哈希比稠密数组贵。

这一版：

- 所有协议响应直接写入一个 `StringBuilder`；`write_json_string` 扫描到需转义字符才切片，连续段用 `write_substring`（`trace` 的 15 KB CSV 不再逐字符 `write_char`，换行转义补了断言）。删掉因此不再有调用方的 `jobj` / `jpair` / `jarr` / `jstr` / `jint` / `jbool` / `jquote`，并删掉与 `csv_field` 逐字重复的 `slice_field`；`without` 改为原地压缩 `remove_from`；四处过时注释（`ranges_of` / `push_trace` / `aggregate` / tombstone 基准）一并改正。
- `find_all` 用 `contains_ci` 做逐 UTF-16 码元的 ASCII 折叠匹配，不再为每个候选分配小写串；新增基准 `find 1000 formula cells on a 400 x 250 sheet`（场景 39 → 40）。
- `stoppers_with` / `trace_edges` / `cutoff_reason` 在 `sheet.n <= 8192 && sheet.n <= trace 长度 × 8` 时用稠密 `Array` 做 trace 下标/why 查询（上限约 32 KB），大表仍回退 `Map`；`stoppers_with` 内部按 `changed_cells` 长度在线性查与 Map 间切换，`write_report_json` 整表重算不再白建 changed Map。

| 基准（本机交替探针，两次取最好） | 0.3.44 | 0.3.45 | 比值 |
|---|---:|---:|---:|
| `find 1000 formula cells on a 400 x 250 sheet`（新增） | 107.6 µs | **51.7 µs** | **48%** |
| `export a 512-row trace_csv` | 157.0 µs | **122.8 µs** | **78%** |
| `full recalculation of 2000 formulas`（未改动对照） | 196.1 µs | 197.6 µs | 101% |

JS 协议探针（Node 24 直接调 `web/vendor/cutoff.mjs`，200 次单格 / 50 次 trace）：`trace` raw **1.01 → 0.73 ms**、`why` B41 raw **62 → 19 µs**；`scripts/probe-json.mjs` 的 `trace`（含 `JSON.parse`）基线 1.07–1.37 ms → 0.83–0.97 ms。`ui.mjs` 由 787,208 B 缩到 782,347 B（gzip 96,877 → 96,383 B，文档四舍五入 769 → 764 KB / 95 → 94 KB）。

- 验证：127 测试（wasm-gc + js）、`--include-skipped` 128/128、`bench.mjs --check` 五组计数、70 项冒烟；`scripts/bench-gate.mjs --base c0dd328 --rounds 2` `GATE: ok`（最大 104%，`export a 512-row trace_csv` 80% 与新基准 `find 1000 formula cells` 44–53 µs；open/alloc ratio 0.026 ≤ 1.0）。

## 0.3.50：open + 末行首次编辑门禁

0.3.44 把 `open a 400 x 250 sheet` 降到 4–7 µs 之后，机器无关门禁 `open ÷ allocate 100000 Int32 ≤ 1.0` 实测只有 0.025（约 40× 冗余），抓不到真正的退化。0.3.50 新增第 41 个基准 `open and first edit the last row of a 400 x 250 sheet`，把开表与高行首次编辑放进同一个样本：本机 wasm-gc 实测 open 4.55 µs、`allocate 100000 Int32` 192.48 µs、open+末行首次编辑 2.24 ms，比值 11.6；`scripts/bench-gate.mjs` 的机器无关门禁改成 `open+first-edit/alloc ≤ 20`（仍用一次 `Array::make(100000, 0)` 抵消机器速度；其余基准继续走同机同轮 15% 回归对比）。文档里的测试数同步为 `moon test` 默认 130 条（`--include-skipped` 多跑 nightly 的 50,000 序列收敛测试，共 131）。
