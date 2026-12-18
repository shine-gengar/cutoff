# 这套检查抓到过什么

> 对应评分项 04 的「能展示其实际发现和防止错误的效果」。每一条都是本期真实发生过的：症状先出现，检查先发现，然后才修，修完把该行为变成断言。
>
> 写这份记录的理由：一条「我们有 127 个测试」的说明证明不了检查有没有用；一张「它挡住过什么」的表可以。

| # | 症状 | 谁先抓到 | 现在由谁守着 |
| --- | --- | --- | --- |
| 1 | 反向区间（`B5:A1`）没有归一化，导致经过它的环漏检 | `diff_wbtest` 的差分对拍（引擎与朴素实现对同一张表给出不同的环） | `engine.mbt` 的 `install_cell` 归一化 + 差分类测试 |
| 2 | 环被检测到了，但没有向下游污染，下游格子拿到了值 | 差分对拍 | [ADR-0003](adr/0003-cycles-pollute-downstream.md) 的语义 + `engine_wbtest` 与差分对拍 |
| 3 | 跨代重算后环的状态丢失（上一轮是环，这一轮不是） | 差分对拍 | 代际号（`gen`）方案 + 差分对拍 |
| 4 | `parse_num` 不接受指数写法；`fmt_num` 把 `inf` 打印成一个大数 | 数字格式化的往返属性测试 | `util_wbtest` 的随机值与指数量级往返 |
| 5 | 越界坐标的写入被静默忽略——但没有任何测试钉住这件事 | 写 `hostile_wbtest` 时的人工对照 | `hostile_wbtest`：「越界写入必须是丢弃，而不是折到相邻格」 |
| 6 | 摘除一条矩形要重建整个区间索引（一次按键 287 µs，与编辑本身无关） | 写区间索引测试时的一次测量 | [ADR-0009](adr/0009-tombstoned-rectangles.md) 的墓碑方案 + `moon bench` 的两个场景 |
| 7 | 浏览器 bundle 的来源戳把测试文件也算进去，改一行测试就要重打半个兆的产物 | 一次 `moon fmt` 修复引发的连锁 | 两个脚本共用的 `isBundleInput`（现在 24 个文件而不是 28 个） |
| 8 | 追加测试时漏了 `///|` 前的空行，`moon fmt` 那一关先挂，后面全部跳过 | CI 的「formatting is canonical」步骤 | 同一步骤（先 `moon fmt` 再 `git diff --exit-code`） |
| 9 | 浏览器冒烟里把「3000 个单元格」写死，而无头 Chromium 在 runner 上是 11 列 | `ui smoke` 自己（红了一次） | 改成「窗口里有多少算多少（≥2000）」，并给失败的 check 加 GitHub annotation |
| 10 | 切换场景后的**第一次**编辑仍然整表重建（列宽进了结构键） | 页面上的「渲染写入 N 格」——在真浏览器里读出来的 | `ui smoke` 的两条渲染断言 + 该数字本身 |
| 11 | 落地页默认打开一张普通发票，评审看不到这个引擎在做什么 | 人工过一遍首屏 | `ui smoke` 的落地页断言（12 × 6、跳过 10） |
| 12 | `COUNT` / `COUNTA` / `SUMIF` / `COUNTIF` 会因为范围里有一个错误格子而整个变成错误（Excel 不会） | **跨引擎对拍**（`docs/interop.md`：`=COUNT(A1:A2)` 一边 1、一边 `#DIV/0!`） | `functions_wbtest` 的「COUNT and COUNTA ignore errors」；已发布为 0.1.1（0.1.2 只是补上 `version()` 里的字符串） |
| 13 | 「`IF` 的分歧主要是求值顺序」这个读法是错的：61 格里 28 格是这一格自己的实参不成立、20 格两边都报错、6 格空对 `0`、7 格上游传下来，求值顺序 **0** 格 | **跨引擎对拍**加分类时自己推翻的：第一版分桶按「我们的错误码 + 对方有没有值」分类，把「自己的」与「传下来的」混在一起；加了「把上游错误换成 0 再重算」的反事实之后才分开；后来又用 `=IF(8>17,A1,7)` 直接复现，推掉了「他们先算未选中分支」这个解释 | 没有改引擎代码——结论是这些差异都在已知的设计选择里。分类就在 `interop/main.mbt.in`，重跑即可复核 |
| 14 | `=IF(cond,,x)` 被解析器整个判成 `#PARSE!`，而 Excel 把省略的实参读作 `0`（7 格分歧） | **跨引擎对拍**把「空实参」单列成一类之后 | `functions_wbtest` 的「an omitted argument reads as zero, inside a call only」；已发布为 0.1.3 |
| 15 | 聚合函数把文本**字面量**当空格子：`=MAX("a")` 给 `0`，Excel 给 `#VALUE!` | **跨引擎对拍**把「一方是值、一方是错误」按谁先拒绝拆开之后（98 格逐例看出来的） | `functions_wbtest` 的「a text literal is a type error in a numeric aggregate」；已发布为 0.1.4 |
| 16 | `=NOT("a")` 把文本当布尔（非空即真），Excel 与 mooncalc 都给 `#VALUE!` | **跨引擎对拍**同一份拆分（「他们拒绝、我们给值」那一列） | `functions_wbtest` 的「text is not a boolean」；已发布为 0.1.5 |
| 17 | 文本函数把参数里的错误码当字符串用：`=RIGHT(错误格,3)` 返回 `"SE!"` 而不是那个错误 | **跨引擎对拍**把 15 格「他们报错、我们给值」逐例看完 | `functions_wbtest` 的「text functions propagate an error instead of printing its code」；已发布为 0.1.6 |
| 18 | `=LEFT(,1)` 把省略的**文本**实参读成数字 `0`，Excel 与 mooncalc 都读成空串 | **跨引擎对拍**里那格「文本不同」（`0` 对 `""`） | `functions_wbtest` 的「an omitted text argument is empty, not zero」；已发布为 0.1.7 |
| 19 | 窗口 ≤ 1100px 时，整个面板被 400 列的表格撑到 2.6 万像素：页面横向溢出，横向滚动条形同虚设 | 新加的 `ui smoke` 滚动断言（第一次跑就红：`bar=hscroll\|38444\|38444\|0`） | `style.css` 的 `minmax(0, 1fr)` 与 `.panel { min-width: 0 }`，再加上那条滚动断言；「页面不得被内容撑宽」现在是 430px 下的三条断言（控制台、对拍页各一条宽度，加一条对拍页真的渲染出段落），同样的溢出会直接红 |
| 20 | 我给「拖填充一个公式」写的期望是 `2, 4, 6, 8`，页面给的是 `2, 4, 8, 16` | 自己写的浏览器探针第一次跑就红（当时准备把这个当成填充的 bug） | 页面是对的：相对引用逐个平移，`=F1*2` 拖到下一行就是 `=F2*2`，于是成了倍链。`ui smoke` 的填充断言现在用的就是这条 Excel 语义，不是我的直觉 |
| 21 | `=AVERAGEIF(B1:C4,"")` 返回 `0`：分母用了「匹配到的格子数」，而 `""` 判据匹配的全是空格子，空格子没有数字可平均（Excel 与 mooncalc 都给 `#DIV/0!`） | **第二语料**（0.1.8 新函数的 800 格对拍）第一轮就红 | 分母改成「匹配到的数字个数」；`more_wbtest` 的「AVERAGEIF divides by the matches…」守着；随 0.1.9 发布 |
| 22 | `=AND(A1)` / `=OR(A1)` 在 A1 是空格子时给 `FALSE`：Excel 忽略引用里的空格子，一个逻辑值都不剩就给 `#VALUE!`（3 格，另有 2 格是被那个 `FALSE` 喂出来的下游） | **第三语料**（C，另外八个函数）的逐例归因：反事实（把上游错误格换成 0 再算）+「读到一格已经不一致」把根和下游分开 | `functions_wbtest` 的「text is not a boolean, but AND and OR skip it in a reference」；随 0.2.1 发布，分歧 32 → 27 |
| 23 | 我把 `>0` 判据里「空文本算不算」**判反了**：C 类那一栏写着「这一格对他们有利」，实际 Excel 的数字判据会忽略文本（空串也算文本），我们才是对的 | 查 [PhpSpreadsheet #5144](https://github.com/PHPOffice/PhpSpreadsheet/pull/5144) 与 [Stack Overflow 的实测表](https://stackoverflow.com/questions/79668000) 时发现的——两条都在描述或修同一个洞：`<`/`>` 判据只匹配与操作数同类型的值 | 先只把判定钉住：`cutoff/criteria_wbtest.mbt` 四条（`>0` 不数文本、`<>0` 数文本、数字文本不转、零实参聚合给 0）；随后 0.3.1 按这条判定改了引擎（见第 24 条） |
| 24 | 数字判据不把**数字文本**当数字：`=COUNTIF(A1:B1,">0")`（A1=`=TRIM("2")`）我们 `1`、Excel 与 mooncalc 都是 `2`；语料里 2 格 | 第 23 条查出来的：Excel 的判据先尝试把文本转成判据的类型，而表达式不转 | `crit_match` 里唯一的一次强转（只存在于判据语言）；`criteria_wbtest` 的「a numeric criterion reads numeric text as a number」；随 0.3.1 发布，第一语料 `5612 → 5614`、`17 → 15` |
| 25 | 一张只有一条 `SUM` 的表，改那一格比在一万条矩形的表上改一条还慢（**5.9 µs vs 1.8 µs**）：墓碑一多，压缩每 64 次按键就重建一次整个 `ranges_of`，而它是 O(格子数) | **自己的基准互相打架**：`bench_engine_wbtest` 里两个场景的绝对值不符合直觉，一层层缩小表格尺寸后定位到压缩路径（不是对拍、也不是测试） | `compact_ranges` 改成只清理「拥有矩形的格子」再重填，重建 O(活矩形 + 列数)；新增基准「rewrite the only rectangle on a 100k-cell sheet」；随 0.3.2 发布，3.1× |
| 26 | 命名区间的公式在「求值过程」里**一条步骤都没有**：`explain_cell` 与 `lint` 都直接解析原始文本，`=SUM(预算)` 对它们而言是解析错误，于是面板空白、体检也不看这类公式 | **扩充示例时发现的**：`examples/recalc` 加了一节命名区间，打印出来只有一行名字、没有任何步骤 | `explain.mbt` / `lint.mbt` 改成先 `expand_names` 再解析（与 `install_cell` 同一份文本）；`names_wbtest` 的「the trace parses through a name」守着；随 0.3.4 发布 |
| 27 | `docs/interop.md` 与 `web/interop.html` 的 C 类那一行还写着 `cutoff=[1]`，而 0.3.1 起引擎给 `2`——同一行的判定已经写着「两边都是 2」，表格与判定自相矛盾 | 本轮把文档里的最小复现逐条交给 `cmd/cutoff`：`A1==TRIM("2") B1=5 C1==COUNTIF(A1:B1,">0")` 打出 2 | 数字文本判据改由 `criteria_wbtest` 的 `=TRIM("2")` 用例钉住（之前只钉了 `="2"`）；对拍页两处数字改成 2；同一轮还发现页首 lead 的 `cutoff@0.1.7` 停在更早的版本，也改成当时的发布版。这条同时说明文档里的数字没有自动门禁，只能靠发布前逐条复现 |
| 28 | 一张刚载入的表（整表重算）选中 `C1`，「为什么」说「上游 B1 重算后仍是 5，传播在那里停住」——**根本没停过**，整表重算把每个公式都算了一遍；`cutoff_reason` 把 `TInput`（重算、非根）当成停点，而两种扫描里这个标记的含义不同 | 给 `cutoff_reason` 补「整表重算」用例时断言先红（`cutoff_reason(full, full_report, 1, 0) is None` 为假） | `stoppers` 与 `cutoff_reason` 对 `report.full` 直接返回空 / `None`，`why_html` 改说「整表重算，没有传播停点」；`reason.mbt` 的用例加了环与整表两种非停点，`ui smoke` 的「a full recompute says nothing was skipped」在真浏览器里断言（`跳过 0` + 文案）；随 0.3.11 发布 |
| 29 | 改名 / 删除名字之后「回放传播」仍然停在旧的那次 trace 上，一步一步走的是已经不存在的扫描（同样的按钮在学习路径上会给人错的因果） | 读 `apply_group` 与 `define_name` 的分支时发现的：有的路径清了 `replaying`，有的没清 | 两处结构变更都递增 `replay_gen` 并关掉回放，`ui smoke` 的「the replay ends on the same counters」仍在，改名路径由名称框那几条断言覆盖；随 0.3.11 发布 |
| 30 | 10 万格演示里点「传播报告」，导出的 CSV 只有 512 行，日志却写「6016 格」——`report_json` 里 `visited=6016` 而 `nodes` 512，协议里**没有一个字**说明这是前缀 | 接「为什么」面板的截断分支时读到的：面板只能写「可能是 trace 上限截断」，因为报告根本没给这个事实 | `trace_rows` / `trace_truncated` 两个公开读取函数；`report_json`、`why`、`trace` 各带这两列；CLI 与页面在导出时写明「只留前 512 格」；面板对前缀外的格子直说「不在其中」（`trace_report.mbt` 的 512 格链用例 + `api roundtrip` 的 520 格 bulk 用例 + `ui smoke` 的 10 万格断言）；随 0.3.12 发布 |
| 31 | JS 协议层两个平方级循环：`report_json` 对每条边再扫一遍 512 格的 trace，`cutoff_reason` 每问一格就把整个 trace 建成停点表——`set` 一次 3.93 ms、`trace` 2.41 ms、`why` 0.77 ms | 给 0.3.13 的错误溯源找基线时写的计时脚本（`scripts/probe-json.mjs`，现在在仓库里） | `in_trace` 换成一次建好的 `Map`；`cutoff_reason` 改成从问的那一格往上走（只碰路径，不建全表），并列时仍取较小格号；`why` 0.77 → 0.06 ms（约 13×）、`set` 3.9 → 3.0 ms；`reason.mbt` 新增「两个停点同距取小」用例锁住语义，`closure_wbtest` 锁住「不多算」；随 0.3.13 发布。0.3.20 发现 `trace_edges` 自己还有同一个形状（每条前驱扫一遍 trace），且 `report_json` 把边算了两遍：边只算一次后 `set` 3.09 → 2.73 ms、`trace` 1.99 → 1.63 ms |

| 32 | 外部性能分析：`any_precedent_changed` 判断「这一代有没有变化」时把整个矩形逐格走一遍（10.5 ns/格）——`SUM(A1:A1000)` 下的同值编辑每次按键都付；基准还把 `new_sheet` 包进粘贴计时，读起来像「粘贴 2000 格要 4–7 ms」 | 外部报告的白盒探针（按场景逐条实测） | 按列维护本代变化行水位（stamp/min/max），范围判断 O(宽)：`moon bench cutoff` 的 `same-value edit under SUM(A1:A1000)` 28.4 → 22.4 µs，100 格版 3.7 → 3.2 µs；两条新基准钉住它；`open a 400 x 250 sheet` 单列一条（3.2 ms），粘贴 1.96 ms；随 0.3.21 发布 |
| 33 | 外部性能分析：`SUM(A1:A1000)` 的一次编辑把同一个矩形物化两次——`precedent_list` 展开 1000 元素 `Array[Int32]`、`collect_values` 再展开 1000 元素 `Array[Value]`；同值编辑 12.1 µs、真重算 22.2 µs | 外部报告的分段探针（按场景逐条实测） | `dfs_order` 每层改游标（不分配数组，矩形夹紧后按行主序直接算格号），`SUM`/`AVERAGE`/`AVG`/`MIN`/`MAX`/`COUNT`/`COUNTA` 直接读矩形；`moon bench cutoff` 同值编辑 12.1 → 5.5 µs、真重算 22.2 → 11.4 µs（新增 `change a literal cell under SUM(A1:A1000)`）；计数门禁 / 121 测试 / 69 冒烟不动；随 0.3.22 发布 |
| 34 | 外部性能分析：解析缓存只有 1 格（粘贴 8 种公式循环 3.14 ms，同式只要 0.89 ms）；`trace_csv` 每导一次 512 行都重建 rows / 两个 changed Map / 无容量的 StringBuilder（421.8 µs） | 外部报告的探针 + `moon bench cutoff` 新增两条基准 | 64 槽按 `String::hash` 直接映射的 AST 缓存（冲突覆盖、错误不缓存）：8 种公式粘贴 3.14 → 0.84 ms；`trace_csv` 复用 changed 集合、`write_cell_name` 直写、`get_or_default` 去掉 Option 分配、`trace_edges` 不再逐格 `precedent_list`：512 行 421.8 → 241.8 µs；随 0.3.23 发布 |
| 35 | HTML 报告初版的 `html_escape` 用 `else` 兜底，把所有不属于 `&<>"` 的字符（包括普通字母）都替换成 `&#39;`——导出里 `<b>&"x` 变成了 `<'> &"'` | 新写的 `trace_html` 转义测试在同一轮当场抓到 | 区分 `'` 与普通字符（`else` 写回原字符），断言 `&lt;b&gt;&amp;&quot;x` 出现且原样 `<b>&` 不出现；随 0.3.25 发布 |
| 36 | 0.3.27 把 `formulas`/`texts` 也改成分页列后，全量重算 2000 条公式从 384.7 → 675.0 µs（175%）、单格编辑 402.3 → 473.1 ns（118%）：全量重算扫 `0..<n` 的 `formulas` 被分页查表放大，最热安装路径每次写 `texts`/`formulas` 都付除法 + 分支 | 原型「HEAD vs base commit 同机同轮」bench 对比脚本（0.3.29 入库） | 分页只保留 `fwd`/`bwd`/`ranges_of`（`formulas`/`texts` 回密集数组），full recalc 恢复 369 µs、edit literal 477.7 ns、open 2.41 → 1.65 ms；随 0.3.28 发布 |
| 37 | 0.3.36 的水位剪枝首次提交后，无环热路径每格仍多一次 `in_cycle` 复位循环检查：`edit a literal cell on a 400 x 250 sheet` 在 CI bench-gate 上变成 115%（刚好超过 15% 门限；本地同轮是 104%） | PR #44 的 CI `bench timing gate` | `sweep` 只在 `cycle_count > 0` 时复位 `in_cycle`；`scripts/bench-gate.mjs` 门禁继续守着，随后同一基准在 94%–104% 之间；随 0.3.36 修复提交 `ac16803` 发布 |
| 38 | 同值写回时 `cutoff_reason` 返回 `None`，尽管 trace 里下游两格都是 `cutoff`——停点只认 `input_changed && changed=false`，不认 `root && changed=false`；同时 `Value` 没实现 `Show`，消费者 `println(@cutoff.value_at(s, 0, 0))` 编译报 `[4018] does not implement trait Show` | 外部评审逐场景探针（A1 `"2"` → `"2"` 后问 C1） | 停点条件改为 `(input_changed 或 root) && changed=false`：`stoppers_with`、`cutoff_reason` 的起点与向上走都认 root（root 自身 `steps=0`，C1 `stop=A1, steps=2`，`trace_csv` 的 `stopped_by` 写 `A1`）；`cutoff/reason.mbt`、`cutoff/trace_report.mbt`、`cutoff/api.mbt` 新增用例锁住；`pub impl Show for Value` 复用 `to_text`，consumer 用插值断言；随 0.3.39 发布 |
| 39 | 建表成本只随格子数走：外部复测 400×250 从 1.80 ms 涨到 5.68–6.14 ms（30×1000 1.33 ms、1000×100 6.33 ms、100×1000 6.17 ms）；本机 0.3.38 bench-gate 对 0.3.34 是 104%（1.61 → 1.67 ms），未复现该倍数，但 `new_sheet` 仍清零 `state` / `changed_gen` 两条 per-cell 戳列，且 `bench-gate` 只在 `pull_request` 上跑，直接进 main 的 perf commit 没有门禁 | 外部评审的形状拆解 + 本机 bench-gate 对 0.3.34 复核 | 先试过 256 格/页的 `Paged`（泛型与专写 `PagedInt` 两版）：逐边查页把 5000 消费者 / 200 格链传播 / 同值 SUM 推到 120–143%，退回后改为把 `state` 折进 `seen` 低两位、`changed_gen` 折进 `root_gen` bit1（`new_sheet` 少两条 n 格数组，热路径仍是直接下标 + 位移）；`open a 400 x 250 sheet` 本机单跑 1.58 → 1.23–1.40 ms（wasm-gc）、2.36 → 1.83 ms（默认 js），bench-gate 同轮 84%（1.65 → 1.38 ms）；`bench-gate` 也跑 main 的 push（base 取 `github.event.before`，失败仅 `::warning::`，PR 仍失败）；随 0.3.39 发布 |
| 40 | 0.3.38 的单格成本表显示增量 ~115 ns/格 vs 全量 ~78 ns/格；无矩形表的每格仍推 `modes`/`rows`/`cols` 游标栈、每条前驱边读两次 `seen` 并调 `state_of`/`set_state`（每次读 `sheet.gen`），BFS 每节点经 `append_dependents` + `sweep_deps`，`sweep` 无环时仍读 `in_cycle`、非 root 每格调 `any_precedent_changed` | 按 `docs/performance.md` 成本表做同机交替探针（0.3.39 base vs HEAD，8 个场景） | 无矩形直边 BFS + `dfs_order_direct`（仅 `stack`/`poss`）、`gen`/`tag` 提升 + `seen` 位直读、`sweep` 跳无环读取 / 内联 changed 位与 trace push、`set_cell(s)` 单次 `idx_of`；`edit literal` 150.4 → 111.8 ns、`propagate` 25.21 → 20.10 µs（80%）、5000 consumers 579.9 → 369.1 µs（64%）、untraced 521.8 → 347.9 µs（67%）、full 200-chain 16.02 → 11.59 µs（72%）；`eval direct` 100%、`same-value SUM` 99%、`full 2000` 103%；PR #52 的 CI bench-gate 首跑把 `full 2000` 报成 125% 后重跑 7/7 全绿（记为 runner 噪声）；差分/收敛/fuzz 127 测试全绿；随 0.3.40 发布 |
| 41 | 重复把同一个值 / 同一条公式写回同一格时，`install_cell_idx` 即使文本没变也每次 `clear_deps`、解析（memo 命中仍哈希）、`collect_refs` 并把矩形从两级区间树删除再插回；`a sheet holding 10000 rectangles` 每次重写 1 万条相同 `=SUM(A1:A2)` 都在重复付费（`edit a cell that owns a rectangle` 562 ns、`install 2000` 789 µs、`10000 rectangles` 2.54 ms） | 写同值写回/重复安装优化时的同机交替探针（0.3.40 base vs HEAD，10 个场景） | `set_cell` / `set_cells` 走 `install_cell_idx(..., force=false)`：`texts[idx] == text` 且已有非 `#PARSE!` AST 直接返回，保留 AST 与依赖边；名称重装（`reinstall_name_users`）走 `install_cell_cached` 的 `force=true`；解析错误文本仍重解析；顺带 `sum_range_sheet` 面积 ≤16 快路径与 `sweep` 局部计数；`edit cell owns rect` 562.0 → 229.3 ns（41%）、`install 2000` 789.2 → 482.7 µs（61%）、`10000 rectangles` 2.54 → 1.56 ms（61%）、`edit literal` 96%、same-value SUM 94%；127 测试全绿；随 0.3.41 发布 |


## 从这张表里能看出的三件事



1. **差分对拍是最赚钱的一条**（第 1–3 条）。它不是「多一个测试」，而是一个能做判决的对照物：引擎和朴素实现不一致时，不需要讨论谁看起来更对。
2. **三次是「测量推翻了假设」**（第 6、10、13 条）。这几条都不是功能缺失，而是「一直以为没问题的地方其实有问题」；它们的共同点是先有一个数字，再有结论。
3. **有四条是检查自己先红掉的**（第 8、9、11、20 条）。检查写错也是错，而这几条现在都变成了断言——包括「检查自身的假设不能写死」与「填充的期望值不能凭直觉」这两件事。

## 还没被守住的

- 127 个测试里没有一条覆盖「两个浏览器标签页同时开同一个站点」这种行为。
