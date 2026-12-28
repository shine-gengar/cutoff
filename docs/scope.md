# 本期范围与未完成事项

> 对应验收标准里的「工作有效：本期完成的实质新增工作」，以及评分项 01 的「范围变化和未完成事项交代清楚」。本期窗口：2026-11-28 起，持续到提交日（提交记录可追踪）。
>
> 这份文件的作用是替评审回答三个问题：**这一期到底加了什么**、**中途改了什么主意**、**哪些事明确不做以及为什么**。

## 一、本期做了什么

按「内核 / 可验证性 / 分发与文档」三层，每一项都指向仓库里能核对的东西。

| 项 | 证据 | 一句话 |
| --- | --- | --- |
| 区间依赖作为一等节点 | `cutoff/range_index.mbt`、[ADR-0001](adr/0001-range-dependencies-as-rectangles.md) | `SUM(A1:A1000)` 是一条矩形 + 两个方向的反向索引 |
| 摘除矩形按格子计费 | [ADR-0012](adr/0012-2d-interval-tree-and-direct-deletion.md) | 0.3.2 墓碑 + 压缩把 287 µs 降到 8.3 µs；0.3.32 改为直接删除 + 槽位复用，去掉墓碑/压缩 |
| early cutoff + 逐格 reason | `cutoff/engine.mbt` 的 `TraceWhy`、页面传播子图 | 报告 `visited / recomputed / skipped / changed`，每格带 why |
| 公式语言 44 个函数 | `cutoff/functions.mbt`、`criteria.mbt`、`functions_wbtest.mbt`、`more_wbtest.mbt` | 从 26 个加到 42 个：SUMIFS/COUNTIFS/AVERAGEIF、ISERROR/ISBLANK/ISNUMBER/ISTEXT、MEDIAN、ROUNDUP/ROUNDDOWN/TRUNC、POWER、CHOOSE/FIND/SUBSTITUTE/SQRT，每一个都进对拍语料；0.3.48 再加 `INDEX` / `MATCH` 与第 8 类错误 `#N/A`（MATCH 的未找到） |
| CSV 的 BOM 与裸 CR | `cutoff/csv.mbt`、`csv_wbtest.mbt` | Excel 导出的文件与老 Mac 换行不再被静默吃掉 |
| 与朴素实现逐格对拍 | `cutoff/oracle.mbt`、`diff_wbtest.mbt` | 语料现在也会生成 SUMIF 与 LEFT，覆盖新函数的依赖边 |
| `moon bench` 41 个场景 | `cutoff/bench_engine_wbtest.mbt` | 不需要 Node 就能复现性能数字，CI 每次跑 |
| 增量渲染 | `webui/view.mbt`、`scripts/ui-smoke.mjs` | 10 万格改一格只写 1 个节点（之前 3000 个） |
| 粘贴与拖拽填充 | `webui/input.mbt` 的 `paste_block` / `fill_to`、`cutoff/refs.mbt` 的 `shift_formula` | 一块粘贴或一次填充 = 一次扫描、一条撤销记录；公式的相对引用随位移平移 |
| 公式求值过程 | `cutoff/explain.mbt`、`webui/panels.mbt` 的 `steps_html` | 一个公式拆成子表达式 + 每个的值；区间写「（区间）」而不是给它编一个值 |
| 依赖切片（`--slice`） | `cutoff/slice.mbt`、`cmd/cutoff`、工具栏「依赖切片」按钮 | 把一格的依赖闭包导成排序的 `cell,text` CSV：一个能拿去复核的子工作簿，而不是整张表 |
| 静态体检（`--lint`） | `cutoff/lint.mbt` | 四条带规则标签的静态规则：`fill-break`（默认 block 模式要求上方 ≥2 行同形）、`off-sheet`、`name-shadow`、`name-unused`；`--lint-mode=pair` 可切回旧相邻行比较，`--ignore=RULE` 可忽略规则 |
| 传播报告 | `cutoff/trace_report.mbt`、页面的「传播报告」按钮 | 一次重算的逐格原因导出成 CSV：触发 / 输入变化 / 跳过 / 环，以及值有没有变 |
| 落地页即演示 | `webui/boot.mbt` 的 `boot` | 首次访问直接落在「重算 2 / 跳过 10」上 |
| 发布到 mooncakes | `docs/publishing.md` | `moon add shine-gengar/cutoff`，发布后用全新目录验证过 |
| 相邻工作地图 | [comparison.md](comparison.md) | 12 个项目，重叠与差距写在最前面 |
| 跨引擎对拍的独立页面 | `web/interop.html`，线上 <https://shine-gengar.github.io/cutoff/interop.html> | 评审不必读 Markdown：同一份报告、同一套配色，点开就是 |
| 12 条决策记录 | `docs/adr/` | 每条都写了代价与验证方式 |

## 二、范围怎么变的（三次改主意，都是被数据推着改的）

1. **原计划只做引擎 + 一个静态页面。** 量了一次编辑的渲染成本才发现，10 万格场景每次按键要重建 3000 个 `<td>`——比引擎本身重两个数量级。于是做了增量 patch，并把「渲染写入 N 格」变成页面上的一个可核对数字。
2. **原计划把区间索引当成「建好就不再动」。** 写「摘掉一条矩形」的测试时才发现成本是 O(整张表)：改一个 `=SUM(...)` 的格子要 287 µs，而改一个普通格子只要 0.7 µs。于是有了墓碑方案、ADR-0009，以及 `moon bench` 里那两个场景（0.3.32 进一步改为直接删除 + 槽位复用，ADR-0012）。
3. **原计划测试只覆盖引擎。** 浏览器冒烟两次挡住的是渲染层的回归（一次是把「3000 格」写死，一次是首次编辑仍然整表重建）。所以「渲染写入」现在是冒烟测试的一条断言，不是一句说明。

这三次都不是「加功能」，是**测量推翻了假设**。

## 三、明确没做的（以及为什么）

| 没做 | 为什么 | 什么情况下值得做 |
| --- | --- | --- |
| xlsx 读写（内核） | 引擎本身不做 xlsx I/O；xlsx 体检在独立包 `shine-gengar/xlsx-check`（`tools/xlsx-check/`）里：用 `mbtexcel` 读 xlsx 再交给引擎，有纯前端网页 / CLI / GitHub Action，不在发布包依赖图里（`.moonignore` 排除 `tools/`） | 内核不做；独立包负责 |
| Excel 语义完整度（498 函数） | `mooncalc` 在那条路上，44 个函数已经够把「调度」讲清楚 | 不做 |
| bundle minify | 实测 minify 只再省约 10 KB 传输（Pages 已经 gzip，776 KB → 96 KB），代价是引入构建依赖、并丢掉「产物就是编译器输出」这个卖点 | 首屏预算成为约束时 |
| 在 CI 里自动发布 | 需要把 credentials 放进 GitHub Secret，多一条能拿令牌的流水线 | 一年发多次时 |
| 迭代计算（环的数值解） | 本项目的环语义是「向下游污染」，这是与朴素实现对拍能成立的前提；改掉会破坏这条不变量 | 作为可选模式单独加 |
| 移动端布局 | 窄屏会自动减列（最少 4 列），但它不是移动端产品 | 不做 |
| 完整的 Excel 兼容错误码 | 八类错误够表达「值 / 语法 / 引用 / 类型 / 除零 / 环 / #N/A」，再加只会稀释语义 | 不做 |

## 四、仍然薄弱的地方

- **外部使用者是 0。** `moon add` 的下载量目前只有作者自己，没有任何证据表明别人把它用在工作里；有 1 次外部维护者互动（`t-ujiie-g/yxl#142`，维护者明确未采用）与几轮外部评审反馈，记录在 [`docs/adoption.md`](adoption.md)；
- **区间索引是列/行两级区间树**：矩形只存一次、点查询 `direct_dependents` 与矩形交叠查询 `ranges_overlapping` 都走树剪枝、删除直接释放槽位；只覆盖轴对齐矩形查询，任意非轴对齐/几何查询不在公开 API 里（[ADR-0012](adr/0012-2d-interval-tree-and-direct-deletion.md) / [ADR-0008](adr/0008-known-limits-and-where-to-change.md)）；
- **44 个函数按「可对拍」挑的，不是按 Excel 兼容性挑的**：同一个表达式在 cutoff 与 Excel 下可能给出不同的错误码，这是取舍不是疏漏（0.1.8 / 0.2.0 的新增函数另外开了一份 800 格的语料，见 `docs/interop.md`）；
- **首屏字节数没有优化**：`ui.mjs` 约 776 KB（gzip 后 96 KB），没有 minify，理由见上表。

## 五、下一步（按性价比）

上一版这一节列了三条，现在三条都结了。先把这一栏结清，再列真正没做的——把「下一步」当广告位，是这份文件最容易变谎的地方。

| 上一版写的 | 现在 |
| --- | --- |
| 1. 跨实现对拍 | **做完了**：6000 次求值同时交给本引擎与 `buguoshixc/mooncalc@0.5.0`，一致率 93.6%，七条修正直接来自这里（[`docs/interop.md`](interop.md)，CI 的 `interop` job 每次重跑）；给评审的那一份是 `web/interop.html` |
| 2. 验证记录 | **做完了**：47 条，每条写症状 / 谁先抓到 / 现在由谁守着，其中 7 条（12–18）来自上一行那次对拍，第 20 条是「检查自己写错了期望」，第 21 条来自 0.1.8 新函数的第二语料，第 22 条来自第三语料（`AND`/`OR` 里的空格子，随 0.2.1 发布），第 23–24 条是「我把 `>0` 判据里空文本的胜负判反了」以及据此改掉的数字文本判据，第 25 条是「基准自己打架」暴露的压缩路径（随 0.3.2 发布），第 26 条是命名区间在「求值过程」里没有步骤（随 0.3.4 发布），第 27 条是对拍页 C 类那一行停在 0.3.1 之前（本轮逐条重跑最小复现抓到），第 28 条是整表重算被读成传播停点，第 29 条是改名 / 删名后回放没被关掉（两条都随 0.3.11 发布），第 30 条是 trace 上限被静默截断（随 0.3.12 发布），第 32 条是 JS 协议层的两个平方级循环（随 0.3.13 发布），第 33 条是区间被物化两次（随 0.3.22 发布），第 34 条是解析缓存与 trace_csv（随 0.3.23 发布），第 35 条是 HTML 报告转义（随 0.3.25 发布），第 36 条是分页范围过大导致的性能回归（随 0.3.28 发布），第 37 条是 0.3.36 的矩形水位剪枝在 CI bench-gate 上把 `edit a literal cell on a 400 x 250 sheet` 推到 115%（跳过无环 `in_cycle` 复位后回落；随 0.3.36/0.3.37 发布），第 38 条是同值写回的 root 停点与 Value 的 Show（随 0.3.39 发布），第 39 条是建表两条 per-cell 戳列合并与 bench-gate 挂到 main push（随 0.3.39 发布），第 40 条是无矩形表的直边快路径与打包位直读（随 0.3.40 发布），第 41 条是同文本重装跳过与小矩形 SUM 快路径（随 0.3.41 发布），第 42 条是清空/连续同文本解析快路径与 trace 导出紧凑化（随 0.3.42 发布），第 43 条是判据/聚合快路径、trace stops 对齐数组与 JSON 直写（随 0.3.43 发布），第 44 条是开表分配拆分、机器无关 open/alloc 比率门禁与行高水位列（随 0.3.44 发布），第 45 条是协议直写/删除死 helper、零分配搜索与小表稠密 trace 索引（随 0.3.45 发布），第 46 条是重复资源清理、sweep/DFS 热点与求值/搜索快路径（随 0.3.46 发布），第 47 条是 xlsx 模板工具在真实模板/CI 上抓到的数组公式被当标量静默算错、`--out` 反斜杠路径与生成 `.mbti` 头差异（随 0.3.47 发布）（[`docs/validation.md`](validation.md)） |
| 3. 交互的响应 | **做完了**：首屏、每次渲染、滚动期间的帧间隔、框选都上了标题；`Ctrl+C` 复制 TSV、`Ctrl+V` 粘贴一块、拖右下角手柄填充、`Shift`+方向键延展、`Delete` 清一整块；粘贴、填充与整块撤销由 `ui smoke` 九条新断言守着 |

真正还没做的，按我现在的判断排序：

1. **一个外部使用者。** 这是最缺的证据，也是最难伪造的一条：`moon add` 至今只有我自己。它不会被一次提交解决，能做的只有把别人的用法当作需求来改 API——上一版做了一件：粘贴与填充需要「一批格子、只扫一次」，于是内核多了 `set_cells`，而单格编辑仍然走 `set_cell`；这一版又做了一件更直接的：`consumer/` + CI 的 `consumer` job 在**空目录**里 `moon add` 最新发布版、用 README 上写着的 API 跑一遍，它当场抓到 README 少写了 `moon.pkg` 的包导入（已补）。**能被检查的那一半——拿到手能不能跑——现在是绿的；不能检查的那一半——有没有人真的用——还是 0。** 审查补充（0.3.44）：GitHub 的 `dependents` 仍是 `[]`；这一轮之后性能优化封版，下一段时间不再继续压性能，优先找一个真的 `moon add` 了它的人。0.3.45 又做了一轮收尾清理（删除死代码 / 协议直写 / 搜索与 trace 小表索引），0.3.46 再做一轮重复资源清理与 sweep/求值/搜索热点优化，0.3.47 把独立的 xlsx 模板体检工具纳入 CI 与文档，不改变外部使用者仍为 0 的判断。
2. **判据语义**：上一版列的三处已经查完 Excel。`>` 撞上**普通文本**（含空串）不该数——我们与 Excel 一致，他们不一致（[PhpSpreadsheet #5144](https://github.com/PHPOffice/PhpSpreadsheet/pull/5144) 是同一条证据）；`=MIN()` 这类零实参聚合 Excel 根本不允许输入，所以是「两种默认值」而非对错，保持 `0`；省略实参已按文本/非文本分开（`=LEFT(,1)` 空串、`=SUM(,1)` 为 1、`=IF(,1,2)` 取假支）。**这一处也已经改了（0.3.1）**：数字判据现在把能解析成数字的文本按数字比（`=COUNTIF(A1:B1,">0")`，A1=`=TRIM("2")`，现在 2，与 Excel 一致），这是判据语言里唯一一次强转，`=A1+1` 仍然拒绝文本；四条判定都钉在 `cutoff/criteria_wbtest.mbt` 里；


这一版新做完的六条，细节写在这里：

- **粘贴与拖拽填充**：`Ctrl+V` 落一块、拖右下角手柄填充、`Delete` 清一块，都是一次扫描加一条撤销记录，`ui smoke` 九条断言守着（含「填充公式时相对引用怎么平移」）。数字不拖拽递推而是循环复制：`1, 2` 不会变成 `3, 4`，插值是对意图的猜测；
- **把对拍从「报告」变成「门禁」**：`interop/main.mbt.in` 末尾把报告里每个数字拼成一行，与记录值比对，动一个 CI 就红。守的不是一致率，是「记录过的差异不许悄悄变」。
- **命名区间（0.3.0）**：`=SUM(预算)` 能用了。上一版这一堆写着「要做得分五处」，最后落的方案是**解析前替换**：`install_cell` 先把名字换成区间的 A1 文本再交给解析器，于是依赖、环、增量、溯源、切片全都不用改，求值器一行没动（[ADR-0010](adr/0010-named-ranges-by-substitution.md)）。代价转移到名字编辑上：定义/删除会重装提到它的格子并重算一次。控制台多了名称框（框选 → 起名 → 定义），名字写进页面的元信息行，并随 localStorage 一起保存与恢复。`cutoff/names_wbtest.mbt` 七条与本机浏览器探针八条守着。
- **传播报告（0.3.8）**：`trace_csv(sheet, report)` 把一次重算的逐格 trace 导成 `cell,why,value,text,changed`，命令行是 `--trace`，页面是工具栏的「传播报告」。它直接读 `RecalcReport`，不另走一遍图，所以文件与子图、计数不会互相矛盾；`changed=no` 落在 `input_changed` 的行上时，那一行就是传播停下来的地方（[ADR-0011](adr/0011-trace-report-is-the-trace.md)）。
- **因果解释（0.3.9）**：`cutoff_reason(sheet, report, col, row)` 把「为什么这一格被跳过」变成结构化答案（停点、公式、值、隔几跳），`trace_csv` 多一列 `stopped_by`；页面选中灰格时右侧直接写「上游 B1 重算后仍是 5（`=A1-A1+5`）」，工具栏「回放传播」按 trace 顺序用 12 步走完这次重算；对拍页的 382 格分歧有逐行清单（`disagreements.html`，可按类别/函数/格筛）；`examples/node` 用同一份 JS 产物在 Node 里跑出 `visited=4 recomputed=2 skipped=2`。
- **JS 协议补齐（0.3.10）**：`cutoff_api` 新增 `why` / `trace` 命令，`report_json` 的每个 node 多一列 `stopped_by`；Node 示例现在直接打印 `why C1 -> B1 (=A1-A1+5, 5, 1 hop)`，页面外也能问「为什么停」。
- **整表重算不得冒充停点（0.3.11）**：`cutoff_reason` 只在增量扫描里成立——整表重算把每个公式都算了一遍，没有「被跳过」这回事，而 `TInput` 在两种扫描里含义不同，之前会让一张刚载入的表把「重算后没变」的格子报成停点。现在 `full` 直接返回 `None`，面板改说「整表重算（每个公式都算了一遍）」，引擎测试与 `ui smoke` 各有一条钉住；同一版让回放在改名/删名/开切片后失效，`name` / `unname` 也回写 `state_report`。
- **trace 上限不再沉默（0.3.12）**：trace 有 512 格上限，之前超过就静默截断——`report_json` 会说 `visited=6016` 而 `nodes` 只有 512，读的人无从知道手里是整次扫描还是它的前缀。现在 `trace_rows` / `trace_truncated` 把这件事变成可读的字段（`why` 与 `trace` 也各带这两列），CLI 在 CSV 后补一句「trace kept 512 of 6016 visited cells」，页面的日志与 toast 写「6016 格（trace 留前 512 格）」，「为什么」面板对不在前缀里的格子直说「这一格不在其中」而不猜；引擎用例、`api roundtrip` 与浏览器断言各一条守着。
- **错误的另一半因果（0.3.13）**：`cutoff_reason` 只解释「被跳过」，不解释「这个值为什么是错的」。`error_source(sheet, col, row)` 沿前驱边往上走，回答三件事：这个错误是这一格自己算出来的、还是从上游哪一格传来的（隔几跳）、那个源头是不是在环上（在的话连环一起给出，`B2 → C2 → B2`）。不依赖 trace——它读的是图，所以刚编辑完、上游根本不在本次扫描里也能回答；`cutoff_api` 里是 `cause` 命令，面板在「为什么」里直接写成一句话。同一版把 JS 协议层的两处平方级循环改掉（`report_json` 的边过滤、`cutoff_reason` 的停点表），单格查询 0.77 → 0.06 ms（[`docs/validation.md`](validation.md) 第 32 条）；新增 `visited` 等于闭包的随机断言（116 个测试）。
- **列水位早停（0.3.21）**：外部性能分析量出 `any_precedent_changed` 对一个 1000 格的范围每次按键扫 10.5 ns/格（`SUM(A1:A1000)` 的早停检查 11.7 µs）。按列维护本代变化行水位后，范围判断是 O(宽)：`moon bench cutoff` 的同值编辑 28.4 → 22.4 µs（100 格版 3.7 → 3.2 µs）。顺带把 `paste 2000` / `install 2000` 两条基准里的 `new_sheet` 拆出去单独计（建表 3.2 ms、粘贴 1.96 ms），不再把分配算进编辑。
- **xlsx 模板体检工具与真实模板兼容性（0.3.47）**：新增独立模块 `tools/xlsx-check/`（mbtexcel 读 xlsx → Cutoff 全量/增量重算、lint、错误溯源/环、依赖切片、trace、Markdown + CSV/JSON 报告与退出码门禁），不进发布包；方言归一化（`$A$1`、小写坐标、共享公式 `translate_to`）、填充公式 lint 修正、数组公式/数据表检测跳过并计为问题、跨表引用明确诊断、命名区间与日期 `xlsx_display`；新增真实预算模板 fixture、复合 GitHub Action、本地工作树 Cutoff 测试与 Windows CI job、工具白盒测试 4 → 8 条；引擎公开 API 与 127 测试不变。
- **重复资源清理、sweep/DFS 热点与求值/搜索快路径（0.3.46）**：删 4 个重复文件（`docs/demo.gif` / `docs/screenshot-grid.png` / `web/LICENSE` / `web/NOTICE`，约 1.2 MB），图片与 GIF 脚本改写 `web/`（修线上图不刷新的问题），README 37→46；sweep/DFS 缓存数组引用、`dfs_order_direct` 直接完成、`seen` 低位 3 直连变化标记与 `any_range_precedent_changed`；`eval_ast` 内联叶子、`eval_formula` 吸收 `eval_sum_range`；`find_all` 数字显示缓存、`MEDIAN` 全等快路径、`trace_csv` 排序快路；抽 `crit_num_match` helper 实测 SUMIF/COUNTIF 160–165% 已回退。基准（本机 bench-gate 同轮）：**find 79.0 → 47.1 µs（60%）**、**5000 consumers 516.8 → 432.6 µs（84%）**、**eval direct 5.15 → 3.85 µs（75%）**、**full 200 chain 16.65 → 13.20 µs（79%）**、**MEDIAN 13.23 → 12.10 µs（91%）**、propagate 25.81 → 21.66 µs（84%）；127 测试不变。
- **协议全量直写、零分配搜索与小表稠密 trace 索引（0.3.45）**：所有 `cutoff_api` 响应直写单 `StringBuilder`，删除不再有调用方的 `jobj`/`jpair`/`jarr`/`jstr`/`jint`/`jbool`/`jquote` 与重复的 `slice_field`，`without` 改原地 `remove_from`；`write_json_string` 连续段整段写；`find_all` 用零分配 `contains_ci` 并新增第 40 个基准（**107.6 → 51.7 µs，48%**）；`stoppers_with`/`trace_edges`/`cutoff_reason` 小表稠密 trace 索引（**trace_csv 157.0 → 122.8 µs，78%**）；JS 协议探针 raw `trace` 1.01 → 0.73 ms、`why` B41 62 → 19 µs；`ui.mjs` 769 → 764 KB（gzip 95 → 94 KB）；127 测试不变。
- **行高水位列、机器无关开表比率与基准口径（0.3.44）**：`new_sheet` 的六条 per-cell 稠密列改为初始为空、按安装/引用行整行高水位增长（`ensure_hw_row`/`refs_max_row`，几何预留容量，热循环仍一维下标）；`scripts/bench-gate.mjs` 增加 `open ÷ allocate 100000 Int32 ≤ 1.0` 机器无关门禁并排除基准尺；字面量编辑拆成同值/交替两基准；冷启动说明改为「几十秒到七分钟」。基准（本机）**open 1.60 ms → 4.2–6.9 µs**、**open/alloc ~7.3 → 0.02–0.03**、同值编辑 ~100 ns vs 交替 ~135 ns；127 测试不变。
- **判据/聚合快路径、trace 对齐 stops 与 JSON 直写（0.3.43）**：`crit_match` 保留 helper（内联两级 match 实测 130% 已回退），`eval_criteria_fn` 数值判据把 op/target 提出循环并用 `x - target` 比较，`SUMIFS`/`COUNTIFS` 在界内预算区间左上索引与单判据快路径，`sum_range_sheet` 单列页边界跟踪与小矩形平铺，`eval_median` 三路 quickselect（NaN 回退 sort），`stoppers_with` 返回对齐 `report.trace` 的数组，api JSON 单 builder 直写，`fmt_num`/`parse_num`/`upper_string` 少分配，导出/搜索/体检/切片扁平扫描。基准（本机交替）**SUMIF 10.22 → 6.89 µs（67%）**、**SUMIFS 23.60 → 10.06 µs（43%）**、**COUNTIFS 18.40 → 6.87 µs（37%）**、**SUM A1000 4.91 → 2.96 µs（60%）**、**trace_csv 337.6 → 260.5 µs（77%）**、MEDIAN 15.74 → 13.78 µs（88%）、SUM mostly blank 1.32 → 1.07 µs（81%）；测试 127 不变。
- **清空/连续同文本解析快路径与 trace 导出紧凑化（0.3.42）**：`install_cell_idx` 对空文本直接返回（`clear_deps` + `ALit(VBlank)`）；`parse_for_install` 加私有 `parse_last_text/ast` 一格快路径；`stoppers_with` 改用 trace 下标紧凑邻接与稠密 `dist/stop_of` 数组；`trace_csv` 直接读 `values/texts` 并单除法拆行列。基准（本机交替）**trace_csv 231.5 → 195.4 µs（84%）**、paste 2000 same 722.1 → 668.2 µs（93%）、edit literal 95.5 → 86.9 ns（91%）、full 2000 338.8 → 326.6 µs（96%）；测试 127 不变。
- **同文本重装跳过、小矩形 SUM 快路径与 sweep 局部计数（0.3.41）**：`set_cell` / `set_cells` 在 `texts[idx] == text` 且已有非 `#PARSE!` AST 时直接返回（`force = false`），保留 AST 与依赖边，不再拆装矩形；名称重装走 `force = true`；`sum_range_sheet` 面积 ≤16 直接逐格；`sweep` 计数改为局部变量一次写回。基准（本机同轮）**edit cell owns rect 562.0 → 229.3 ns（41%）**、**install 2000 rectangles 789.2 → 482.7 µs（61%）**、**10000 rectangles 2.54 → 1.56 ms（61%）**、same-value SUM 94%、edit literal 96%；测试 127 不变。
- **无矩形表直边快路径与打包位直读（0.3.40）**：`collect_affected` 无矩形时直接走 `fwd`；`dfs_order_direct` 去矩形游标栈只留 `stack`/`poss`；`seen` 代际/颜色直读（移除 `state_of`/`set_state`）；`sweep` 跳无环 `in_cycle` 读取并内联 `any_precedent_changed` / trace push；`set_cell`/`set_cells` 单次 `idx_of`。基准（本机同轮）**edit literal 150.4 → 111.8 ns**、**propagate chain 25.21 → 20.10 µs（80%）**、**5000 consumers 579.9 → 369.1 µs（64%）**、**5000 untraced 521.8 → 347.9 µs（67%）**、**full recalc 200 chain 16.02 → 11.59 µs（72%）**；测试 127 不变。
- **扫掠戳列合并、同值写回停点与 Value 的 Show（0.3.39）**：`Sheet.state` / `changed_gen` 合并进 `seen` / `root_gen`（`seen` 高比特存代际、低两位 DFS 颜色；`root_gen` 高比特存代际、bit0 root、bit1 changed），`new_sheet` 少分配两条 n 格数组；`open a 400 x 250 sheet` 本机单跑 **1.58 → 1.23–1.40 ms**（wasm-gc）、**2.36 → 1.83 ms**（默认 js），bench-gate 同轮 **84%**（1.65 → 1.38 ms；先试的 `Paged` 版在热路径逐边查页退化 120–143%，未采用）；`stoppers_with` / `cutoff_reason` 把同值写回的 `root && changed=false` 也算停点（`stop=A1, steps=2`，`stopped_by=A1`）；`Value` 实现 `Show`（复用 `to_text`）；`bench-gate` 也跑 main 的 push（失败仅 `::warning::`）；测试 125 → 127。
- **稀疏 SUM 页跳过、单格成本拆分与 nightly（0.3.38）**：`Sheet.value_page_nonblank`（每 256 格一页）只在空白↔非空切换时更新；`eval_formula` 对顶层表内 `SUM(单一区域)` 走 `sum_range_sheet`，单列跳空页、多列跳空行；其余/越界回退 `eval_ast`。新基准 `SUM over 1000 mostly blank cells under a changed literal` **3.63 → 0.807 µs**（22%，4.5×）、`change a literal cell under SUM(A1:A1000)` **3.86 → 3.30 µs**（85%）；新增 `full recalculation of a 200-cell chain` / `evaluate a 200-cell chain directly (no sweep)` 并在 `docs/performance.md` 写单格成本表（增量 ~116 ns/格、全量 ~78 ns/格、只求值 ~18 ns/格；增量贵 48% 来自 BFS/cutoff 而非依赖重建）；`convergence_wbtest` 加 `#skip` 的 50,000 种子 nightly 测试与 `.github/workflows/nightly.yml`；`CHANGELOG.md` 顶部补版本冻结说明。公开 API 无变化。
- **单格求值快速路径与无区间/无环短路（0.3.37）**：`read_cell` 去掉每次引用求值的除法与 Option，`arith` 走 `(VNum,VNum)` 快速路径，`SUM` 走专用 `sum_args`（不建 `Acc`）；`live_ranges == 0` 时 `dfs_order` 跳过 mode 1 与 `any_precedent_changed` 直接返回，`cycle_count == 0` 时跳过 `propagate_cycles`，`sweep` 只在有区间时更新变化水位。bench-gate（base 0.3.36 `a1f6faa`）`GATE: ok`；`edit one input with 5000 consumers` **843.52 → 723.55 µs**（86%）、untraced **851.07 → 688.30 µs**（81%）、`propagate along a 200-cell chain` **38.04 → 33.18 µs**（87%）、`change a literal cell under SUM(A1:A1000)` **8.75 → 5.63 µs**（64%）、`SUMIF` 84%。同时 `docs/validation.md` 补第 37 条并更新 `docs/scope.md` 的过时首屏大小（`ui.mjs` 705 KB / gzip 88 KB）。
- **DFS 矩形扫描按受影响行水位剪枝与全量重算跳过空槽（0.3.36）**：`Sheet` 新增按列受影响行水位（`aff_col_stamp` / `aff_row_min` / `aff_row_max`，首次遇矩形时惰性构建）与 `cycle_count`（`set_cycle_flag` 统一维护）；无环时 `dfs_order` 矩形扫描只扫受影响行与矩形行区间，没有受影响格直接跳过矩形，有环时回退逐格扫描；`install_cell_with` 维护 `installed_cells`，`recompute_all` 不再全表扫描空槽。bench-gate（base 0.3.35 `a075780`）`GATE: ok`；`same-value edit under SUM(A1:A1000)` **5.23 µs → 271.8 ns**（5%）、`change a literal cell under SUM(A1:A1000)` **10.49 → 5.44 µs**（52%）、`SUMIFS` **28.27 → 14.78 µs**（52%）、`PRODUCT` **7.48 → 2.55 µs**（34%）、`full recalculation of 2000 formulas` **375.14 → 258.91 µs**（69%）。
- **单格安装复用 parse memo 与引用列表暂存（0.3.35）**：`install_cell` 改走 64 槽 `parse_for_install`，同文本重复安装不再重新解析；`Sheet` 新增私有 `install_cells_scratch` / `install_rects_scratch`，`collect_refs` 清空后复用，`ALit` / `AOmitted` 跳过收集。bench-gate（base 0.3.34 `8bb6de0`）`GATE: ok` 无退化；`a sheet holding 10000 rectangles` **8.61 → 2.28 ms**（26%）、`install 2000 rectangle formulas` **2.73 → 0.72 ms**（26%）、`install 2000 wide rectangle formulas (100 columns)` **2.17 → 0.31 ms**（14%）、`edit a cell that owns a rectangle` **1.53 → 0.525 µs**（34%）、`edit a literal cell on a 400 x 250 sheet` **281.7 → 120.3 ns**（43%）。
- **sweep 暂存数组复用（0.3.34）**：`Sheet` 新增私有 `sweep_roots` / `sweep_affected` / `sweep_order` / `sweep_queue` / `sweep_stack` / `sweep_modes` / `sweep_poss` / `sweep_rows` / `sweep_cols` / `sweep_deps`，`collect_affected` / `dfs_order` / `propagate_cycles` / `sweep` 每次 `clear()` 后复用，不再每次编辑分配受影响集合、BFS 队列、DFS 栈/游标数组；`dependents_of` 拆出 `append_dependents`，BFS 复用 `sweep_deps`。bench-gate（base 0.3.33 `c821ae5`）`GATE: ok` 最大 113%；`edit a literal cell on a 400 x 250 sheet` **465.3 ns → 326.5 ns**（70%）、`propagate along a 200-cell chain` **32.72 → 23.81 µs**（73%）、`edit a cell on a sheet holding 2000 rectangles` **511.3 → 394.0 ns**（77%）。
- **矩形交叠查询与清理墓碑字段（0.3.33）**：新增 `ranges_overlapping(sheet, c1, r1, c2, r2) -> Array[(Int32, Int32)]`，复用列/行两级区间树剪枝（`c1 <= qc2 && max_c2 >= qc1`、`r1 <= qr2 && max_end >= qr1`），归一化夹紧查询矩形并按行主序去重；新基准 `ranges overlapping A1:A10 with 10000 rectangles` **5.33 µs**。同时删除恒 0 的 `SheetStats.tombstones` 字段与 UI 墓碑分支（0.3.32 直接删除后已无墓碑）。
- **列/行两级区间树 + 直接删除 + 侵入式 ranges_of（0.3.32）**：外层列区间树按 `(c1,c2)` 分组列跨度（treap + `max_c2`），每个列节点挂行区间树（按 `(r1,r2)` 分组，`max_end`），矩形只存一次；删除就地 swap-remove 并回收空节点/槽位（无墓碑、无压缩）；`ranges_of` 改为 `ranges_head/tail` + `slot_next_owned` 侵入式链表，不再为公式格分配小数组。新基准 `install 2000 wide rectangle formulas (100 columns)` **6.1–6.6 ms → 3.64 ms**；bench-gate（base 0.3.31）`GATE: ok` 最大 109%；125 测试与计数门禁、70 项冒烟不变。
- **区间树替换点结案（0.3.31）**：`range_by_col` 从「列 × 16 行桶」换成每列一棵区间树（treap，节点按 `(r1, r2)` 分组相同区间，`slots` 存槽号；子树 `max_end` 剪枝）。插入迭代化、相同区间 O(1) 追加；`compact_ranges` 按槽号映射原地重写树。新基准 `dependents of A16 with 10000 rectangles over A1` **39.59 µs → 15.6 ns**、`dependents of A1 with 10000 rectangles over A2` **35.46 µs → 17.1 ns**；既有 `dependents of A1 with 10000 rectangles in column A` **0.72 → 0.21 µs**；bench-gate（base 0.3.30）`GATE: ok` 最大 108%。
- **行桶第二级（0.3.30）**：`range_by_col` 每列下面按 16 行再分桶（列级 `None` 惰性分配；矩形登记到覆盖的每个列 × 行桶，`compact_ranges` 整桶重建）。`dependents_of` 只扫 `range_by_col[col][row / 16]`，命中行区间与墓碑过滤不变；`sheet_stats.max_bucket` 改按「列 × 行桶」统计。`moon bench cutoff` 新增基准：列桶 1 万条时 `direct_dependents(A1)` **37.10 µs → 0.71 µs**（约 52×），达成评审表 ≤2 µs；完整区间树替换点仍在 ADR-0008。顺带修掉 `bench-gate` 的冷启动偏差（计轮前丢弃一次预热运行；之前本机会出现 6 项假退化）。
- **计时门禁（0.3.29）**：`scripts/bench-gate.mjs` 以 pull request base commit 为基线，在临时 worktree 同机交替跑 `moon bench cutoff`（best-of-2 mean），任一既有基准变慢 >15% 即红；纯文档/脚本/版本号 PR 无引擎源文件改动时跳过。CI 新增 `bench-gate` job（仅 pull_request，fetch-depth 0）。
- **收紧分页范围（0.3.28）**：0.3.27 把 `formulas`/`texts` 也分页，闸门原型量出全量重算 384.7 → 675.0 µs（175%）、单格编辑 402.3 → 473.1 ns（118%）。现在分页只保留 `fwd`/`bwd`/`ranges_of`（`formulas`/`texts` 回密集数组）：open 400×250 表 2.41 → 1.65 ms，full recalc 369 µs（103%），edit literal 477.7 ns（108%，15% 门限内）。
- **剩余性能项（0.3.27）**：`SUMIFS`/`COUNTIFS`、`PRODUCT`、`MEDIAN`、`CONCAT` 的范围参数改为直读矩形（SUMIFS 34.84 → 24.59、COUNTIFS 20.39 → 18.63、PRODUCT 14.67 → 7.77、MEDIAN 21.57 → 15.63、CONCAT 17.70 → 12.29 µs）；新增 `set_cell_untraced` / `set_cells_untraced` / `recompute_all_untraced`（`trace_on` 开关，不记录逐格 trace）；`formulas`/`texts`/`fwd`/`bwd`/`ranges_of` 改为 256 格/页的 `Paged[T]` 惰性分页列，`open a 400 x 250 sheet` 2.35 → 1.04 ms。`values` 仍密集（`eval_ast` 取 `Array[Value]`）。
- **条件函数直读矩形（0.3.26）**：`SUMIF`/`AVERAGEIF`/`COUNTIF` 的矩形参数不再经 `collect_values` 展成 `Array[Value]`，按夹紧矩形行主序直接命中/累加；带第三参数且两矩形同形状时同步遍历，形状不同回退旧路径。`moon bench cutoff` 新增两条基准：SUMIF 20.04 → 11.28 µs、COUNTIF 17.98 → 11.83 µs。`SUMIFS`/`COUNTIFS` 等仍走展开（明确未做）。
- **单文件 HTML 传播报告（0.3.25）**：`trace_html(sheet, report)` 把一次重算导成一个离线可开的 HTML 文件——计数卡片（visited / recomputed / skipped / changed / cycles / trace 行）、内嵌 SVG 传播子图（按 trace 边分层、节点按 root / input_changed / cutoff / cycle 着色）、与 `trace_csv` 同序同列的逐格 trace 表；所有文本经 HTML 转义，页面不引任何外部脚本/样式。页面工具栏加「传播报告 HTML」按钮，命令行 `--html` 打印同一份；`report_html_wbtest.mbt` 1 条测试（125 测试）。
- **验证加固与变更记录（0.3.24）**：新增 `cutoff/convergence_wbtest.mbt`——10,000 条固定种子随机编辑序列后 `recompute_all` 必须逐格等于增量状态（收敛性）；每次编辑断言 `recomputed + skipped == visited`、`cycles <= recomputed`、`changed == changed_cells.length()` 且 `changed` 等于前后值真正变化的格数；100,000 轮随机编辑对朴素实现逐格对拍；解析器随机串测试从 1,500 加到 100,000 条。补 `CHANGELOG.md`（每次发布：改了什么 / 为什么 / 代价）。
- **解析缓存与导出瘦身（0.3.23）**：`parse_for_install` 由 1 格改成 64 槽按 `String::hash` 直接映射（冲突覆盖、解析错误不缓存）：8 种公式循环粘贴 `moon bench cutoff` 3.14 → 0.84 ms；`trace_csv` 复用 changed 集合、预分配 StringBuilder、`write_cell_name` 直写地址、`get_or_default` 去掉 Option 分配、`trace_edges` 不再逐格分配 `precedent_list`：512 行 421.8 → 241.8 µs。顺带在 README 顶部加官网六条验收标准的对照表与三层定位一句话。
- **区间不再物化两次（0.3.22）**：外部性能分析把 `SUM(A1:A1000)` 的一次编辑逐段拆开——同一个矩形在 `dfs_order` 的 `precedent_list` 里展开成 1000 元素 `Array[Int32]`、在求值里又被 `collect_values` 展开成 1000 元素 `Array[Value]`。现在 DFS 的栈上每层改存游标（`bwd` 下标 / 矩形下标 + 行 / 列），矩形夹紧到表内后按行主序直接算格号，不再分配数组；`SUM`/`AVERAGE`/`AVG`/`MIN`/`MAX`/`COUNT`/`COUNTA` 直接在矩形上累加，不再建中间数组。`moon bench cutoff`：同值编辑 12.1 → 5.5 µs，真重算 22.2 → 11.4 µs（新增 `change a literal cell under SUM(A1:A1000)` 基准）、2000 条公式整表重算 446 → 368 µs。
- **稳定性一轮（0.3.20）**：`trace_edges` 里还藏着同一类平方级循环（每一条前驱都扫一遍整条 trace），`report_json` 又把同一批边算了两遍——现在边只算一次、成员用一张 `Map`：`set` 3.09 → 2.73 ms、`trace` 1.99 → 1.63 ms（`scripts/probe-json.mjs` 现跑）。同时把两件「只有我会做的事」搬进仓库：`scripts/bench.mjs --check` 把 5 组**计数**（40/12/6016/5000/5001）变成 CI 门禁，`scripts/verify-live.mjs` 用同一套 CDP 直接验线上站点（6 条断言）。
- **求值过程也有上限自报（0.3.19）**：`explain_cell` 有 96 步的 `STEP_CAP`，超了就把前缀当成全部返回——和 0.3.12 的 trace 上限同一个毛病。新增 `explain_steps` 返回 `(steps, cut)`，`explain_cell` 保持旧形状；面板在截断时补一行「这个公式更大，只画了前 96 步」，协议里 `explain` 多一个 `truncated`（Issue #3）。
- **协议与页面对齐（0.3.14）**：页面能答四个问题（停在哪、错误从哪来、公式怎么摊开、在不在环上），协议之前只有前两个。`explain\tcol\trow` 给每步子表达式与它的值（同一个 `explain_cell`，不另写一遍解析），`cycle\tcol\trow` 给回路；**不在环上返回空数组而不是错误**，「在环上」与「被环污染」照旧分开（[Issue #1](https://github.com/shine-gengar/cutoff/issues/1)）。
