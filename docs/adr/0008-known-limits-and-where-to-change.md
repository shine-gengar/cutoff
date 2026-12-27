# 0008 · 已知边界，以及要改时从哪里下手

- 状态：已采纳（持续复核）
- 影响：`cutoff/engine.mbt`、`cutoff/parser.mbt`、`cutoff/eval.mbt`

## 背景

一个库的可信度不来自「没有限制」，而来自「限制写清楚了没有」。下面每一条都是想过的，不是漏掉的；每条都注明了改动点。

| 边界 | 现在是什么 | 要改的话 |
| --- | --- | --- |
| 影响面等于全表时，增量比全量慢 | 维护受影响集合、后序栈和 trace 都是纯开销 | 这不是 bug：局部性消失时全量更快。判据写在 `bench.mjs` 的最后两行 |
| 区间索引是列/行两级区间树（`col_tree` + 每个列节点的行树）+ 目标格侵入式链表 | 0.3.32 起：外层按 `(c1, c2)` 分组列跨度（treap + `max_c2`），内层按 `(r1, r2)` 分组行区间（treap + `max_end`）；矩形只存一次，删除直接释放并复用槽位，没有墓碑/压缩；公开查询含点查询 `direct_dependents` 与矩形交叠查询 `ranges_overlapping`（0.3.33） | 只覆盖轴对齐矩形查询；任意非轴对齐/几何查询要另建结构；`SheetStats.tombstones` 已在 0.3.33 删除 |
| 每次 sweep 与安装的临时数组常驻在 `Sheet` 上 | 0.3.34 起 `collect_affected` / `dfs_order` / `propagate_cycles` / `sweep` 复用 `sweep_*` 暂存数组（每次开头 `clear()`），BFS 用 `append_dependents` 写入 `sweep_deps`；0.3.35 起 `install_cell_with` 复用 `install_cells_scratch` / `install_rects_scratch` 且 `ALit` / `AOmitted` 跳过 `collect_refs`，单格安装也走 parse memo；`direct_dependents` 公开查询仍返回新数组 | 同一个 `Sheet` 不能重入/并发跑 `sweep` 或安装；暂存容量保留历史最大值 |
| `dfs_order` 矩形扫描用受影响行水位剪枝 | 0.3.36 起无环（`cycle_count == 0`）时按列水位只扫受影响行与矩形相交的区间，没有受影响格则跳过整个矩形；有环时回退逐格扫描保留旧环污染检查。全量重算只走 `installed_cells`（顺序按安装顺序，公式集合与值不变） | 水位是过近似（同列 min..max），多个受影响格分散时会多扫中间行；有环时退回 O(面积) |
| 单格求值与无区间/无环短路 | 0.3.37 起 `read_cell` 用 `row*cols+col < values.length()` 代替除法+Option（假定 `values` 为矩形），`arith` 有 `(VNum,VNum)` 快速路径，`SUM` 走 `sum_args`；`live_ranges == 0` 跳过 range 查询/水位，`cycle_count == 0` 跳过 `propagate_cycles` | `values` 长度必须是 `cols` 的整数倍（`Sheet` 恒满足）；有区间/有环时仍走完整路径 |
| 稀疏范围求值的页级非空计数 | 0.3.38 起 `Sheet.value_page_nonblank`（每 256 格一页）只在值空白↔非空切换时更新；`eval_formula` 对顶层表内 `SUM(单一区域)` 走 `sum_range_sheet`（单列跳空页、多列跳空行），其余/越界回退 `eval_ast` | 只覆盖顶层 `SUM(单一区域)`；非空页里的空白格仍逐格检查；`values` 仍是密集 `Array[Value]` |
| 扫掠戳列打包 | 0.3.39 起 `seen` 高比特存代际、低两位存 DFS 颜色，`root_gen` 高比特存代际、bit0 root、bit1 changed；`state` / `changed_gen` 两条 n 格数组不再存在（先试过 `Paged`，热路径逐边查页慢 20–43%） | `gen << 2` 可用代际号上限 2^30−1；读改写多一次位移/掩码 |
| 无矩形表的直边快路径 | 0.3.40 起 `col_tree.root < 0` 时 `collect_affected` 直接走 `fwd`（不经过 `append_dependents`/`sweep_deps`），`dfs_order_direct` 只维护 `stack`/`poss` 与打包后的 `seen` 字；有区间时仍走原 `dfs_order` | 只对没有活矩形的表生效；有区间时保留游标栈 |
| 同文本重装跳过 | 0.3.41 起 `set_cell` / `set_cells` 安装时若 `texts[idx] == text` 且已有可用 AST（非 `#PARSE!`），直接返回不拆装依赖边；名称编辑通过 `install_cell_cached` 的 `force = true` 重装 | 解析错误文本仍重解析以返回错误消息；名字区间变化必须强制重装 |
| 清空与连续同文本解析 | 0.3.42 起空文本安装直接清依赖并写 `ALit(VBlank)`，跳过名字展开与解析缓存；`parse_for_install` 增加私有的一格最近文本缓存（`parse_last_text` / `parse_last_ast`），64 槽哈希记忆仍在 | 清空快路径不更新空文本的解析缓存槽；最近文本缓存只对连续相同文本生效 |
| 判据与聚合快路径 | 0.3.43 起 `crit_match` 保留小 helper 布局（内联两级 match 实测 SUMIF/COUNTIF 130%，已回退）；`eval_criteria_fn` 两参数数值判据把 `op`/`target` 提到循环外用 `x - target` 比较（NaN 仍为不 < 不 >），三参数同形且在界内预算行基址；`eval_criteria_multi` 在界内预算各区间左上索引并单判据快路径；`MEDIAN` 非 NaN 走三路 quickselect、含 NaN 回退 `sort_by`；`sum_range_sheet` 单列按页边界跟踪、小矩形单列平铺步长 | 数值判据快路径只覆盖 `crit.is_num` 两参数；其它判据仍走 `crit_match`；含 NaN 的 `MEDIAN` 保持旧排序结果 |
| trace stops 对齐与 JSON 直写 | 0.3.43 起 `stoppers_with` 返回与 `report.trace` 对齐的 `Array[(Int32, Int32)]`（full 全 `(-1,-1)`）；`trace_csv`/`trace_html` 行携带 trace 下标；api 的 report/cells/demo/bulk 与 cells 命令用单 `StringBuilder` 直写 JSON；`fmt_num`/`parse_num` 单次取字符且数值直写 builder，导出/搜索/体检/切片改扁平扫描 | `stoppers_with` 与 JSON writer 均为包内接口，字段名与顺序不变；`slice_cells` 用 Map 受 512 上限约束 |
| 行高水位 per-cell 列 | 0.3.44 起 `values`/`formulas`/`texts`/`seen`/`root_gen`/`in_cycle` 初始为空，安装与公式引用的最大表内行触发 `ensure_hw_row` 整行增长（几何预留容量）；列长度 = 物化行数 × `cols`，热循环仍一维下标，`rows_of = values.length()/cols` 不变 | 字段 `length()` 可能小于 `n`；未物化尾部由 `value_at`/`text_at` 等读路径返回空白/空串；直接按 `0..<n` 下标读字段的调用方需先判长度 |
| sweep/DFS 局部缓存与直连传播标记 | 0.3.46 起 `collect_affected`/`dfs_order*`/`sweep` 缓存数组引用；`dfs_order_direct` 对已无未完成前驱的节点直接完成不入栈；sweep 中值变化的节点把直接依赖者的 `seen` 低两位标 3，范围依赖仍由 `any_range_precedent_changed` 的列水位回答；`eval_ast` 内联 `ARef`/`ALit` 叶子，`eval_formula` 吸收 `eval_sum_range`；`find_all` 缓存最近数字显示文本，`MEDIAN` 全等（非 NaN）跳过 quickselect | `seen` 低两位 3 只在本次 sweep 内有效（下一 sweep 高代际位覆盖）；范围依赖仍是列水位过近似；`MEDIAN` 全等快路径对 NaN 不生效（回退旧排序） |
| 协议 JSON 直写与小表 trace 稠密索引 | 0.3.45 起所有 `cutoff_api` 响应直写单 `StringBuilder`（`jobj`/`jpair` 等 helper 已删），`find_all` 用 `contains_ci` 零分配匹配；`stoppers_with`/`trace_edges`/`cutoff_reason` 在 `sheet.n <= 8192 && sheet.n <= trace 长度 × 8` 时用稠密数组查 trace 下标/why，否则回退 `Map` | 稠密表上限约 32 KB 内存；`write_json_string` 转义集仍是 `"`/`\`/`\n`/`\r`/`\t`；`value_json` 虽只测试使用仍保留为测试 helper |
| 一张表最多 262144 格 | `new_sheet` 统一夹紧，页面、导入、恢复都受约束 | 调 `MAX_CELLS`；六条 per-cell 列（values / formulas / texts / seen / in_cycle / root_gen，0.3.44 起按行高水位惰性增长），其余依赖索引按 256 格/页惰性分配 |
| 公式语言是收敛的子集 | 44 个函数、`A1:B3` 区间、8 类错误，无绝对引用/数组公式（命名区间由 0.3.0 的解析前替换支持） | 语义越窄，差分对拍越容易做干净。加函数要先想「朴素实现怎么写」 |
| `^` 的指数限定为整数且 \|n\| ≤ 64 | 避免大指数把 double 打到 Inf 后被当成普通值 | `eval.mbt` 的幂运算分支 |
| 解析器嵌套深度上限 128 层 | 超出直接 `#PARSE!`，而不是爆栈 | `parser.mbt` 的深度计数 |
| 单线程、无持久化格式 | 快照是「格子文本列表」，页面自己存 localStorage | 二进制快照要另立一份 ADR：格式一旦发布就要向后兼容 |
| 不做协同、xlsx、图表、条件格式、迭代计算、移动端 | 刻意留白 | 见 README「没做的」 |

## 代价

每一条都是「现在不做」，也就是产品面更窄。换来的是一句话能讲清的口径，以及一个能被逐格对拍的实现。

## 验证

最坏情况（5000 深链、5000 扇出）在 `bench.mjs` 里可复现，README 的性能表就是它的输出；上限由 `engine_wbtest.mbt` 的「new_sheet clamps the cell budget」守住。
