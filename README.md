# Cutoff

**用 MoonBit 写的增量计算引擎，附带一个只展示引擎真实输出的可视化验证台。**

表格只是宿主。`cutoff` 交付的是一个可被任何 MoonBit 项目 `import` 的增量重算内核：
改一个格子，只重算该重算的那几个格子；值没变就停止向下游传播。

![cutoff 场景](docs/screenshot-cutoff.png)

---

## 在线演示

推送到 GitHub 后，`.github/workflows/pages.yml` 会把 `web/` 发布到 GitHub Pages
（仓库 Settings → Pages → Source 选 **GitHub Actions**）。发布完成后可直接打开：

```
https://shine-gengar.github.io/cutoff/?demo=chain&edit=A1=42
```

也可以换成 `?demo=invoice`、`?demo=grid`。

---

## 30 秒上手

```bash
# 1. 装工具链（已装可跳过）：https://www.moonbitlang.com/download/
# 2. 跑测试
moon test

# 3. 构建浏览器产物 + 起本地页面（ES module 需要 http 源）
node scripts/build-web.mjs
node scripts/serve.mjs          # → http://127.0.0.1:8787/
```

只想看数字，不开浏览器：

```bash
node scripts/bench.mjs
```

---

## 三个技术难点

这不是"再写一个表格"。真正的工作量在三件事上，每一件都能在页面里看见。

### 1. 区间依赖：一条 `SUM(A1:A1000)` 不是 1000 条边

朴素实现会把 `=SUM(A1:A1000)` 展开成 1000 条 `A1 → 汇总格` 的依赖边。几百条汇总公式就是几十万条边，
一次编辑的"谁依赖我"查询直接退化成全表扫描。

这里的做法是把区间当成**一等依赖**：

- 依赖图上有一类 `RangeDep { target, c1, r1, c2, r2 }`，一条公式只产生一个矩形；
- 矩形有**两个方向的索引**：`range_by_col[c]`（编辑某列时反查"谁覆盖了我"）与
  `ranges_of[cell]`（重算某格时正查"我覆盖了哪些矩形"）。少任何一个，另一侧都会退化成
  O(全部矩形) 的全表扫描——第一版只做了前者，后者是补上的；
- 矩形在写入时就归一化成 `lo ≤ hi`，下游（前驱遍历、受影响集扩张、溯源）都不必再处理反向区间。

代价是前驱方向仍需展开矩形（`SUM` 总得读那一千个格子），但**依赖边**的数量从 O(格数) 降到 O(区间数)。
取舍写在代码里，也写在 `engine.mbt` 的注释里。

### 2. 环检测：Tarjan 风格的路径染色，不额外扫一遍全表

重算不是"遍历整张表"，而是先在**受影响子图**上做一次 DFS 后序：

- DFS 的栈就是当前路径；遇到栈上的节点即为环，栈里 `from...top` 这一段整体标成 `#CYCLE!`；
- 后序给出的顺序天然满足"前驱先于后继"，不需要单独的拓扑排序；
- **环会向下游污染**：消费了环的格子也报 `#CYCLE!`。这不是偷懒，而是唯一能让增量引擎与朴素实现
  在"多个错误同时出现时谁优先"这个问题上保持一致的口径（否则 `=A1/0` 与 `=B1`（B1 在环里）相加，
  两边会给出不同错误码）。

### 3. Early cutoff：值没变，就别往下传

这是整套东西的性能来源，也是页面上最直观的一幕。

每个格子重算后与旧值比较：**值相等 → 不标记变化 → 下游全部跳过**。
`demo/chain` 场景里 `B1 = A1-A1+5` 恒等于 5，所以改 `A1` 之后：

```
visited = 12   recomputed = 2   skipped = 10
trace: A1:root  B1:input_changed  C1:cutoff  D1:cutoff ... J1:cutoff  B3:cutoff  C3:cutoff
```

12 个"受影响"格子，只有 2 个真的重算。这和 Salsa / Bazel 的 early cutoff 是同一个技巧，
只是搬到表格上，并且被画了出来。

---

## 可视化验证台

页面不是装饰，它是**验收界面**：所有数值、计数、耗时都来自一次引擎调用返回的 JSON，没有任何预置数据。

| 面板 | 它证明什么 |
| --- | --- |
| 网格 | 10 万格规模下仍可编辑；被重算的格子左边有绿条，被 cutoff 的格子是灰虚线 |
| 计数器 | `recomputed / skipped / visited / changed` 四个真实计数 + 比例条 |
| 传播子图 | 本次重算的依赖子图（节点来自 `trace`，边来自引擎的依赖表），黄色是触发格、灰色虚线是 cutoff |
| 溯源 | 点任意格子，展开它的上游依赖链（`prov` 命令，深度 6） |
| 对照实验 | 「全量重算 vs 增量」在同一进程里各跑一次，显示真实毫秒与倍率 |
| 错误注入 | 一键造环 / 越界 / 除零 / 语法错误，看错误值如何沿依赖链传播 |

三个场景可用深链接直接打开，方便演示与截图：

- `/?demo=invoice` — 发票（字面量、行公式、`SUM`、`ROUND`、`IF`）
- `/?demo=chain&edit=A1=42` — cutoff 链（自动执行一次编辑）
- `/?demo=grid` — 400 × 250 = 100,000 格

![发票场景](docs/screenshot-invoice.png)
![10 万格](docs/screenshot-grid.png)

---

## 实测数字

`node scripts/bench.mjs` 在本机（Windows / Node 24 / `--target js --release`）的输出：

| 场景 | 规模 | 单次编辑 | 全量重算 | 倍率 |
| --- | --- | --- | --- | --- |
| 发票 | 12 × 14，40 个非空格 | 重算 **7** 格，≈0.4–1.0 ms | 重算 **40** 格，≈0.5 ms | 小表无优势 |
| cutoff 链 | 12 × 6，13 个非空格 | 重算 **2** / 跳过 **10** | — | 传播距离决定 |
| 10 万格 | 400 × 250，6016 个非空格 | 重算 **7** 格，≈0.11–0.26 ms | 重算 **6016** 格，≈2.9–4.8 ms | **×18–26** |

**测量口径（避免自欺）**：

- "全量重算"会重算**全部** 6016 个非空格，包括字面量——这是"不跟踪依赖"策略的真实成本；
- 单次编辑的耗时包含把报告序列化成 JSON 并交给页面的成本，所以倍率是**保守**的；
- 小表上增量没有优势（固定开销占主导），这是事实，表格里照实写；
- 数字随机器波动，请以自己机器上的 `bench.mjs` 输出为准。

---

## 架构

```
                 ┌──────────────────────────────┐
   web/app.js ──▶│  api()       字符串协议 → JSON │
                 ├──────────────────────────────┤
                 │  engine      依赖图 / 区间索引 / │
                 │              DFS 拓扑序 / cutoff│
                 ├──────────────┬───────────────┤
                 │  eval        │  oracle        │
                 │  AST 求值     │  朴素定点实现   │
                 ├──────────────┴───────────────┤
                 │  parser (Pratt) · lexer       │
                 │  value · refs · util          │
                 └──────────────────────────────┘
```

- `eval.mbt` 被引擎与 oracle **共用**：两者对"公式含义"不可能有分歧，只可能在"什么时候重算"上分歧——
  这正是差分测试要抓的东西。
- `oracle.mbt` 是独立的朴素实现：反复做"前驱都就绪→求值"的定点扫描，没有图、没有索引、没有 cutoff。
- `api.mbt` 是唯一的对外出口：`#export_name("cutoff_api")`，`moon build --target js` 直接产出一个
  带 `export` 的 ESM 文件，页面 `import` 它即可，不需要打包器。

### 公开 API（MoonBit 侧）

```moonbit
new_sheet(cols, rows) -> Sheet
set_cell(sheet, col, row, text) -> RecalcReport   // 增量
recompute_all(sheet) -> RecalcReport              // 全量（对照组）
install_cell(sheet, col, row, text) -> String     // 只装不重算（批量加载）
value_at / text_at / provenance / load_cells
```

`RecalcReport` 里有 `visited / recomputed / skipped / changed / cycles / trace / changed_cells / full`，
页面上的每个数字都来自它。

### 浏览器协议（`api.mbt`）

字段用 `\t` 分隔，命令在第一个字段：

| 命令 | 作用 |
| --- | --- |
| `new\t{cols}\t{rows}` | 新建工作表 |
| `set\t{col}\t{row}\t{text}` | 写入并增量重算 |
| `get\t{col}\t{row}` | 读取一个值 |
| `full` | 全量重算 |
| `cells` | 导出所有非空格 |
| `prov\t{col}\t{row}` | 溯源链 |
| `demo\t{name}` | 加载场景（invoice / chain / grid） |

返回恒为 JSON，错误也是 JSON，页面不需要区分"异常"与"结果"。

---

## 验证：四层

| 层 | 内容 | 位置 |
| --- | --- | --- |
| 单元测试 | 词法/解析/取值/地址/求值/引擎行为（含 cutoff 与环） | 各文件内 `test` 块 |
| **差分对拍** | 6 组随机工作表 × 25 次随机编辑，每次编辑后**逐格**比对引擎与朴素实现（含错误值） | `diff_wbtest.mbt` |
| 基准 | `scripts/bench.mjs` 通过**同一套公开 API** 驱动，数字可复现 | `scripts/` |
| CI | `moon check --deny-warn`、`moon fmt` 零 diff、`moon test`（默认 + JS 后端）、`moon build --target js`、跑基准 | `.github/workflows/ci.yml` |

差分测试是这套优化的安全网：任何让引擎"少算了该算的东西"的改动，都会在**具体那一次编辑**上报错，
测试还会打印出出错的格子、该格的公式文本、两侧的值——这也是它当初真的抓到 3 个 bug 的方式
（反向区间未归一化、环污染缺失、跨代环状态丢失）。

```
Total tests: 24, passed: 24, failed: 0.
```

---

## 已知边界（不做的部分）

写清楚边界，比假装什么都能做更值钱：

- **不做**协同编辑 / CRDT、xlsx 导入导出、图表、条件格式、迭代计算（circular iteration）、移动端适配；
- 公式语言是一个子集：算术、比较、字符串、`A1:B3` 区间、15 个函数
  （`SUM/AVERAGE/MIN/MAX/COUNT/COUNTA/IF/AND/OR/NOT/ABS/ROUND/INT/LEN/CONCAT`，另含 `AVG` 别名）；
- `^` 的指数必须是整数（|n| ≤ 64），否则 `#VALUE!`——没有引入 `pow` 的平台差异；
- `ROUND` 继承 IEEE-754 表示（`2.345*100` 略小于 234.5），文档与测试都用精确可表示的输入；
- 区间索引是"双索引（列桶 + 目标格）+ 行区间比较"，不是区间树：矩形数量在几百量级时最快，上万条区间时需换成
  区间树或 R 树（`engine.mbt` 里有注释说明替换点）；
- 环的语义是"环及其下游都报 `#CYCLE!`"，错误优先级由这条规则统一定义；
- 浏览器侧只渲染前 12 列（10 万格场景下不虚拟化全部列），这是演示取舍，不是引擎限制。

---

## 目录

```
code/
├── moon.mod
├── cutoff/                 # 引擎包（foreign_library，产出 ESM）
│   ├── util.mbt            # 字符串/数字格式化（自实现，不依赖浮点打印）
│   ├── value.mbt           # 值域与错误码
│   ├── ast.mbt / lexer.mbt / parser.mbt
│   ├── eval.mbt            # 求值 + 聚合 + 错误传播
│   ├── refs.mbt            # A1 ↔ (col,row)
│   ├── engine.mbt          # 依赖图 / 区间索引 / DFS / cutoff
│   ├── oracle.mbt          # 朴素实现 + 随机语料生成
│   ├── demo.mbt            # 三个场景
│   ├── api.mbt             # 浏览器协议（#export_name）
│   └── diff_wbtest.mbt     # 差分对拍
├── web/                    # 验证台（无框架、无打包器）
│   ├── index.html / style.css / app.js
│   └── vendor/cutoff.mjs   # 由 scripts/build-web.mjs 生成
├── scripts/                # build-web / serve / bench
└── docs/                   # 截图
```

规模：MoonBit 约 3.3k 行（含测试），前端与脚本约 1.5k 行。

---

## 许可证

Apache-2.0。见 [LICENSE](LICENSE)。

引擎与前端均为原创；未移植第三方代码。参考的公开思想已在对应文件注释中注明
（early cutoff：Salsa / Bazel 的增量计算；依赖深度与环检测：教科书级 DFS 着色）。
