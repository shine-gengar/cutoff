# Cutoff

简体中文 | [English](README.en.md) · [评委验收页](https://shine-gengar.github.io/cutoff/judge.html) · [60 秒演示脚本](docs/demo-script.md)

**改一格，告诉你重算了哪些、跳过了哪些、为什么在那里停。**

> **成品入口：[xlsx 模板体检（纯前端）](https://shine-gengar.github.io/cutoff/xlsx-check.html)** —— 把 `.xlsx` 拖进浏览器就能体检：lint / 解析错误 / 错误值 / 环、Cutoff 全量 + 增量重算与传播停点；文件不上传。独立包 [`shine-gengar/xlsx-check`](https://mooncakes.io/docs/shine-gengar/xlsx-check)（网页 + MoonBit CLI + Node 一行 CLI（Release 单文件无需 clone；仓库内 `bin/` 需 clone 仓库）+ GitHub Action + 浏览器 bundle；CLI/网页限 js，core 库支持 native/js/wasm；源码 [`tools/xlsx-check/`](tools/xlsx-check/README.md)）。真实预算模板通过；6 项问题样例逐格可查（`--lint-mode=pair` 可复现旧的 9 项）。
>
> 线上页面偶尔会遇到 GitHub Pages 边缘 503（稍等重试即可）；打不开时可直接走不依赖它的入口：[mooncakes 文档](https://mooncakes.io/docs/shine-gengar/cutoff) · [60 秒演示脚本](docs/demo-script.md) · [空目录 60 秒跑发布包（`consumer/`）](consumer/README.md) · [README「跑起来」](#跑起来)。

Excel 兼容引擎回答「这个格子算出来是什么」；Cutoff 回答「改一个格子之后，**重算了哪些、跳过了哪些、为什么在某一格停下**」。

用 MoonBit 写的表格计算引擎，以及一个也用 MoonBit 写的可视化页面。引擎是增量重算库：改一格只重算受影响的格子，某格算出来和原来一样就停在那儿；页面把这次传播画出来，每一格都带原因（触发 / 输入变化 / cutoff 跳过 / 环）。默认打开的「Cutoff 链」就是这件事最短的演示：改 A1，重算 2 格、跳过 10 格。

![cutoff 演示](https://shine-gengar.github.io/cutoff/demo.gif)

> 上面这段是脚本生成的：`node scripts/make-demo-gif.mjs` 用无头浏览器驱动真实页面截帧，再用 Pillow 合成 GIF（每帧带一行字幕）。改了界面就重跑，不会出现截图与代码对不上的情况。

**[跨引擎对拍](https://shine-gengar.github.io/cutoff/interop.html)** 是上面那套说法的独立验证：同一批 6000 次求值同时交给本引擎和另一个实现 `buguoshixc/mooncalc`，一致率 93.6%；同一批 6000 次求值我们跑 14.0–14.7 ms、他们 30.8–33.7 ms（快 2.1–2.3 倍，批次吞吐，非门禁）；剩下 382 格按四类登记、每类配一个最小复现，并逐行写明「谁更接近 Excel」——包括我们确实输的那一条。不用装环境，点开就是那个页面；每一格都在 [`disagreements.html`](https://shine-gengar.github.io/cutoff/disagreements.html) 里可筛：382 行，按类别 / 函数 / 格查。

## 验收对照（给评审的一条捷径）

**3 分钟网页版验收路径**：[`web/judge.html`](https://shine-gengar.github.io/cutoff/judge.html)（线上 `/judge.html`；自动演示脚本 `scripts/judge-demo.mjs`、口播稿 [`docs/demo-script.md`](docs/demo-script.md)）。

**三层分工，一句话**：`buguoshixc/mooncalc` 管算得对不对（函数覆盖与 Excel 真值），`mhlagent/sheetsentry` 管把切片切出来复核，`cutoff` 管算哪些、按什么顺序、为什么停。本项目明确**不追函数数量、内核不做 xlsx、不做缓存聚合**——边界与「明确没做」的清单在 [`docs/scope.md`](docs/scope.md)。

| 官网验收标准 | 证据（点开 / 跑一下就能核） |
| --- | --- |
| **MoonBit 为主** | 引擎 `cutoff/*.mbt`、控制台 `webui/*.mbt`、命令行 `cmd/cutoff` 与 MoonBit 示例 `examples/recalc` 都是 MoonBit（`scripts/` 下的构建/验证脚本是 Node/Python）；`moon test --target wasm-gc cutoff` 132 过 / 1 跳过（共 133 条）；页面产物 `web/vendor/*.mjs` 由 `moon build --target js --release` 生成（`scripts/build-web.mjs`）。 |
| **仓库公开** | 本仓库（Apache-2.0），提交自 2026-11-28 连续；每个改动走 Issue → 分支 → PR → 自审合并（如 Issue #15 / PR #16），CI 记录在 Actions。 |
| **能够运行** | `moon add shine-gengar/cutoff`（当前 0.3.53，空目录 `consumer/` 每次 CI 都验证）；`moon run --target wasm-gc examples/recalc`；`node scripts/build-web.mjs && node scripts/serve.mjs`；线上 <https://shine-gengar.github.io/cutoff/>（`node scripts/verify-live.mjs` 6 条断言）；纯前端 [xlsx 模板体检](https://shine-gengar.github.io/cutoff/xlsx-check.html)（独立包 `shine-gengar/xlsx-check`，网页 / MoonBit CLI / Node 一行 CLI / GitHub Action）。 |
| **工作有效（本期实质新增）** | 0.1.0 → 0.3.53 的完整记录在 [`docs/publishing.md`](docs/publishing.md)；范围变化与未完成事项在 [`docs/scope.md`](docs/scope.md)；跨引擎对拍 6000 格一致率 93.6% 与 382 格逐行清单在 [`docs/interop.md`](docs/interop.md) / [`web/disagreements.html`](web/disagreements.html)；性能数字在 [`docs/performance.md`](docs/performance.md)（`moon bench cutoff` 可复跑）；检查实际抓到过的 47 件事在 [`docs/validation.md`](docs/validation.md)；**每一次发布**改了什么 / 为什么 / 代价在 [`CHANGELOG.md`](CHANGELOG.md)。 |
| **开源合规** | Apache-2.0（[`LICENSE`](LICENSE)）；打包产物内含 MoonBit core，随附 [`NOTICE`](NOTICE) 与 `web/NOTICE.txt`、`web/LICENSE.txt`；未移植第三方代码，early cutoff / DFS 染色的参考思想注明在源文件与 [`docs/adr/`](docs/adr/)。 |
| **AI 可解释** | 下面的「AI 使用与验证」写明分工、作者负责的设计决策与验证闭环；外部验证记录、`t-ujiie-g/yxl#142` 维护者互动（未采用）与「外部采用：0（人类）」在 [`docs/adoption.md`](docs/adoption.md)。 |

## 跑起来

需要 MoonBit 工具链（https://www.moonbitlang.com/download/）。**只当库用的话不需要 Node**——Node 只有跑仓库里的页面（`node scripts/build-web.mjs`）与脚本（冒烟、对拍、基准）时才要。

需要 `moonc ≥ 1.0.0-rc3`（CI 在三个平台显式断言该门槛：`scripts/check-moonc-version.mjs`）。本项目在 `moonc v1.0.0-rc3+59b6157b9` / `moon 0.1.20261218` 上实测：wasm-gc / js 双后端 + 默认目标三路 `consumer ok · cutoff 0.3.53`，`moon check --deny-warn` 0 告警，133 条测试（132 过 / 1 跳过）。

作为库使用：`moon add shine-gengar/cutoff`，再在你的 `moon.pkg` 里写一行 `import { "shine-gengar/cutoff/cutoff" @cutoff }`（`moon add` 只写依赖，包导入要自己写）；文档在 https://mooncakes.io/docs/shine-gengar/cutoff 。第一次 `moon add` 会**静默克隆 registry 索引**，冷启动实测 **几十秒到七分钟**（六次样本 29–448 秒，取决于到 GitHub 的链路；包本身只有 898 KB），全程一行输出都没有——不要以为卡死了按 Ctrl+C。

**升级**用 `moon add --upgrade shine-gengar/cutoff`。`moon update` 只刷新索引并重解析，**不会**改动 `moon.mod` 里写死的版本；再跑一次不带参数的 `moon add` 会被拒绕（`already exists, will not update it`）——两种看起来都像升级，实际都不升。

引擎的公开面就是下面十件事，可以直接抄（`cutoff/pkg.generated.mbti` 是完整清单）：

```moonbit
// 1. 建表、写格子、读报告
let sheet = @cutoff.new_sheet(12, 14)
ignore(@cutoff.set_cell(sheet, 0, 0, "40"))
let rep = @cutoff.set_cell(sheet, 1, 0, "=A1*2")   // recomputed / skipped / changed

// 2. 批量写：粘贴一块、一次扫描、一条历史
ignore(@cutoff.set_cells(sheet, [(0, 1, "5"), (1, 1, "=A2*3"), (0, 2, "=SUM(A1:A2)")]))

// 3. 一个公式是怎么算出来的：子表达式 + 各自的值
for step in @cutoff.explain_cell(sheet, 1, 0) {
  println("\{step.text} = \{step.value}")
}

// 4. 环在哪：返回经过这一格的回路，空表示不在环上（只是被环污染）
let ring = @cutoff.cycle_path(sheet, 1, 0)

// 5. 这一格由哪些格算出来：带表头的 cell,text CSV，可重载
let csv = @cutoff.slice_csv(sheet, 1, 0)

// 6. 命名区间：给一块格子起名，公式里直接写它
ignore(@cutoff.set_name(sheet, "预算", 0, 0, 0, 2))   // A1:A3
ignore(@cutoff.set_cell(sheet, 2, 0, "=SUM(预算)"))   // 三个格子之和

// 7. 一次重算的逐格账本：谁被访问、为什么、值变没变、停在哪
let trace = @cutoff.trace_csv(sheet, rep)            // cell,why,value,text,changed,stopped_by

// 8. 为什么这一格被跳过：先把 C1 造成恒等于 5 的格子，再改 A1
ignore(@cutoff.set_cell(sheet, 2, 0, "=A1-A1+5"))
ignore(@cutoff.set_cell(sheet, 3, 0, "=C1+1"))
let rep2 = @cutoff.set_cell(sheet, 0, 0, "41")
let why = @cutoff.cutoff_reason(sheet, rep2, 3, 0)   // D1：停点 C1，value 5

// 9. 读回来：值、它的文本、搜一格、名字、版本——「写进去之后怎么拿出来」
let v = @cutoff.value_at(sheet, 3, 0)                 // Value：VNum / VStr / VBool / VErr / VBlank
let shown = @cutoff.to_text(v)                        // "6"（D1 = C1+1，C1 是 5）；错误给 "#DIV/0!"，空格子给 ""
println(v)                                            // Value 实现了 Show：直接打印/插值得到同一份显示文本
let hits = @cutoff.find_all(sheet, "41", 100)         // 文本或显示值命中，最多 100 个
let names = @cutoff.names_of(sheet)                   // 已定义的名字，数组里的顺序稳定
let ver = @cutoff.version()                           // "0.3.53"

// 10. A1 地址与结构化 trace：不用手算列行号，逐格原因直接是 TraceWhy 枚举
let rep3 = @cutoff.set_a1(sheet, "C1", "=A1*2")
let v3 = @cutoff.value_a1(sheet, "C1")               // 同 value_at(sheet, 2, 0)
for entry in @cutoff.trace_entries(rep3) {
  println("\{entry.cell} \{@cutoff.trace_why_name(entry.why)}")  // entry.why 是 TRoot/TInput/TCutoff/TCycle
}
```

`set_a1(sheet, "C1", "=A1*2")` / `value_a1(sheet, "C1")` 是按 A1 地址读写的便捷入口（等价于 `set_cell(sheet, 2, 0, ...)` / `value_at(sheet, 2, 0)`；无效地址写入不改动并返回空报告、读取返回 `VErr(ERef)`）；`trace_entries(report)` 把一次重算的逐格 trace 作为 `Array[TraceEntry]` 返回（`entry.cell` 是扁平下标，`entry.why` 是 `TraceWhy` 枚举），与 `trace_csv` 是同一份行。

另外几个只读的：`lint_sheet(sheet)` 是静态体检（`fill-break` 块内断行、`off-sheet` 引用出表、`name-shadow` 名字盖住的格子没有一个数字、`name-unused` 名字定义了却没人用；默认 block 模式要求断行上方已有 ≥2 行同形，`--lint-mode=pair` 切回旧相邻行比较，每条 finding 的 `rule` 可配合 `--ignore=RULE`），`sheet_stats(sheet)` 是引擎自己的账本（活矩形数、最忙的列桶、活跃列桶数、累计重算）。非空矩形的范围反查用 `ranges_overlapping(sheet, c1, r1, c2, r2)`：返回依赖矩形与该矩形相交的公式格，按行主序去重。`slice_cells` / `lint_cell` 是它们的单格版本，给每帧重新渲染的页面用。`trace_csv(sheet, report)` 把一次重算的 trace 导成 CSV：每格一行，`why` 是 `root` / `input_changed` / `cutoff` / `cycle`，`changed` 说明这次 sweep 有没有写进新值，`stopped_by` 直接写停点；`cutoff_reason(sheet, report, col, row)` 把同一件事变成结构化答案（停点、公式、值、隔几跳）（ADR-0011）。浏览器/Node 的字符串协议 `cutoff_api` 也补了 `why` 与 `trace`：`why\t3\t0` 返回停点/公式/值/跳数，`trace` 返回同一个 `trace_csv`；`examples/node` 现在直接打印 `why C1 -> B1 (=A1-A1+5, 5, 1 hop)`。trace 有 **512 格上限**，过了就不再记，所以报告自己说清楚：`trace_rows` / `trace_truncated`（`report_json` 与 `why` 也带这两列）告诉你手里的是整次扫描还是它的前 512 格；命令行在 CSV 后面补一句「trace kept 512 of 2016 visited cells」，页面的日志与 toast 写「2016 格（trace 留前 512 格）」——不让一个 512 行的文件冒充一整次扫描。另一半因果是 `error_source(sheet, col, row)`：一个格子手里的错误是它自己算出来的，还是从上游传下来的（哪一个、隔几跳），如果那个源头在环上，连环一起给出（`A1 → B1 → A1`）；字符串协议里是 `cause`。还能问「这一格的公式怎么摊开」与「这一格在不在环上」：`explain\t3\t0` 给每步子表达式与它的值（96 步上限；超了带 `truncated: true`），`cycle\t3\t0` 给回路——不在环上给空数组而不是错误，被环污染也还是空（「在环上」与「被环污染」是两件事，`cycle_path` 一直这么分）。

统一约定：三份 CSV（`csv_from_sheet` / `slice_csv` / `trace_csv`）默认都带表头，表格导出裁到有内容的活跃矩形；需要旧格式时用 `CsvOptions`（`with_header(false)` / `with_full(true)`），命令行对应 `--no-header` / `--full`（`--csv` 打印整表 CSV）。`set_name` 遇到同名会抛 `NameExists` 而不是静默改范围，显式覆盖用 `redefine_name`；`RecalcReport`、`ErrKind` 与 xlsx-check 的 `Issue` 都实现了 `Show`；`letters_of_col` 与 `col_of_letters` 一样返回 `Option`（负列号为 `None`）。

```bash
moon test                    # 132 个测试
moon test --include-skipped  # 133 个测试：多跑一条 nightly 的 50,000 序列收敛测试（cutoff/convergence_wbtest.mbt 的 #skip）
node examples/node/main.mjs   # 同一个引擎在 Node 里跑（无 DOM）
node scripts/build-web.mjs   # 编译成两个 ESM：引擎和页面
node scripts/serve.mjs       # http://127.0.0.1:8787/
```

只看性能数字：`moon bench cutoff`（只测引擎，不需要 Node），或者 `node scripts/bench.mjs`（连页面产物一起）。想验证浏览器里的交互：`node scripts/ui-smoke.mjs`（会用无头浏览器真的点一遍）。想证明同一份引擎不依赖页面：`node examples/node/main.mjs`（Node 直接调用 `web/vendor/cutoff.mjs`，打印 `visited=4 recomputed=2 skipped=2`）。只想要一个最小可运行示例：`moon run examples/recalc`（建一张小表、改一格、打印四个计数，再加上命名区间与「这一格是怎么算出来的」）；想在命令行里改一格：`moon run cmd/cutoff -- A1=40 B1==A1*2 --edit A1=41`；想连命名区间一起试：`moon run cmd/cutoff -- A1=10 B1=20 --name 预算=A1:B1 C1==SUM(预算) --names`；想看一格到底由哪些格算出来：`moon run cmd/cutoff -- A1=2 B1==A1*3 C1==B1+1 D1==SUM(A1:C1) --slice D1`，它把依赖闭包打成带表头的 `cell,text` CSV（排序、可重读；`--no-header` 取消表头，`--csv` 加 `--full` 可导出完整表形），就是一个能拿去复核的子工作簿；想看一次编辑逐格发生了什么：在 `--edit` 后面加 `--trace`，它打出 `cell,why,value,text,changed,stopped_by`——`B1,input_changed,5,=A1-A1+5,no,B1` 这一行就是传播停下的地方，`stopped_by` 直接写停点；想知道哪些公式「跑得对但可疑」：`--lint`（规则 `fill-break` / `off-sheet` / `name-shadow` / `name-unused`；默认 block 模式要求断行上方已有 ≥2 行同形，`--lint-mode=pair` 切回旧相邻行严格模式，`--ignore=RULE` 忽略规则），页面工具栏的「依赖切片」按钮把同一个闭包直接下载下来。

线上版本在 https://shine-gengar.github.io/cutoff/ ，加参数可以直接跑某个场景：
`?demo=invoice`、`?demo=chain&edit=A1=42`（cutoff 演示）、`?demo=grid`（10 万格）。

## 两分钟评审路径

不用装环境。

1. **[首页](https://shine-gengar.github.io/cutoff/)** —— 打开就是 cutoff 链，A1 已被改成 42。右侧应显示 `visited=12 / recomputed=2 / skipped=10`：传播在 B1（`=A1-A1+5`，恒等于 5）处停住，C1…J1 全部灰掉，下面的传播子图就是这一次。不需要点任何按钮。顺手点一下 B1：「求值过程」把它拆成 `(A1-A1)+5`、`(A1-A1)`、`A1`、`A1`、`5` 五行，每行都有值——「恒等于 5」是看出来的，不是我说的。再点工具栏的「传播报告」：下载的 CSV 里 `B1` 那行是 `input_changed,5,=A1-A1+5,no,B1`，`C1` 起是 `cutoff`——「为什么停」被写成了文件，不用信我的描述。
2. **[发票](https://shine-gengar.github.io/cutoff/?demo=invoice)** —— 双击 B2，把 4 改成 40，回车。应看到重算 7 格、值变化 6 格；再点工具栏的「全量重算 vs 增量」，同一格两种算法当场比一次。顺手看工作簿标题里的「渲染写入 N 格」：一次编辑只写变化的那几格。
3. **[10 万格](https://shine-gengar.github.io/cutoff/?demo=grid)** —— 400 × 250 的工作表，双击 D 列数字格（例如 D21）改成 101：只重算 7 格、耗时为 0.1–0.3 ms，DOM 只写 1 格；同一格全量重算是 3–5 ms，倍率 ×18–26。

页面里的计数与耗时全部来自当次调用的返回值，没有预置数据；改坏公式会看到 `#CYCLE!` / `#REF!` 顺着依赖链往下传。

和相邻项目（Excel 兼容引擎、计算切片、单位检查、通用重算库）的分工与重叠写在 [`docs/comparison.md`](docs/comparison.md)（12 个项目的分布图）；本期做了什么、明确没做什么，写在 [`docs/scope.md`](docs/scope.md)。

## 页面也是 MoonBit

`webui/` 是页面本身：状态、渲染、事件、本地存储全在里面（CSV 的编解码已下沉到引擎侧，见 `cutoff/csv.mbt`），编译成 ESM 后由 index.html 引用。`index.html` 只剩下一个 `<div id="app"></div>` 和一行 import，`style.css` 负责样式。

DOM 的调用集中在 `webui/dom.mbt`，三十来条 `extern "js"`，每条一个表达式（拖拽、焦点、滚动、localStorage、下载、FileReader）。再往上没有 JavaScript：表格只在**结构**变化时重建一次（表形状、可见列数、首列），之后每次渲染只写文本、值类型、选中态或依赖高亮真的变了的单元格——每格记住自己上次被画上去的签名——写了几格直接显示在工作簿标题里；事件是挂在 document 上的几个委托处理器，靠 `data-c` / `data-r`、按钮 id 和 `.cell-edit` 这类选择器分发。

页面直接调引擎的函数（`set_cell` 返回 `RecalcReport`，字段直接读；粘贴与填充走批量版 `set_cells`，一批多格只扫一次、只留一条撤销记录），不再经过 JSON 字符串。`web/vendor/cutoff.mjs` 那份带 `cutoff_api` 的产物还在，是给 `scripts/bench.mjs` 和命令行用的。

## MoonBit 运用

这个项目有几处是被工具链直接塑形的，不是“用 MoonBit 写了个算法”：

**一份内核，两个后端。** 同一份 `cutoff/` 既编成 wasm-gc 也编成 JavaScript：`moon test --target wasm-gc` 跑在 wasm-gc 上，`moon test --target js` 跑在页面用的那个后端上，两边是同一批测试（`webui` 声明了 `supported_targets = "+js"`，所以 wasm-gc 那一路只编引擎）。引擎不碰 DOM，所以两条路都通；页面只能用 js 后端，是因为它需要 `extern "js"`。

**页面里没有一行手写 JavaScript。** `webui/` 全是 MoonBit：状态、渲染、事件分发、本地存储。浏览器 API 集中在 `webui/dom.mbt` 的三十来条绑定里，每条都是一个表达式的 `extern "js"`（`el.innerHTML = html`、`localStorage.getItem`、`el.setSelectionRange(n, n)`…），再往上一层就只剩 MoonBit 了。

**编译器的平台差异，改了产物的校验方式。** MoonBit 编译器在 Windows 和 Linux 上对个别浮点字面量（`util.mbt` 里 `fmt_num` 的 `1e+308`）的输出写法不同，所以“同一份源码 ⇒ 同一份字节”在 CI 上不成立，`web/vendor/*.mjs` 不能按字节比对。现在的做法是：构建时把参与编译的源码（`cutoff/**.mbt`、`webui/**.mbt`、`moon.mod`、`build-web.mjs`）的 sha256 前 16 位写进产物头部的 `source-hash`，`scripts/check-bundles.mjs` 重算并比对。它挡的是“改了 `.mbt` 忘了重建”，这比字节比对更贴近真正会出的事。

**数字格式化自己做。** `util.mbt` 的 `fmt_num` / `parse_num` 和 JSON 拼接都是手写的，不依赖宿主的浮点打印；否则同一份代码在 wasm-gc 和 JS 上可能打出不同的字符串，差分对拍会因为这些噪声失败。

## 页面里有什么

左边是表格，点格子，在公式栏里改内容，回车提交；也可以双击格子直接在格子里改，`Enter` 提交、`Esc` 取消、`Tab` 提交并右移，`Del` 清空（选中一块就清一块），`Ctrl+Z` / `Ctrl+Y` 撤销与重做。列多的时候下面有一条横向滚动条，10 万格那个场景可以拖到 I 到 X 的公式列。工具栏的「查找」框回车即搜：它同时匹配**文本**和**显示值**（找 `80` 能命中 `=A1*2`），命中格画琥珀色内框，toast 告诉你几格、并跳到第一格。

剪贴板按电子表格的方式工作：`Ctrl+C` 把选区写成制表符分隔的文本，`Ctrl+V` 把一块（Excel / Numbers / 浏览器里复制来的都行）落在当前格子开始的位置，行按换行、列按制表符拆。选区右下角有一个小方块，拖到目标行或列就完成一次**填充**：源块循环复制，公式里的 A1 引用按位移平移（`=F1*2` 往下拖一行就是 `=F2*2`）。填充与粘贴都是一次编辑，所以 `Ctrl+Z` 一次就把整块改回去。

右边还有一栏「求值过程」：选中公式格，它把公式拆成子表达式，每个子表达式后面写着它算出来的值——`B2*C2` 得 238.8，下面缩进两行是 `B2` 12 与 `C2` 19.9。区间不硬凑一个值：`SUM(D2:D6)` 那行写着 3022.8，它下面那条 `D2:D6` 写「（区间）」，因为一条区间本身没有值，给它编一个才是不诚实。这一栏不是第二套求值器：每个数字都来自引擎的 `eval_ast` 对被拆出的子表达式再算一次，而求值是没有副作用的全函数，同一个子表达式算两遍不会有两个答案——`cutoff/explain.mbt` 末尾那条测试就是拿这句话当断言。

选中一个格子时，表格里会同时标出它的直接输入（蓝框）和直接下游（橙框）——不用切到右边的图，就能在格子之间看见依赖。

右边四个数字是本次重算的结果：重算了几个、跳过几个、受影响几个、值真正变了几个。下面的图是这次重算碰到的格子之间的关系，黄色是触发的那一格，蓝色是因为输入变了而重算的，灰色虚线是被 cutoff 掉的。再往下是选中格子的上游依赖链。工具栏的「传播报告」把这一次重算的逐格账本下载成 CSV，旁边的「传播报告 HTML」把同一次重算导成**单文件离线页面**（计数 + 内嵌 SVG 子图 + 逐格 trace；`trace_html(sheet, report)`，命令行 `--html` 打印同一份）：`B1,input_changed,5,=A1-A1+5,no,B1` 说明它重算了但值没变，紧接着的 `C1,cutoff,...,B1` 说明传播就停在这儿。右侧的「为什么」面板把同一件事写成一句话：选中 C1，它说「上游 B1 重算后仍是 5（`=A1-A1+5`），传播在那里停住」；工具栏的「回放传播」按 trace 顺序逐格亮起，2 格重算、10 格变灰，最后停在 B1。刚载入一张表时（整表重算）它不会编一个停点，而是直说「整表重算（每个公式都算了一遍），没有传播停点」——0.3.11 修的：之前它把「重算了但值没变」读成停点，可整表重算根本没有跳过任何格子。

内容会自动存到浏览器本地，刷新不丢；工具栏可以导出 CSV（带 `A,B,C…` 表头，并裁到有内容的活跃矩形），也可以导入一个 CSV 当新工作表用（导入会自动跳过这行表头）。

顶部几个按钮用来造错误：循环引用、引用越界、除以零、公式写错。错误会顺着依赖链往下传，能直接看到哪些格子变红。

图上的节点来自引擎返回的 trace，边来自引擎的依赖表，计数也是引擎算完给的。页面没有写死的数据，不然截图好看但没法解释。

## 引擎怎么做的

三个地方花了时间。

**区间依赖不展开成边。** `=SUM(A1:A1000)` 如果按"每个被引用的格子一条边"来存，就是一千条；几百个汇总公式就是几十万条，改一格时光找依赖就要扫全表。这里存的是矩形 `{目标格, c1, r1, c2, r2}`，再建两个方向的索引：`col_tree`（外层列跨度 treap + 每个列节点的行区间树，矩形只存一次）回答"改了这个格子，哪些矩形覆盖到我"，`ranges_of[cell]`（侵入式槽位链表）回答"重算这个格子，我要读哪些矩形"。少任何一个，另一头就退化成扫全部矩形。第一版只做了前者，是写测试的时候补上后者的。

代价是前驱方向仍然要展开：`SUM` 终归得把那一千个格子读一遍。省掉的是依赖边的数量，不是读取的数据量。

**环用 DFS 染色找，不另做拓扑排序。** 重算时只在受影响的子图上走一次 DFS，栈就是当前路径，碰到栈里的节点就是环，把这一段标成 `#CYCLE!`。后序出来的顺序天然前驱在前，不用再排一遍。

环还会往下游传：用到了环的格子也报 `#CYCLE!`。这不是图省事。如果只标环上那几个格子，下游会拿着一个算了一半的值继续算，结果和朴素实现对不上。多个错误同时出现时谁优先，需要一个统一规则，这条就是规则。

**值没变就停止传播。** 每个格子算完和旧值比一下，一样就不标记变化，下游全部跳过。Salsa 和 Bazel 里这叫 early cutoff，在表格上很直观：`B1 = A1-A1+5` 恒等于 5，改 A1 之后 `visited` 是 12，真正重算的只有 2 个。

## 测试

解析、求值、地址换算、引擎行为各有单测。主要的防线是差分测试：随机生成工作表和编辑序列，每次编辑后拿引擎和一份朴素实现逐格比对，值、错误、空都要一致。朴素实现不用图也不用 cutoff，就是反复扫"前驱都算完了吗"，直到不再变化。

页面这边有一个冒烟测试 `scripts/ui-smoke.mjs`：通过 DevTools 协议驱动无头 Chrome，真的去双击格子、按 Enter/Esc/Del、导出 CSV、刷新页面看工作簿有没有恢复，70 项断言。

CI 跑 `moon check --deny-warn`、`moon fmt`、两个后端的测试、JS 产物构建、`moon bench` 和 `scripts/bench.mjs`，三个系统各跑一遍；浏览器冒烟测试单开一个 job 跑在 Ubuntu 上；跨引擎对拍一个 job；「空目录里 `moon add` 再跑一遍」的消费方检查（`consumer/`）一个 job。

`web/vendor/*.mjs` 是提交进仓库的产物。CI 不比对字节（MoonBit 编译器在两个平台上对个别浮点字面量的写法不同），而是校验每个产物头部记录的 `source-hash` 与当前源码一致，防止改了 `.mbt` 忘了重建。

这套测试抓出过三个 bug：反向区间没归一化导致环漏检、环没有向下游污染、跨代重算丢了环状态。

## 性能

`node scripts/bench.mjs`，这台机器上（Windows，Node 24，`--target js --release`）。每个数字量的是哪一段、为什么有些场景反而更慢，见 [`docs/performance.md`](docs/performance.md)：

| 场景 | 单次编辑 | 全量重算 |
| --- | --- | --- |
| 发票 12×14，40 个非空格 | 重算 7 格，0.4–1.0 ms | 40 格，约 0.5 ms |
| cutoff 链 12×6 | 重算 2 格，跳过 10 格 | — |
| 10 万格，6016 个非空格 | 重算 7 格，0.11–0.26 ms | 6016 格，2.9–5.0 ms |
| 深链 5000 格（A1 → A5000） | 5000 格全重算，16 ms | 2.6 ms |
| 单输入 5000 个消费者（A1 → B1..B5000） | 5001 格全重算，8.4 ms | 1.6 ms |

小表上增量没有优势，固定开销占大头。10 万格那个场景倍率在 18 到 26 倍之间，换台机器会变。

最后两行是最坏情况：改动的影响面就是整张表，增量除了重算还要记账（受影响集合、拓扑序、trace），所以比全量还慢。这说明增量计算的收益来自**局部性**——改一个格子只影响几十个格子时才划算；影响面等于全表时，直接全量重算更省。把这条写出来比藏起来有用，scripts/bench.mjs 里可以直接复现。

还有一笔账不在上面那张表里：改一个格子，引擎要先把上一条公式留下的依赖摘干净。区间依赖存成矩形，两个索引存的都是矩形的槽位号，所以「摘掉一条矩形」曾经要扫全表再重建两个索引——一次按键的成本是 O(整张表)，和这次编辑本身无关。现在摘除只按这个格子自己拥有的矩形计费，并在 0.3.32 改成直接删除 + 槽位复用（没有墓碑与压缩）：从 287 µs 降到 8.3 µs，从空表装 2000 条矩形从 840 ms 降到 5.4 ms；宽 100 列的矩形装入 6.1–6.6 ms → 3.6 ms。改前/改后各是怎么量的、哪一列可以用 `moon bench` 复现，见 [`docs/performance.md`](docs/performance.md) 与 [ADR-0012](docs/adr/0012-2d-interval-tree-and-direct-deletion.md)；决策本身见 [`docs/adr/0009`](docs/adr/0009-tombstoned-rectangles.md)。

两个关于口径的说明，免得数字看起来太漂亮：全量重算会连字面量一起重算，这是"完全不跟踪依赖"的实际成本；页面上的耗时只计引擎那一段（`apply_cell` 在 `refresh_all` 之前就停表），不含 DOM——这一项是偏乐观的。DOM 那侧也不必猜：工作簿标题里写着「渲染写入 N 格」，就是上一次渲染真正写过的格子数。表格不再每次重建：结构不变时只写文本或样式变了的格子，10 万格场景改一格写 1 格，之前是 3000 格。

![10 万格](https://shine-gengar.github.io/cutoff/grid.png)

## xlsx 模板体检（独立包 `shine-gengar/xlsx-check`）

引擎本身不做 xlsx I/O；**xlsx 模板体检是一个独立作品**：独立包 `shine-gengar/xlsx-check`（独立 `moon.mod`，依赖 `mbtexcel` + 已发布的 Cutoff），不在引擎发布包依赖图里（根 `.moonignore` 排除 `tools/`）。它把「读真 xlsx → Cutoff 全量/增量重算 → 体检与解释传播停点」做成这些入口：

- **纯前端网页版**：<https://shine-gengar.github.io/cutoff/xlsx-check.html> —— 把 `.xlsx` 拖进浏览器，本地完成解析与重算（支持多工作表、跨表引用与 `INDEX`/`MATCH`），输出概览、报告与 CSV/JSON 下载，文件不上传；
- **MoonBit CLI**（`tools/xlsx-check/`）：输出 `report.md`、`cells.csv`、`lint.csv`、`errors.csv`、`summary.json`、`trace.csv` 与 `slice_<CELL>.csv`，退出码 0 通过 / 1 体检发现问题 / 2 用法或读取失败；
- **Node 一行 CLI（不需要 MoonBit 工具链）**：**Release 单文件（推荐，无需 clone）**：`curl -fsSLO https://github.com/shine-gengar/cutoff/releases/latest/download/xlsx-check.mjs && node xlsx-check.mjs 模板.xlsx`（由 `node scripts/build-xlsx-cli.mjs` 从同一份网页 bundle 生成、CI 实测，约 4.2 MB）；**仓库内副本（需 clone 仓库）**：仓库根目录 `node bin/xlsx-check.mjs 模板.xlsx [选项]`（复用网页同一份 `web/vendor/xlsx-check.mjs`，`package.json` 注册 `xlsx-check`；根 `.moonignore` 排除 `bin/` 与 `web/`，脚本不在 mooncakes 包里），选项、退出码与产物与 MoonBit CLI 相同；
- **复合 GitHub Action**：`uses: shine-gengar/cutoff/tools/xlsx-check@main`，输入 `xlsx` / `args` / `out` / `soft`，输出 `report` / `summary`；
- **作为库使用**：`moon add shine-gengar/xlsx-check` 后导入 `shine-gengar/xlsx-check/core`（`check_bytes` 会 `raise ToolError`，需要 `try ... catch { @xlsxcheck.Failure(msg) => ... }`）；`CheckOptions` 用 `CheckOptions::default()` 加 `with_edits` / `with_slices` / `with_all_sheets` 等 builder 构造，只要问题清单用 `check_issues(...) -> Array[Issue]`，`result.status` 是 `Status` 枚举（`Status::Pass` / `Status::Fail`）；示例用 `moonbitlang/x/fs` 读文件，还要 `moon add moonbitlang/x`。`core` 库支持 **native / js / wasm**（可嵌进服务端批量体检；CI 每轮跑 `moon check --target native ./core` 与 `moon check --target wasm ./core`，实测日志见 [`tools/xlsx-check/README.md`](tools/xlsx-check/README.md)），CLI、示例与网页 bundle 限 js。完整可编译示例在 [`tools/xlsx-check/examples/consumer/`](tools/xlsx-check/examples/consumer/) 与 [`tools/xlsx-check/README.md`](tools/xlsx-check/README.md)。

**后端边界**：`xlsx-check` 的 `core/` 库支持 **native / js / wasm**（`mbtexcel@0.4.1` 声明 `supported_targets = "native+js+wasm"`）；**wasm-gc 暂不支持**（`mbtexcel` 的声明里没有 `wasm-gc`；把 `core` 的声明加上 `wasm-gc` 后，`moon check --target wasm-gc` 仍会报依赖图不支持；这是上游限制，不是检查器代码）。工具 CLI、`examples/consumer/` 与浏览器 bundle 目前声明 `supported_targets = "+js"`（请用 `--target js` 或 `node bin/xlsx-check.mjs`）。引擎包 `shine-gengar/cutoff` 本身仍同时支持 wasm-gc 与 js。

真实模板案例：`fixtures/budget-template.xlsx`（2 工作表、47 单元格、共享公式、命名区间、日期样式、合并单元格）**通过（0 问题）**；`fixtures/sample.xlsx` 检出 **6 项问题**（1 lint + 1 解析错误 + 4 错误值/环；`--lint-mode=pair` 可复现旧的 4 lint / 9 项），加 `--edit A1=150 --trace --slice D1` 展示增量重算（`recomputed=9 / skipped=1`）与传播停在 `B1`；`fixtures/multisheet-template.xlsx`（3 工作表、跨表引用、工作簿/局部命名区间、`INDEX`/`MATCH`）在 `--sheet Summary` 与 `--all-sheets` 下均**通过（0 问题）**。

```bash
cd tools/xlsx-check
moon run --target js . -- fixtures/sample.xlsx --edit A1=150 --trace --slice D1 --out out/
moon run --target js . -- fixtures/multisheet-template.xlsx --all-sheets
# 不需要 MoonBit 工具链，也不需要 clone：Release 单文件 `xlsx-check.mjs`
curl -fsSLO https://github.com/shine-gengar/cutoff/releases/latest/download/xlsx-check.mjs
node xlsx-check.mjs tools/xlsx-check/fixtures/sample.xlsx --edit A1=150 --trace --slice D1 --out out/
# 仓库内副本（需 clone 仓库；包内不含 bin/ 与 web/vendor/）
node bin/xlsx-check.mjs tools/xlsx-check/fixtures/sample.xlsx --edit A1=150 --trace --slice D1 --out out/
```

细节、方言归一化（`$A$1`、小写坐标、命名区间、共享公式、数组公式/数据表检测、日期显示与边界）见 [`tools/xlsx-check/README.md`](tools/xlsx-check/README.md)。

## 没做的

不做协同编辑、xlsx 导入导出、图表、条件格式、迭代计算、移动端——窄屏会自动减少可见列数（最少 4 列），但这不是一个移动端产品。xlsx 读取不在内核里，而在独立包 [`shine-gengar/xlsx-check`](https://mooncakes.io/docs/shine-gengar/xlsx-check)（源码 [`tools/xlsx-check/`](tools/xlsx-check/README.md)，通过 `mbtexcel`）里，不属于已发布的引擎包。

公式语言是个子集：四则、比较、字符串、`A1:B3` 区间，44 个函数（SUM、AVERAGE、MIN、MAX、COUNT、COUNTA、SUMIF、SUMIFS、COUNTIF、COUNTIFS、AVERAGEIF、PRODUCT、MEDIAN、IF、IFERROR、AND、OR、NOT、ISERROR、ISBLANK、ISNUMBER、ISTEXT、ABS、ROUND、ROUNDUP、ROUNDDOWN、TRUNC、INT、MOD、POWER、SQRT、CHOOSE、FIND、SUBSTITUTE、LEN、LEFT、RIGHT、MID、UPPER、LOWER、TRIM、CONCAT、INDEX、MATCH；`AVG` 是 `AVERAGE` 的别名）。三条语义约定写下来而不是让人猜：`SUMIF`/`COUNTIF` 的判据只在同一类型里比较，异类型的格只满足 `<>`；`""` 数空格、`0` 数零；文本函数只转 ASCII，`LEN`/`LEFT`/`MID` 按 UTF-16 码元计数。`^` 的指数限定为整数且不超过 64（`POWER` 走同一条路径，限制一样）；`ROUND` 走 IEEE-754，`ROUND(2.345,2)` 得 2.34 而不是 2.35，这是浮点表示决定的，测试里用的都是能精确表示的输入。`MATCH` 找不到时返回第 8 类错误 `#N/A`（随 0.3.48 新增）；`INDEX` 只做标量形式，二维区间必须同时给行、列两个下标。

区间索引是列/行两级区间树（外层按 `(c1, c2)` 分组列跨度、`max_c2` 剪枝，内层按 `(r1, r2)` 分组行区间、`max_end` 剪枝；矩形只存一次），再加目标格侵入式链表；点查询与矩形交叠查询（`ranges_overlapping`）都是 O(log 列 × log 行 + k)，删除直接回收空节点与槽位；每次编辑的扫描复用 `Sheet` 上的 `sweep_*` 暂存数组（受影响集合、BFS 队列、DFS 栈/游标与每节点依赖），不再逐次分配（0.3.34），设计写在 ADR-0012 / ADR-0008。

页面一次只渲染最多 12 列（窄屏按宽度递减，最少 4 列，横向滚动条负责移动窗口），所以单元格宽度是按面板宽度算的，不是每列固定像素。列数超过 12 时表格不会横向溢出，滚动条在表格下方单独一条。

## 目录

```
仓库根
├── cutoff/              引擎
│   ├── util.mbt         字符串、数字格式化、JSON 拼接
│   ├── value.mbt        值和错误码
│   ├── lexer.mbt        词法
│   ├── parser.mbt       Pratt 解析
│   ├── ast.mbt          AST
│   ├── eval.mbt         求值
│   ├── functions.mbt    文本、统计与其余函数
│   ├── criteria.mbt     SUMIF/COUNTIF 判据
│   ├── refs.mbt         A1 <-> (col, row)
│   ├── engine.mbt       表模型、报告类型、依赖边与访问器
│   ├── range_index.mbt  两级区间树、槽位与点/交叠查询
│   ├── install.mbt      解析与单元格安装
│   ├── propagate.mbt    受影响集合、环标记、DFS 序
│   ├── sweep.mbt        sweep、编辑/重算入口、SUM(range) 快路径
│   ├── queries.mbt      前驱/后继、环、find、provenance
│   ├── oracle.mbt       朴素实现、随机语料
│   ├── demo.mbt         三个场景
│   ├── api.mbt          浏览器协议
│   ├── csv.mbt          CSV 导入导出
│   └── *_wbtest.mbt     测试
├── webui/               页面源码：状态/编辑(main)、动作(actions)、输入(input)、启动(boot)、渲染(view)、面板(panels)、DOM 绑定
├── web/                 页面产物：index.html、interop.html、disagreements.html、judge.html、xlsx-check.html、style.css、vendor/*.mjs
├── examples/            最小可运行示例（recalc）与 Node 消费者（node）
├── cmd/cutoff/          命令行：读 NAME=TEXT，打印同样的报告
├── tools/xlsx-check/    独立包 shine-gengar/xlsx-check：mbtexcel 读 xlsx → Cutoff 体检/切片/trace（不进发布包）
├── bin/xlsx-check.mjs   Node 一行 CLI（复用 web/vendor/xlsx-check.mjs，不需要 MoonBit 工具链；不进发布包）
├── scripts/             build-web / build-xlsx-web / build-xlsx-cli / serve / bench / bench-gate
├── interop/             跟 mooncalc 对拍的模板（不进发布包，见 docs/interop.md）
└── docs/                截图、设计说明、决策记录（adr/）、对比、本期范围、对拍结果、检查记录
```

核心引擎约 8,800 行、页面约 3,400 行（都是 `.mbt`，另有约 2,300 行测试），构建与验证脚本约 2,600 行。

## AI 使用与验证

这个项目是在 AI 辅助下完成的。规则要求「AI 必须可解释」，所以把用了什么、怎么验证的写在这里，而不是等评审来问。

**AI 参与了什么**

- 代码：引擎与页面的大部分代码由 AI 起草，作者逐行读过、改过、跑过；
- 测试：差分对拍、模糊测试、浏览器冒烟的脚本由 AI 起草；
- 文档：README、设计说明与申报材料（报名表里那份，不在本仓库）的初稿由 AI 起草，其中的数字全部来自实际运行。

**作者负责什么**

- 设计决策：为什么把区间存成矩形而不是逐格边、为什么用代际号标记、摘掉的矩形怎么直接删除并复用槽位，见 [`docs/adr/`](docs/adr/)（12 条决策记录，每条都写了代价）与 [`docs/design.md`](docs/design.md)；
- 验证：每次改动都跑 `moon test`、差分对拍和浏览器冒烟；README 顶部的 GIF 是脚本驱动真实页面录的，不是画的（`scripts/make-demo-gif.mjs` 用 Node，`scripts/make-demo-gif.py` 用 Playwright——两个都真的双击、敲键盘；`scripts/shots.py` 不需要 Node，只能落在 URL 状态上，用来重截 `og.png` 与静态截图）；
- 取舍：哪些不做、哪些场景会变慢，写在 [`docs/adr/0008`](docs/adr/0008-known-limits-and-where-to-change.md)。

**怎么验证 AI 写的代码**

- 132 个 MoonBit 测试（`moon test` 默认 132；另有 1 条 `#skip("nightly only: moon test --target wasm-gc cutoff --include-skipped")` 的 50,000 条确定性编辑序列收敛测试，用 `moon test --include-skipped` 运行，共 133）。核心是差分对拍：随机工作表 × 随机编辑，与一个全量重算的朴素实现逐格比较，剪枝写错会立刻变成值不一致（其中 100,000 轮是固定种子随机编辑）；另有 10,000 条随机编辑序列的**收敛性**测试（任意增量编辑序列之后 `recompute_all` 必须逐格等于增量状态）与每次编辑的**计数不变量**（`recomputed + skipped == visited`，`changed` 等于前后值真正变化的格数）；另有 CSV 往返、数字格式化往返（含随机值与指数量级）、恶意输入（越界坐标、坏公式、溢出数字）仍与朴素实现逐格一致、表格尺寸上限的边界，以及批量写入只扫一次、填充时公式的相对引用怎么平移、求值过程与引擎自己的答案一致、0.1.8 新增的 12 个函数、0.3.48 新增的 INDEX/MATCH 与 #N/A 各自的语义、依赖切片与它的 CSV 转义、传播报告的排序与转义、cutoff_reason 的停点与跳数、静态体检的四条规则（`fill-break` / `off-sheet` / `name-shadow` / `name-unused`，含 block/pair 模式与规则忽略；单格与全表两条路径给同样的答案）、trace 的上限（512 格截断时报告自己会标记）、`visited` 恰好等于闭包（随机编辑下与一个朴素闭包逐次比对，多算一格就红）、`error_source` 的三种溯源（自己算的 / 上游传来的 / 环上的，环要给出环路）；
- 100,000 条随机字符串喂给解析器，只允许「解析成功」或「带位置的解析错误」，不允许 panic；另外覆盖 2000 层括号嵌套（返回 `#PARSE!` 而不是爆栈）和 500 项求和；
- 70 项浏览器冒烟测试跑在真实浏览器里：双击、回车、Esc、Delete（含整块清空）、拖拽框选、Ctrl+C 复制、Ctrl+V 粘贴一块（制表符分隔）、拖右下角手柄填充（相对引用随位移平移）、依赖切片按钮真的下载一个 CSV 且内容是那一格的闭包、把切片载入成新表后地址不变而其余格子消失、传播报告按钮真的下载一次 sweep 的逐格 CSV、选中灰格时「为什么」面板点名停点、整表重算时它直说没有停点、回放按 trace 走完并停在计数器上、循环引用时环上的格子被虚线框出而下游不框、撤销/重做、依赖高亮、CSV 导出、刷新恢复、10 万格里的横向滚动（含滚动期间的帧间隔）；四条断言盯着页面上那几个数字，两条盯着页脚，三条盯着 430px 的窄窗口，九条盯着粘贴与填充（含「一次撤销改回一整块」），两条盯着「求值过程」，四条盯着传播报告与回放，三条盯着环与引擎自检，两条盯着 382 行分歧清单页，一条盯着 10 万格时报告自报 trace 上限，一条盯着环下游格子的错误溯源；另外 `node scripts/verify-live.mjs` 对**线上站点**直接打 6 条断言（版本、为什么、两条协议命令、两个报告页），`node scripts/bench.mjs --check` 把 5 组**计数**（40 / 12 / 6016 / 5000 / 5001）当门禁跑在 CI 里——这两条守的是「增量只碰该碰的」，不是速度；
- 三平台 CI 各跑一遍，浏览器测试单开一个 job；
- 性能数字由 `moon bench cutoff` 与 `scripts/bench.mjs` 现场跑出来，README 的性能表就是它们的输出；前者只测引擎，不需要 Node。
- **跨引擎对拍**：同一批 6000 次求值同时交给本引擎和 `buguoshixc/mooncalc`，语料里一个环都没有（引用只指向更早的格子），一致率 93.6%；剩下的差异按四类登记：比较里的强转、数字转文本的精度、`<>` 判据、以及同一个拒绝两个错误名；「一方是值、一方是错误」的 238 格还按谁先拒绝再分了一次桶。结果与分类在 [`docs/interop.md`](docs/interop.md)；给评审看的是同一份报告的页面版 [`web/interop.html`](web/interop.html)，线上入口在首页页脚；382 格逐行清单在 [`web/disagreements.html`](web/disagreements.html)，可按类别 / 函数 / 格筛。CI 的 `interop` job 现在把报告里每个数字（一致 / 近似 / 数值 / 文本 / 错误名 / 形状 / 每一个分歧过的函数）与 harness 里记录的一行比对，动一个就红——守的不是一致率，是「记录过的差异不许悄悄变」。0.1.8 新增的 12 个函数**不混进这份语料**（会让已引用的数字失去意义），而是另开一份 40 张表 × 20 格的第二语料，0.2.0 又加了四个（`CHOOSE`/`FIND`/`SUBSTITUTE`/`SQRT`），一致率 96.7%；再一份 400 格的第三语料覆盖另外八个从来没量过的函数（`ABS`/`INT`/`LEN`/`CONCAT`/`AND`/`OR`/`NOT`/`IFERROR`），一致率 93.2%，逐例归因后 27 格摊成三件事：13 格是同一个残缺公式的两个名字、12 格是已登记的三个决定、2 格 Excel 站在我们这边；上一轮曾多出 3 格（`AND`/`OR` 里的空格子）加 2 格下游，**0.2.1 按 Excel 的忽略规则改掉，分歧 32 → 27**。三份各自一行记录、各自一道门禁——而且守的是**逐条**：每个函数的分歧数都在记录里，某个函数从 0 变 1 也会红。
- **这套检查实际抓到过什么**：47 条，写在 [`docs/validation.md`](docs/validation.md)（症状 / 谁先抓到 / 现在由谁守着）。

**边界**

解释不清楚的代码不会留在仓库里。设计上明知会慢的场景写在 [`docs/adr/0008`](docs/adr/0008-known-limits-and-where-to-change.md)，包括「改动的影响面等于全表时，增量反而比全量慢」。

## 许可与第三方组件

本项目代码使用 Apache-2.0。引擎和页面都是自己写的，没有移植第三方代码；early cutoff 的思路来自 Salsa 和 Bazel，DFS 染色是教科书内容，相关文件里注了出处。

`web/vendor/cutoff.mjs` 与 `web/vendor/ui.mjs` 是 MoonBit 编译器产出的打包文件，内含 MoonBit 核心库的代码（<https://github.com/moonbitlang/core>，Apache-2.0，Copyright International Digital Economy Academy）。因此这两个文件、仓库以及线上站点都随附两样东西：

**许可证正文**（Apache-2.0 第 4(a) 条，接收者要拿到许可证副本）：

- 仓库根的 [`LICENSE`](LICENSE)；
- 构建时复制为 `web/LICENSE.txt`，随网页产物一起发布，线上对应 `/LICENSE.txt`（`.txt` 让浏览器直接显示），页脚有链接。

**上游署名**（第 4(d) 条）：

- 仓库根的 [`NOTICE`](NOTICE)，上游原文原样保留；
- 复制为 `web/NOTICE.txt`，线上对应 `/NOTICE.txt`，页脚有链接；
- 每个打包文件头部有一条注释指向它。

两者都由 `node scripts/build-web.mjs` 在构建时重新同步，不会因为重新生成打包文件而丢失。署名不等于许可证副本：NOTICE 解决归属，LICENSE 解决许可正文，两份都要随产物走。

