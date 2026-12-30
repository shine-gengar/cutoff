# Changelog

Cutoff 的所有发布记录。格式参考 Keep a Changelog；0.y.z 期间次版本号带新能力或行为变化，修订号带修复与验证/文档更新。

每条写三件事：**改了什么**、**为什么**、**代价 / 边界**。更细的发布流程与冷启动笔记在 [`docs/publishing.md`](docs/publishing.md)，范围变化与明确不做的事在 [`docs/scope.md`](docs/scope.md)。

> **版本说明（2026-12）**：`0.3.17`–`0.3.53` 是同一轮性能与验证迭代，绝大多数版本没有公开 API 变化（例外：0.3.25 新增 `trace_html`、0.3.27 新增 `set_cell_untraced` / `set_cells_untraced` / `recompute_all_untraced`、0.3.33 新增 `ranges_overlapping` 并移除恒 0 的 `SheetStats.tombstones`、0.3.39 移除并入 `seen` / `root_gen` 的 `Sheet.state` / `Sheet.changed_gen` 字段并给 `Value` 加 `impl Show`、0.3.50 新增 `set_a1` / `value_a1` / `trace_entries` 并让控制台的 `why` 使用 `TraceWhy` 枚举、0.3.52 把 lint fill-break 收紧为 block 模式并带规则标签/`--ignore`、三份 CSV 默认带表头且表格裁到活跃矩形、`set_name` 重名改抛 `NameExists`（新增 `redefine_name`）、`letters_of_col` 改为 `String?` 并补 `RecalcReport` / `ErrKind` `Show`）。除这些例外，自 `0.3.37` 起 `0.3.x` 公开 API 冻结：后续只做 bug / 性能 / 文档与非破坏性新增，不做破坏性变更；1.0 留待有外部使用后再定。按修订号递增是为了让每个可验证的小步都能单独回滚与发布，而不是项目未定型。

## [0.3.53] - 2026-12-30

**改了什么**

- **0.3.53 发布与仓库快照同步（2026-12-30）**：把下方结构整理正式发布到 mooncakes，发布包与仓库 HEAD 源码同步；`moon.mod` / `version()` 0.3.53；bundle 重打（cutoff/ui source hash `a8ee12f7f6c47abd`；发布包 87 个文件，压缩 350 KB / 解压 898 KB，`moon publish` 200 OK，解包后 `moon check` 通过）；CI 三平台新增 `scripts/check-moonc-version.mjs` 显式断言 `moonc ≥ 1.0.0-rc3`；`NOTICE` 补记 `moonbitlang/x` 在其 `moon.mod` 声明 Apache-2.0（仓库根用 `licenserc.toml` 而非 LICENSE）；README / README.en 的测试数措辞改为「132 过 / 1 跳过（共 133 条）」；`docs/adoption.md` 的 0.3.14 冷启动输出加注为历史记录。
- **xlsx-check 0.1.9（同步 Cutoff 0.3.53 pin）**：`tools/xlsx-check/moon.mod` / `package.json` 升到 0.1.9 并 pin `shine-gengar/cutoff@0.3.53`，bundle 与单文件 Release 重打，发布记录见 `docs/publishing.md`。
- **代码结构整理（无行为变化）**：把 `cutoff/engine.mbt`（3,133 行）按职责拆成 6 个模块：`engine.mbt`（表模型/报告类型/访问器，592 行）、`range_index.mbt`（两级区间树/槽位/查询，828 行）、`install.mbt`（215 行）、`propagate.mbt`（570 行）、`queries.mbt`（347 行）、`sweep.mbt`（590 行）；把 `cutoff/functions.mbt`（1,651 行）拆出 `criteria.mbt`（746 行），`functions.mbt` 余 907 行；把 `webui/main.mbt`（1,833 行）拆成 `main.mbt`（455 行）、`actions.mbt`（641 行）、`input.mbt`（597 行）、`boot.mbt`（147 行），把 `webui/view.mbt`（1,119 行）拆成 `view.mbt`（640 行）与 `panels.mbt`（482 行）；顺手删掉 3 段空的/孤立的 `///|` 文档块。所有模块保持同包可见性，`pkg.generated.mbti` 零 diff；bundle 重打（cutoff/ui source hash `a8ee12f7f6c47abd`）；测试 133 条数量不变。

**为什么**

- 评审与后续维护更容易按职责定位代码：原 `engine.mbt` / `functions.mbt` / `main.mbt` / `view.mbt` 单个文件 1.1k–3.1k 行，阅读成本高；拆分后所有生产 `.mbt` 文件都在 ~900 行以内，文档注释和边界说明留在原声明上。

**代价 / 边界**

- 纯内部重构：无公开 API、行为、错误语义、公式结果、测试数量或性能逻辑变化；已随 `cutoff@0.3.53` / `xlsx-check@0.1.9` 发布，仓库 `web/vendor/*.mjs` 已按新源码重建并通过 source-hash 校验。

## [0.3.52] - 2026-12-28

**改了什么**

- **0.3.52 发布（2026-12-28）**：`moon.mod` / `version()` 0.3.52；bundle 重打（cutoff/ui source hash `f38727bbc1379bc2`；发布包 81 个文件，压缩 343 KB / 解压 890 KB，`moon publish` 200 OK，解包后 `moon check` 通过）；README / README.en / docs / 评委页同步 0.3.52、343 KB / 890 KB，xlsx-check 同步到 0.1.8（见下条）。
- **xlsx-check 0.1.8（同步 Cutoff 0.3.52 pin 与体检改进）**：`tools/xlsx-check/moon.mod` 升到 `shine-gengar/xlsx-check@0.1.8` 并 pin `shine-gengar/cutoff@0.3.52`，`package.json` 0.1.8；工具同步 0.3.52 的 lint block/pair 模式、`LintOptions` / `check_bytes_with_lint` / `check_issues_with_lint` / `xlsx_check_with_lint`、lint 规则标签与 `--lint-mode` / `--ignore`、`lint.csv` 的 `rule` 列、slice CSV 的 `cell,text` 表头、`Issue` / `IssueKind` `Show`，`sample.xlsx` 默认 6 项问题（`--lint-mode=pair` 恢复 9 项）；browser bundle 重打（source hash `8f21af9b48d7c8c0`），单文件 Release `xlsx-check-v0.1.8`（顶部注释内嵌完整 `NOTICE` / `LICENSE`，sha256 `8b77841b7eb09bc6c247518093e85da7b76f24edfa5fd6e4b72ff245893d5e27`，4.23 MB）；从仓库外副本发布：`moon publish --dry-run` 202、`moon publish` 200 OK，包内 29 个文件（压缩 76 KB / 解压 202 KB），解包后 `moon check` 通过。
- **安全与健壮性审计加固（无公开 API 变化）**：引擎 `write_json_string` 与 xlsx-check `json_escape` 转义全部 C0 控制字符（以及 U+2028/U+2029），含控制字符的单元格/工作表名不再破坏 JSON；xlsx-check 报告里的 Markdown 表格/代码围栏做统一转义（反引号、竖线、换行，围栏长度按内容自适应）；引擎 API、xlsx-check 核心三方共用 64 MB 输入上限并在展开公式前拒绝超过 262144 个存储单元格的工作簿；`--out` 写出器拒绝带路径分隔符/盘符冒号的文件名，Node CLI 校验切片单元格坐标；浏览器端 localStorage 恢复限制在引擎 262144 格上限内，名称摘要做 HTML 转义，xlsx 网页对超大文件在读取前报错并清洗下载文件名；`scripts/serve.mjs` 修复畸形 `%` 崩溃、前缀误判导致的目录越界与读取流错误崩溃；复合 Action 拒绝换行注入 `GITHUB_OUTPUT`；工作流补顶层 `permissions: contents: read` 并把第三方 action 固定到提交 SHA，bench-gate 的 SHA 改由环境变量传入；NOTICE 补齐 xlsx-check bundle 内第三方依赖（mbtexcel/ooxml/moonbitlang/x/Milky2018/xml）与三份 bundle 的说明，CI 增加 NOTICE/LICENSE 同步与 mbtexcel 归属检查。改动随 0.3.52 / xlsx-check 0.1.8 发布（最终 bundle 与发布记录见上条）。
- **体检规则收紧与导出约定统一（5 处反馈修复）**：`fill-break` 默认改为 block 模式（断行上方必须有 ≥2 行同形，混合列不再逐行误报），保留 `--lint-mode=pair` 切回旧相邻行比较；`LintFinding` / `LintRow` 增加 `rule` 字段（`fill-break` / `off-sheet` / `name-shadow` / `name-unused`），`lint.csv` 增 `rule` 列，`--ignore=RULE`（可重复、逗号分隔）可忽略规则；xlsx-check 增 `LintOptions`、`check_bytes_with_lint`、`check_issues_with_lint` 与 `xlsx_check_with_lint` 桥接（原 `xlsx_check` 保持 block 默认）；`sample.xlsx` 默认变成 6 项问题（`--lint-mode=pair` 恢复旧 9 项），文档/CI/网页/测试断言同步。`set_name` 遇到同名抛 `NameExists`，新增 `redefine_name` 显式覆盖。三份 CSV（`csv_from_sheet` / `slice_csv` / `trace_csv`）统一默认带表头（grid 用 `A,B,C…` 表头，slice/trace 用原列名），grid 默认裁到活跃矩形；新增 `CsvOptions`（`with_header` / `with_full`）与 CLI `--csv` / `--full` / `--no-header`，网页导入自动跳过 `A,B,C…` 表头；xlsx-check 的 slice CSV 补 `cell,text` 表头。`RecalcReport`、`ErrKind`、xlsx-check `Issue` / `IssueKind` 补 `Show`；`letters_of_col` 改为返回 `String?`（负列号 `None`，与 `col_of_letters` 一致），调用方（demo / webui）同步。测试 131 → 133（132 默认 + 1 nightly），随 0.3.52 / xlsx-check 0.1.8 发布（最终 bundle 与发布记录见上条）。

**为什么**

- 验收前对边界与信任面做一次系统排查：本地服务器与导出文件名、JSON/Markdown 输出、超大/恶意 xlsx、浏览器存储与 DOM、CI 供应链逐个收口，避免把「演示能跑」当成「输入可信」。
- 评审反馈指出的 5 处不一致：lint 文档说「成块复制的公式断行」实现却只比较相邻行（健康混合表也退 1）、同名命名区间静默覆盖、三份 CSV 的表头/裁剪各说各话、报告与错误枚举无法 `Show`、`letters_of_col(-1)` 返回未文档化的 `"#"`。

**代价 / 边界**

- 公开 API、退出码约定（0/1/2）与报告主体格式不变；新增 64 MB 与 262144 存储格上限、以及超大输入提前失败；改动随 0.3.52 发布。
- 行为变化（均已在 README / 工具 README / CHANGELOG 标注）：`csv_from_sheet`、`slice_csv` 默认从无表头/满表变为带表头/活跃矩形（旧格式用 `CsvOptions` 或 `--no-header` / `--full`）；`set_name` 重名从覆盖改为抛 `NameExists`（用 `redefine_name`）；`letters_of_col` 返回类型从 `String` 变为 `String?`（破坏性源码变更，调用方已在本仓库同步）；lint 默认 block 模式不再报告孤立的两行不同公式；`sample.xlsx` 默认问题数 9 → 6。xlsx-check 的 `lint.csv` 增第 3 列 `rule`、`slice_*.csv` 首行增 `cell,text` 表头，报告 lint 表增「规则」列；引擎与工具随 0.3.52 / xlsx-check 0.1.8 发布。

## [0.3.51] - 2026-12-27

**改了什么**

- **0.3.51 文档与验收收尾（2026-12-27）**：README / README.en 补 `moonc ≥ 1.0.0-rc3` 门槛与 rc3 实测（wasm-gc / js 双后端、默认目标三路 `consumer ok · cutoff 0.3.51`、`moon check --deny-warn` 0 告警、131 条测试 130 过 / 1 跳过）；`docs/adoption.md` 增 rc3 复核（rc2 行保留为历史记录）；`docs/validation.md` 两处 127 → 131；`version()` / `moon.mod` 0.3.51，bundle 重打（source hash `e4320107211dc32b`）；发布包 81 个文件，压缩 335 KB / 解压 865 KB，`moon publish` 200 OK，解包后 `moon check` 通过。
- **xlsx-check 0.1.7（同步 Cutoff 0.3.51 pin）**：`tools/xlsx-check/moon.mod` 升到 `shine-gengar/cutoff@0.3.51`，`moon.mod` / `package.json` 0.1.7，browser bundle 重打（source hash `364a02ad47a48a5e`）；单文件 Release `xlsx-check-v0.1.7` 资产已上传（sha256 `d4e43625ba2f5cd86937a65e2851eaff2aea08956f57a72affb14b6148f19d14`，内嵌 NOTICE/LICENSE）；独立包已在 mooncakes 发布（`shine-gengar/xlsx-check@0.1.7`，`moon publish` 200 OK，29 个文件，压缩 72 KB / 解压 187 KB，解包后 `moon check` 通过）。
- **xlsx-check 0.1.2（面向消费者的六处修补）**：文首明确 **CLI/示例/网页限 js 后端**（`mbtexcel` 不支持 wasm-gc，`moon check --target wasm-gc` 会报依赖图不支持；引擎仍双后端）；工具 README 的库示例改为可编译的 `try ... catch { @xlsxcheck.Failure(msg) => ... }` 并补上 `moon add moonbitlang/x`，新增 `examples/consumer/` 完整示例包（CI 构建并运行）；新增不需要 MoonBit 工具链的 Node 一行 CLI `bin/xlsx-check.mjs` + 根 `package.json`（复用 `web/vendor/xlsx-check.mjs`，支持重复 `--edit`/`--slice`，Ubuntu/Windows CI 实测）；根中英文 README、`web/xlsx-check.html` 同步库用法、js 后端边界与 Node CLI，修复评委页遗留的 `v0.3.48` 徽标 → `v0.3.49`；工具 pin 升到 Cutoff `0.3.49`、版本 `0.1.2`，浏览器 bundle 重打（source hash `28c9e9bdc088d679`），根 `.moonignore` 排除 `bin/` 与 `package.json`。独立包已在 mooncakes 发布（`shine-gengar/xlsx-check@0.1.2`，`moon publish` 200 OK，29 个文件含 `examples/consumer/`，解包后 `moon check` 通过）。

**为什么**

- 外部消费者反馈的六个毛边：wasm-gc 不可用却未说明、README 库示例编译不过、库示例还要 `moon add moonbitlang/x`、`preferred_target` 在根模块/示例/README 不一致（0.3.49 已统一为 wasm-gc）、文档残留旧版本号、没有 MoonBit 工具链时缺少一行可跑的 CLI。

**代价 / 边界**

- CLI/示例/网页仍限 js 后端（`mbtexcel` 暂不支持 wasm-gc，未改上游；`core` 库在 0.1.3 起支持 native/js/wasm）；Node CLI 运行的是同一份 js bundle，不是新的实现；引擎 `shine-gengar/cutoff` 0.3.49 的 API、测试数（129）与发布包不变。

- **xlsx-check 0.1.3（复核修补）**：`examples/consumer` 体检有问题时以**退出码 1**退出（之前只有 0/2，照抄搭 CI 门禁会让坏模板静默通过；预算模板仍 0、读取失败 2）；`core/` 的 `supported_targets` 从 `"+js"` 放宽为 `"native+js+wasm"`，CI 增 `moon check --target native ./core` 与 `--target wasm ./core`（wasm-gc 仍缺 `mbtexcel` 上游声明）；更正文档归因：`mbtexcel@0.4.1` 支持 native+js+wasm、只是不支持 wasm-gc，不是「只支持 js」；`web/judge.html` 与中英文 README 首屏补不依赖 GitHub Pages 的入口（mooncakes 文档、60 秒演示脚本、空目录跑发布包），`scripts/verify-live.mjs` 对 503 增加重试；修正 judge 页残留的 `127/127` 为 `129/129`；版本 0.1.3、pin Cutoff 0.3.49、bundle 重打（source hash `3916ef231359e1e0`）。独立包已在 mooncakes 发布（`shine-gengar/xlsx-check@0.1.3`，`moon publish` 200 OK，29 个文件，解包后 `moon check` 通过）。

- **xlsx-check 0.1.4（文档与体量校准）**：明确 Node 一行 CLI `bin/xlsx-check.mjs` 与 `web/vendor/xlsx-check.mjs` 在仓库根目录、被根 `.moonignore` 排除，不随 mooncakes 包发布（使用前需 clone 仓库），同步工具/根中英文 README、`web/xlsx-check.html` 与 CLI 帮助；工具 README 补 native / wasm 的 CI 证据（`moon check --target native ./core`、`--target wasm ./core` 及实测日志）；评委页补 xlsx-check 独立包体量（约 240 KB / 24 个文件、支持 native/js/wasm）；版本 0.1.4、pin Cutoff 0.3.49、bundle 重打（source hash `28db61159b7e032f`）。独立包已在 mooncakes 发布（`shine-gengar/xlsx-check@0.1.4`，`moon publish` 200 OK，29 个文件，解包后 `moon check` 通过）。

- **xlsx-check 0.1.5（评审 API 与 Release 单文件 CLI）**：`CheckOptions::default()` 与 `with_edits` / `with_slices` / `with_all_sheets` / `with_sheet` / `with_trace` / `with_out` / `with_soft`（返回新值、不改原值，原结构体字面量仍可用）；`check_issues(bytes, label, opts) -> Array[Issue]` 只返回问题清单（`IssueKind`：lint / parse_error / error / unsupported / edit；不渲染报告/CSV/JSON 文本）；`CheckResult.status` 从 `String` 改为 `Status` 枚举（`Pass` / `Fail`，`Status::name()` 给出 `"pass"` / `"fail"`）；新增 `scripts/build-xlsx-cli.mjs` 把 `bin/xlsx-check.mjs` 与 `web/vendor/xlsx-check.mjs` 打成单文件 `xlsx-check.mjs`（约 4.1 MB，`bundle source-hash 968c28c141343ced`），作为 GitHub Release 资产发布，README / 根中英文 README / `web/xlsx-check.html` / `web/judge.html` 给出 `curl -fsSLO https://github.com/shine-gengar/cutoff/releases/latest/download/xlsx-check.mjs && node xlsx-check.mjs 模板.xlsx`；工具 README 重写 Node CLI 与库 API 文档、pin 升到 Cutoff `0.3.50`、版本 `0.1.5`、browser bundle 重打（source hash `968c28c141343ced`）；测试 10 → 11（新增 `CheckOptions::default()` / builders / `Status` / `check_issues` 测试），CI 增单文件 CLI 构建与独立运行步骤；`docs/adoption.md` 增 `t-ujiie-g/yxl#142` 互动与四轮外部评审记录。独立包已在 mooncakes 发布（`shine-gengar/xlsx-check@0.1.5`，`moon publish` 200 OK，29 个文件，压缩 71 KB / 解压 186 KB，解包后 `moon check` 通过）；GitHub Release `https://github.com/shine-gengar/cutoff/releases/tag/xlsx-check-v0.1.5` 的 `xlsx-check.mjs` 资产已上传并验证 `releases/latest/download/xlsx-check.mjs` 与本地 sha256 一致且能直接 `node xlsx-check.mjs` 运行。

- **发布后审计修补（Release 资产内嵌许可证与演示断言）**：`scripts/build-xlsx-cli.mjs` 在单文件顶部注释内嵌完整 `NOTICE` 与 `LICENSE`（Apache-2.0 §4(a)/§4(d) 合规；CI 检查这两份文本存在），重新上传同一 Release `xlsx-check-v0.1.5` 的 `xlsx-check.mjs` 并更新 `docs/publishing.md` 的 sha256；修正 `scripts/judge-demo.mjs` 的评委页断言 `326 KB` → `328 KB`（与 0.3.50 实测发布包 328 KB / 849 KB 一致）；`docs/publishing.md` 补 GitHub Release 单文件 CLI 的构建 / 上传 / 验证步骤；`docs/scope.md`、`web/judge.html`、中英文 README 的「外部采用 0」旁补上 `t-ujiie-g/yxl#142` 维护者互动（未采用）的链接；`web/judge-demo.gif` 重新截帧，演示脚本的页面数字断言恢复通过。

- **xlsx-check 0.1.6（修复非 `--soft` 报告自称 `--soft`）**：JS 桥接 `xlsx_check(..., soft)` 补上 `soft` 参数并透传（之前 `webui/api.mbt` 无条件 `with_soft()`，导致单文件/`bin` 在退出码 1 时报告仍写「已指定 `--soft`，仍以 0 退出」）；`bin/xlsx-check.mjs` 与单文件把真实 `soft` 传给桥接，浏览器页面没有退出码、固定传 `false`（报告不再出现那句话）。新增白盒断言（soft 报告文案开/关）与 CI 断言（MoonBit CLI、`bin`、单文件 `--out` 在非 soft 时报告不含 `已指定 --soft`，`--soft` 时含该句；浏览器 smoke 样例报告不含 `已指定 --soft`）；版本 `0.1.6`、package.json `0.1.6`、browser bundle 重打（source hash `08ecc6b7095e1e7e`）。独立包已在 mooncakes 发布（`shine-gengar/xlsx-check@0.1.6`，`moon publish` 200 OK，29 个文件，压缩 72 KB / 解压 187 KB，解包后 `moon check` 通过）；GitHub Release https://github.com/shine-gengar/cutoff/releases/tag/xlsx-check-v0.1.6 的 `xlsx-check.mjs` 资产已上传（sha256 `14f557095404e883c63678cf0fea75a3607af698d6036a973e9bb152553bee0c`，内嵌 NOTICE/LICENSE）。

## [0.3.50] - 2026-12

**改了什么**

- **A1 地址 API 与结构化 trace（非破坏性新增）**：`set_a1(sheet, "C1", "=A1*2")` / `value_a1(sheet, "C1")` 按 A1 地址读写（无效地址写入不改动并返回空报告，读取返回 `VErr(ERef)`）；`trace_entries(report) -> Array[TraceEntry]` 把一次重算的逐格 trace 以结构化 `TraceWhy`（`TRoot` / `TInput` / `TCutoff` / `TCycle`）返回，与 `trace_csv` 同一份行。控制台 `webui/view.mbt` 的 `GNode.why`、「为什么」面板与回放文案（`webui/main.mbt` 的 `replay_caption`）改用 `TraceWhy` 比较而不是字符串比较。
- **性能门禁对齐**：新增 `moon bench` 场景「open and first edit the last row of a 400 x 250 sheet」（2.24 ms；共 41 个场景），`scripts/bench-gate.mjs` 的机器无关门禁从 `open a 400 x 250 sheet` / `allocate 100000 Int32`（实测 0.025、上限 1.0，约 40× 冗余）换成 open+末行首次编辑/alloc（实测约 11.6、上限 20）。
- **文档测试数对齐**：`moon test` 默认 130 条（`--include-skipped` 额外跑 `cutoff/convergence_wbtest.mbt` 的 nightly 50,000 序列收敛测试，共 131）；README / onepager / judge 页 / CI 门禁统一写 130，并写明那条 `#skip("nightly only: …")` 测试。发布包 0.3.50 为 81 文件 / 压缩 328 KB / 解压 849 KB。

**为什么**

- 外部评审指出按 A1 地址读写与结构化 `why` 更顺手（`status: String`、字符串 `why` 同样该是枚举）；0.3.49 的 open/alloc 门禁余量太大、抓不到真实退化；README 写 129 个测试而 CI 打印 130，是因为 nightly 收敛测试的 `#skip` 让数字差了一条。

**代价 / 边界**

- 只做非破坏性新增，引擎语义与 130 条默认测试的判定不变；A1 地址 API 复用 `parse_cell_name`，无效输入不抛错；`trace_entries` 复制 trace 数组（与 `trace_records` 上限一致，最多 512 行）；open+末行首次编辑门禁的 20× 上限是机器无关的粗粒度界限，其余场景仍走同机同轮 15% 回归对比。

## [0.3.49] - 2026-12

**改了什么**

- **xlsx-check 0.1.1（独立包，多工作表 + INDEX/MATCH）**：`tools/xlsx-check` 把全部工作表按列偏移铺成一张虚拟 Cutoff 表（`Sheet2!A1`、`'My Sheet'!B2:C3`、跨表范围、工作簿级/工作表局部命名区间与跨表环都真正求值），错误来源/环/切片/trace 映射回 `Sheet!A1` 标签；新增 `--all-sheets`（CLI / `CheckOptions.all_sheets` / 浏览器「检查全部工作表」复选框）合并报告、CSV 多一列 `sheet`、`summary.json` 带 `sheets` 数组；新增多工作表 fixture `multisheet-template.xlsx`（3 表、15 单元格，跨表 + `INDEX`/`MATCH` 通过）；测试 8 → 10 条、浏览器冒烟 11 → 14 条；工具 pin 同步到 Cutoff `0.3.48`、版本 0.1.1；浏览器 bundle 重打（source hash `1df0e6c93affcfb1`），根 README/评委页补上多工作表与 `INDEX`/`MATCH` 案例。独立包已在 mooncakes 发布（`shine-gengar/xlsx-check@0.1.1`，`moon publish` 200 OK，26 个文件，解包后 `moon check` 通过）。

- **偏好后端统一**：根 `moon.mod` 的 `preferred_target` 从 `js` 改为 `wasm-gc`，与 `consumer/moon.mod.in` 和 README 的 `--target wasm-gc` 一致（只是消费默认偏好；引擎与包本身仍双后端，无 API/测试变化）。

**为什么**

- 外部维护者（t-ujiie-g/yxl#142）指出工作簿常见 `INDEX`/`MATCH` 与跨多个工作表：引擎侧在 0.3.48 补上 `INDEX`/`MATCH`/`#N/A`，独立包侧在 0.1.1 补上真正求值的跨表引用、全工作表模式与多表样例；默认仍只报告活动工作表以保持旧输出与脚本稳定。

**代价 / 边界**

- 多工作表合并后的虚拟网格仍受 Cutoff 262144 格上限约束（超出时提示 `--sheet` 分表检查）；`--all-sheets` 暂不能与 `--edit`/`--slice`/`--trace` 同用；外部工作簿引用（`[Book.xlsx]...`）、数组公式/数据表仍不展开；未实现的函数按 `#NAME?`。引擎包、公开 API 与 129 条引擎测试不变。

## [0.3.48] - 2026-12

**改了什么**

- **评委验收页 `web/judge.html`（线上 `/judge.html`）**：一页 3 分钟验收路径——四个头条数字（10 万格 7 格、93.6% 对拍、129 测试 / 70 浏览器断言 / 47 条抓错记录、0.3.48 发布包 320 KB）、三条可任选的验收方式（线上点开 / 60 秒跑源码与发布包 / 60 秒看证据链）、评审维度对照表、提前写明的边界与直达链接；控制台页脚、对拍页、382 格页与 README 都加了入口。页面复用 `style.css` 并在 430px 宽度下无横向溢出。
- **60 秒演示脚本 `scripts/judge-demo.mjs` + 口播稿 `docs/demo-script.md`**：脚本启动本地服务与无头浏览器，走完「评委验收页 → Cutoff 链为什么/求值过程/回放 → 10 万格 D21 编辑 → 382 行清单筛选 → 对拍页」并对页面数字、文案、链接与窄屏溢出做 15 条断言，再用 `scripts/frames-to-gif.py` 生成 6 帧 `web/judge-demo.gif`（约 1 MB）；缺少浏览器时打印 SKIP 并退出 0，缺少 Pillow 时仍跑断言。口播稿含时间轴、30 秒极简版与 30 秒英文版。
- **英文 README `README.en.md`**：完整镜像中文 README（快速开始、九项公开 API 示例、两分钟评审路径、MoonBit 运用、引擎设计、测试、性能、xlsx 体检工具、没做的、目录、AI 使用与验证、许可与第三方组件），两份 README 顶部互加语言切换；中文 README 的验收对照补上评委验收页入口，并明确 10 万格演示双击 D 列数字格（如 D21）得到 7 格（改 A1 会波及 11 格）。
- **页脚与构建产物**：`webui/view.mbt` 页脚加入「评委验收」链接，重打 `web/vendor/*.mjs`（source hash `c3d2ed941fd5cad2`）；`docs/demo-script.md` 与 `README.en.md` 已加入仓库并随 0.3.48 发布包发布。
- **xlsx-check 独立成包与纯前端网页**：`tools/xlsx-check` 改名独立模块 `shine-gengar/xlsx-check`（0.1.0），拆成 `core/`（公开 `check_bytes`，无 Node 依赖）、根 CLI 与 `webui/` 浏览器入口；新增纯前端页面 `web/xlsx-check.html`（拖入 `.xlsx` → 报告，不上传）与 `web/vendor/xlsx-check.mjs`、公开案例（`budget-template.xlsx` 通过 / `sample.xlsx` 9 项问题）、`scripts/build-xlsx-web.mjs`、`scripts/xlsx-check-smoke.mjs`；工具 README、根中英文 README、评委页与控制台页脚改为以 xlsx 模板体检为成品入口。独立包已在 mooncakes 发布（`shine-gengar/xlsx-check@0.1.0`，`moon publish` 200 OK，24 个文件；浏览器 bundle 来源戳 `0d2573654c81305b`）。
- **公式语言加 `INDEX` / `MATCH` 与第 8 类错误 `#N/A`**：`INDEX(array, row, [col])` 支持单行/单列/二维区间的标量取值（越界 `#REF!`，零下标或二维缺列 `#VALUE!`）；`MATCH(lookup, array, [type])` 为 Excel 三种匹配类型（默认 1 升序、0 精确、-1 降序，文本 ASCII 不区分大小写），未找到或非一维区间返回 `#N/A`；新增 `ErrKind::ENa`，错误从 7 类变 8 类；补两条白盒测试（总测试 127 → 129）；顺带回应外部反馈 t-ujiie-g/yxl#142 的 INDEX/MATCH 边界（Issue #75）。
- 文档门禁：CI 的「documents agree on the counts」步骤增加 `web/judge.html`、`web/xlsx-check.html` 与 `README.en.md` 的关键数字/链接检查。

**为什么**

- 代码与证据链已经足够，但评委需要在 3 分钟内找到一个能点、能跑、能复核的入口；英文 README 面向非中文评审与更广的 MoonBit 社区。验收页、口播稿、自动演示 GIF 都由仓库脚本生成/检查，避免演示与产品漂移；外部维护者指出模板常见 `INDEX`/`MATCH` 与多工作表场景，先在引擎补上前者（后者在 xlsx-check 独立版本里跟进）。

**代价 / 边界**

- 引擎 API 非破坏性新增（`ErrKind::ENa` 与两个函数名，无签名变化）；测试 127 → 129，发布包 0.3.48 为 320 KB / 81 文件；`web/judge-demo.gif` 增加约 1 MB 仓库体积（页面按需加载）；演示脚本依赖 Chromium 浏览器与 Python Pillow，不进 CI，缺少时按仓库惯例 SKIP。

## [0.3.47] - 2026-12

**改了什么**

- **新增独立内部工具 `tools/xlsx-check/`（模板体检 + 可解释重算）**：用 `moonbitlang/mbtexcel@0.4.1` 读取 `.xlsx`，把选中工作表交给 `shine-gengar/cutoff@0.3.47` 做全量重算、`lint_sheet`、错误值与 `error_source`/环路径、`--edit` 增量重算与 `trace_csv`、`--slice` 依赖切片；输出 Markdown 报告与 `cells.csv` / `lint.csv` / `errors.csv` / `trace.csv` / `slice_<CELL>.csv` / `summary.json`，退出码 0 通过、1 体检发现问题、2 用法/读取失败（`--soft` 可关闭 1）。支持从工作簿读取当前表的命名区间，并把 xlsx 公式方言（`$A$1` 绝对引用、小写坐标）归一化为 Cutoff 写法；对带 `$` 的填充公式按 Excel 语义修正 Cutoff 的 fill-pattern lint 误报/期望文案。
- **真实模板兼容性与复用**：新增真实风格预算模板 fixture `fixtures/budget-template.xlsx`（多工作表、共享公式 `E3:E7`/`F3:F7`/`B7:D7`、命名区间、日期样式、合并单元格、`IFERROR`/`MAX`/`IF`）并通过体检（exit 0）；共享公式经 `SharedFormulaMaster::translate_to` 展开；数组公式/数据表检测为“不支持的特性”并整块跳过（计入问题而非静默按标量算错）；跨表引用给出明确解析诊断；`cells.csv` 追加 `xlsx_display` 列显示日期等格式化文本（Cutoff 仍用原始数值计算）；新增 `action.yml` 复合 GitHub Action 可直接在别的仓库 `uses`；CI 增加本地工作树 Cutoff（moon.work）测试、复合 Action 实测与 Windows job；工具白盒测试 4 → 8 条（共享/数组公式、跨表诊断、Windows 路径与写出、真实模板）。

**为什么**

- 真实预算模板第一次跑就暴露了安全缺口：数组公式会被当成普通标量公式静默算错、跨表引用只报通用解析错误、共享公式与 `$A$1` 方言不可用；工具只有把「静默算错」变成「跳过并计为问题」、把 `--out` 路径与 Windows 行为纳入测试，才能作为 CI 门禁使用。较新的工具链生成的 `pkg.generated.mbti` 头不同，会让 `moon fmt && git diff --exit-code` 把生成物误判为手写改动，格式门禁因此只忽略这类生成文件的 diff。

**代价 / 边界**

- 工具是独立模块（自有 `moon.mod`，依赖 `mbtexcel` + 已发布的 Cutoff 0.3.47），`tools/` 已加入 `.moonignore`，不进入 `moon add shine-gengar/cutoff` 的依赖图；引擎只改了 `version()` 字符串，公开 API、测试数（127）、基准（40 个场景）不变。一次只检查一个工作表；跨表引用仍不展开（会给出明确诊断）；数组公式/数据表被跳过并计为问题；未实现的 42 函数之外函数按 Cutoff 语义表现为 `#NAME?`。

## [0.3.46] - 2026-12

**改了什么**

- **删重复资源、修文档生成路径与过期文案**：删除 `docs/demo.gif`、`docs/screenshot-grid.png`（与 `web/demo.gif`、`web/grid.png` 字节相同的重复副本，README / 线上用的是 web 份），`scripts/shots.py`、`scripts/make-demo-gif.mjs`/`.py` 改为直接写 `web/demo.gif` / `web/grid.png`（之前重截只写 `docs/`，线上图不会更新）；删除 `web/LICENSE`、`web/NOTICE` 两份无 `.txt` 重复文件，`scripts/build-web.mjs` 只复制 `web/LICENSE.txt` / `web/NOTICE.txt`；README 过时的「37 条」改回与验证记录一致的「46 条」。共删 4 个重复文件（约 1.2 MB）。
- **sweep / DFS 热点**：`collect_affected`、`dfs_order_direct`、`dfs_order`、`any_range_precedent_changed`、`sweep` 缓存循环里反复读的 `Sheet` 数组引用；`dfs_order_direct` 对「所有前驱已 finished」的节点直接完成不再压栈/弹两个游标数组；值变化的节点把直接依赖者的 `seen` 低两位标为 3（同一 sweep 内），sweep 循环与范围依赖改为 O(1) 标志 + 列水位（`any_precedent_changed` 改名 `any_range_precedent_changed`，只查矩形）；`report.trace` / `changed_cells` 在宽 sweep（>16）预留容量；`clear_deps` / `remove_range_slot` / `alloc_range_slot` 缓存槽位数组。
- **求值、搜索与导出**：`eval_ast` 的 `ABinary` 内联 `ARef` / `ALit` 两个最常见叶子；`eval_formula` 吸收 `eval_sum_range`（删掉包装函数与一次调用）；`MEDIAN` 对全等非 NaN 列直接返回（省两遍 quickselect）；`find_all` 缓存最近数字的显示文本（复制列/常数列只格式化一次）；`trace_csv` 只在 trace 未按地址排序时才排序并把 512 个三元组换成 `Int32` 下标数组；`stoppers_with` 去掉 `why` 数组副本（直接读 `trace[i].why`），只给真正需要的边/队列预留；`trace_json` 整表重算跳过 stops 数组。
- **被测量否决的改法（保留内联）**：把四处重复的数值判据比较抽成 `#inline fn crit_num_match` 后，`SUMIF` 4.7 → 7.8 µs（165%）、`COUNTIF` 7.4 → 11.9 µs（160%）、`SUMIFS` 9.7 → 14.0 µs（144%）、`COUNTIFS` 6.6 → 10.9 µs（165%），已整段回退；`CONCAT` 预算容量的额外遍历也被实测拖慢约 5%，回退。
- 基准（本机 `bench-gate --base 64a374c --rounds 2` 同轮最好值）：

| 基准 | 0.3.45 | 0.3.46 | 比值 |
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

所有相对门禁基准最大 103%，`GATE: ok`；开放/分配比门禁通过。

**为什么**

- 0.3.45 之后基准显示 sweep 每节点仍在重复做 Paged 数组读取、四组游标数组压栈/弹栈和直接前驱扫描；`eval_ast` 对 `=A1+1` 的叶子做两次递归；`find_all` 对每个数字格重新格式化显示文本；`MEDIAN` 对只有相同值的列还跑两遍 quickselect。共享测试与文档资产里还留着字节完全相同的两份图片和两份许可证副本，图片脚本写 `docs/` 导致线上 `web/` 图不会刷新。

**代价 / 边界**

- 公开 API 签名无变化；`seen` 低两位只在 sweep 内表示直连变化标记（下一 sweep 由高代际位覆盖）；范围依赖仍走列变化水位过近似。
- `find_all` 的数字文本缓存只缓存「上一次数字」，不改变搜索语义；`MEDIAN` 全等快路径只在非 NaN 时生效，含 NaN 保持旧排序。
- 测试 127 条（wasm-gc + js）与 `--include-skipped` 128/128、`bench.mjs --check` 五组计数、70 项冒烟不变；bench 场景仍为 40；bundle 重新打包（`ui.mjs` 783,675 B / gzip 96,774 B，文档 765 KB / 95 KB）；本地 `bench-gate --base 64a374c --rounds 2` `GATE: ok`（最大 103%，open/alloc ratio 0.025）。

## [0.3.45] - 2026-12

**改了什么**

- **删死代码与重复**：`cutoff/slice.mbt` 的 `slice_field` 与 `cutoff/csv.mbt` 的 `csv_field` 逐字相同，保留 `csv_field` 一个（表格 / 切片 / trace 三个导出共用）；`cutoff/util.mbt` 的 `jobj` / `jpair` / `jarr` / `jstr` / `jint` / `jbool` / `jquote` 在协议响应全部直写后不再有调用方，整组删除；`cutoff/engine.mbt` 的 `without` 改为原地压缩 `remove_from`（清直接依赖不再为每个前驱分配新数组）；修正四处过时注释（`ranges_of`、`push_trace`、`aggregate`、tombstone 基准注释）。
- **JSON 协议全部直写 `StringBuilder`**：`cutoff/api.mbt` 的 `err_json` / `provenance_json` / `why_json` / `cause_json` / `explain_json` / `cycle_json` / `trace_json` / `names_json` / `new` / `get` / `ping` 都不再经 `jobj`/`jpair` 拼中间串，直接写一个 builder；`write_json_string` 改为扫描需要转义的字符、其余连续段用 `StringBuilder::write_substring` 整段写入（`trace` 的 15 KB CSV 不再逐字符写），并在现有 `upper and json` 用例里加了换行转义断言。
- **搜索零分配**：`find_all` 不再对每个非空格 `map_case(...)` 复制小写串后 `contains`，改用 `contains_ci`（按 UTF-16 码元做 ASCII 大小写折叠的子串匹配，与旧结果逐格相同）；新增基准 `find 1000 formula cells on a 400 x 250 sheet`（场景 39 → 40）。
- **trace 查询的稠密索引**：`stoppers_with` 与 `trace_edges` 在表小且 trace 相对稠密时（`sheet.n <= 8192 && sheet.n <= trace 长度 × 8`）用 `Array` 代替 `Map` 做 cell→trace 下标/成员查询，大表仍走 `Map`；`stoppers_with` 不再由调用方传 `changed` Map，自己按 `changed_cells.length() <= 16` 在线性查与 Map 间切换（`write_report_json` 整表重算不再白建 changed Map）；`cutoff_reason` 的向上 BFS 在同样的小表条件下用稠密 `dense_why` 表代替每格 `Map[Int32, TraceWhy]`。
- 基准（本机交替探针，两次取最好）：`find 1000 formula cells on a 400 x 250 sheet` **107.6 → 51.7 µs（48%）**、`export a 512-row trace_csv` **157.0 → 122.8 µs（78%）**；JS 协议探针 raw `trace` **1.01 → 0.73 ms**、`why` B41 **62 → 19 µs**；未改动对照 `full recalculation of 2000 formulas` 101%。
- 文档：`docs/validation.md` 第 45 条、`docs/performance.md` 0.3.45 节、`docs/adr/0008` 行、`docs/scope.md`、`docs/design.md`、`cutoff/README.mbt.md`、`docs/publishing.md` 历史；`ui.mjs` 769 → 764 KB（gzip 95 → 94 KB）。

**为什么**

- 0.3.43 已把 report / cells / demo / bulk 改成单 builder 直写，但 `why` / `cause` / `explain` / `cycle` / `prov` / `names` / `trace` / `new` / `get` / `ping` 仍逐字段套 `jobj`/`jpair`/`jstr` 分配数组与字符串；`trace` 还会把整份 CSV 再 quote 成第二个 String 再拼进第三个。删掉这些 helper 的同时把剩余响应一起直写，并让 `write_json_string` 对长字符串整段拷贝。
- `find_all` 每次搜索对每个非空文本与显示值都 `map_case` 分配一个小写 String，只为一次 `contains`；大小写折叠本来可以在比较时逐码元完成。trace 导出在 512 行的小表上每次 `trace_csv`/`why` 都新建两个 512 项 Map 与一个 trace-why Map；表只有约 1k 格时稠密数组更便宜，大表仍用 Map 避免 O(n) 分配。

**代价 / 边界**

- 公开 API 签名无变化（`.mbti` 不变）；删除的 `jobj` / `jpair` / `jarr` / `jstr` / `jint` / `jbool` / `jquote` / `slice_field` / `without` 均为私有或包内函数；`value_json`（测试仍用）保留。
- 稠密索引只在 `sheet.n <= 8192 && sheet.n <= trace 长度 × 8` 时启用，内存上限约 32 KB；超过则回退原 `Map`，大表仍不在每次 `why`/导出时分配 n 格数组。
- `write_json_string` 的转义字符集不变（`"`、`\`、`\n`、`\r`、`\t`），输出与旧版逐字节相同（API roundtrip、精确 JSON 与 `trace_csv` 断言守着）；`contains_ci` 按 UTF-16 码元折叠 ASCII 大小写，对非 BMP 字符与旧 `map_case` 同样不折叠。
- 测试 127 条（wasm-gc + js）与 `--include-skipped` 128/128、`bench.mjs --check` 五组计数、70 项冒烟不变；bench 场景 39 → 40；bundle 重新打包；本地 `bench-gate --base c0dd328 --rounds 2` `GATE: ok`（最大 104%，open/alloc ratio 0.026 ≤ 1.0）。

## [0.3.44] - 2026-12

**改了什么**

- **行高水位列**：`new_sheet` 的六条 per-cell 稠密列（`values` / `formulas` / `texts` / `seen` / `root_gen` / `in_cycle`）初始为空；`install_cell_idx` 按安装格所在行、以及公式直接引用/矩形在表内覆盖到的最大行（`refs_max_row`）调用 `ensure_hw_row`，六条列一起扩到整行（`grow_col` 几何预留容量 + `resize`，未写的尾部行不分配）。`value_at` / `text_at` / `err_at` / `cycle_path` / `lint_cell` / `find_all` / `csv` / `api cells` / `names` 等读路径按高水位安全读取（表尺寸内未物化尾部当空白/空串）。`open a 400 x 250 sheet` **1.60 ms → 4.2–6.9 µs**，`open ÷ Array::make(100000 Int32)` 比值 ~7.3 → **0.02–0.03**。
- **机器无关开表门禁与拆分基准**：新增 `allocate 100000 Int32/Bool/Value/Ast option/String` 五条基准作为机器速度尺；`scripts/bench-gate.mjs` 对 `open a 400 x 250 sheet ÷ allocate 100000 Int32` 做绝对比值门禁（≤ 1.0；base 缺基准时打印 n/a 仍照常判 head），并把基准尺从 15% 相对门禁中排除；`docs/performance.md` 写清六条列逐条成本、为什么开表以前随格子数线性、为什么 0.3.27 分页在热循环更贵、为什么外部机器慢 5.7 倍时比值不变。
- **基准口径**：原 `edit a literal cell on a 400 x 250 sheet` 实际每次写同一个 `"1"`（同文本跳过），拆为 `write the same literal value on a 400 x 250 sheet`（~97–105 ns）与新增 `alternate a literal cell on a 400 x 250 sheet`（交替 `"1"`/`"2"` 真编辑，~134–135 ns）；README / `docs/publishing.md` / `docs/adoption.md` 的冷启动说明改为「几十秒到七分钟（六次 29–448 秒），取决于到 GitHub 的链路；全程静默，别 Ctrl+C」。
- 文档：`docs/validation.md` 第 44 条、`docs/performance.md` 0.3.44 节与门禁说明、`docs/adr/0008` 行高水位行、`docs/scope.md`、`docs/design.md`、`cutoff/README.mbt.md`、`docs/publishing.md` 历史；基准场景 33 → 39。

**为什么**

- 审查指出开表成本不能换机器比较，要求把它拆成 `Array::make(10 万 Int32)` 的单价；拆分结果六条稠密列逐条相加 1.67 ms 与当时 `open` 1.60 ms 吻合，外部慢机器的 6 ms 只是同一比值放大。高水位保留一维下标热路径，不再像 0.3.27 分页那样在热循环查页表。
- `edit a literal cell` 写同值会走同文本跳过，标成字面量编辑会误导；冷启动六次样本波动 15 倍，写区间不如写现象与建议。

**代价 / 边界**

- 公开 API 签名无变化；`Sheet.values` / `formulas` / `texts` / `seen` / `root_gen` / `in_cycle` 的 `length()` 现在是已物化整行数 × `cols`（≤ n），不再恒为 n；公开读取函数（`value_at` / `text_at` / `csv_from_sheet` / `find_all` / `lint_sheet` / `api cells` 等）对未物化尾部返回空白/空串；直接按 `0..<n` 下标读字段的调用方需改用公开读取函数或先判长度。
- 公式引用的范围会把列扩到该范围在表内最大行（热循环因此无逐格边界分支）；全空表开表不随格子数分配。
- 测试 127 条（wasm-gc + js）与 `--include-skipped` 128/128、`bench.mjs --check` 五组计数、70 项冒烟不变；bundle 重新打包；本地 `bench-gate` `GATE: ok`（open/alloc ratio 0.028）。

## [0.3.43] - 2026-12

**改了什么**

- **判据与聚合快路径**：`eval_criteria_fn` 两参数且判据为数值时，把 `op`/`num` 提到循环外、用 `x - target` 与 0 比较（保持 NaN 时「既不小于也不大于」的旧 `order_of` 规则）并同轮累加 `hits/sum/numeric`；三参数且和区间在表内时预算行基址，去掉逐格边界检查与行乘法。`eval_criteria_multi` 所有区间都在表内时预算每个区间左上索引，消除逐格边界检查与乘法，并给单判据专用快路径。`eval_median` 对非 NaN 数据用三路 quickselect（`select_kth`），有 NaN 时回退旧 `sort_by`。`sum_range_sheet` 单列大范围按页边界跟踪（跨页才做一次除法），小矩形单列改平铺步长循环。
- **字符串/数字格式化**：`upper_of`/`lower_of` 改用 `Char::to_ascii_upper/lowercase`，`letter_value`/`digit_value` 改码点算术；`upper_string` 已是全大写时原样返回；`is_true_word`/`is_false_word` 不分配字符串；`parse_num` 单次取字符，`parse_cell_text` 先试数字再判 TRUE/FALSE；`fmt_num` 拆出 `write_fmt_num`/`write_fmt_exp` 直写 `StringBuilder`（整数部分不再分配 `Array[Int32]`，除数从 1 起步），`write_value_text` 供 `CONCAT` 与 `trace_csv` 直接写数值；`lexer` 循环单次取字符、解析公式首字符直比较。
- **求值与 sweep**：`eval_ast` 的 `ABinary` 对 `(VNum, VNum)` 直接匹配 11 个运算符（NaN 语义同旧 `cmp_num`/`arith`），`AUnary` 数值直通；`eval_call` 先处理 `SUM` 走 `sum_args`，`eval_formula` 直接调 `eval_call`；sweep 数值不等比较不调 `value_eq`。
- **trace 与 JSON 协议**：`stoppers_with` 改为返回与 `report.trace` 对齐的 `Array[(Int32, Int32)]`（整表重算全 `(-1, -1)`），`trace_csv`/`trace_html` 行携带 trace 下标，`trace_csv` 小 `changed_cells` 用线性查；`report_json`/`cells_json`/`demo_json`/`bulk_json` 与 `cells` 命令改为单个 `StringBuilder` 直接写 JSON（新增私有 `write_json_string`/`write_value_json`/`write_report_json`/`write_cells_json`），不再为每个字段分配 `jobj`/`jpair`/`jstr` 中间串。
- **导出、搜索与体检**：`used_box`/`csv_from_sheet` 扁平扫描 `texts`；`find_all` 直接扫 `texts`/`values`、命中文本后跳过显示值、空值跳过；`slice_cells` 用 `Map` 代替 n 格 `Bool` 数组；`lint_sheet` 扫 `texts` 只处理公式格，`rect_numbers` 直读 `values`；`cutoff_reason` 在向上 BFS 前一次建 `trace_why` Map，`changed_cells` 大于 32 才建集合。
- 基准（本机交替探针，对 0.3.42 取两次最好）：`change a literal cell under SUM(A1:A1000)` **4.91 → 2.96 µs（60%）**、`SUMIF over A1:A1000` **10.22 → 6.89 µs（67%）**、`SUMIFS over A1:B1000` **23.60 → 10.06 µs（43%）**、`COUNTIFS over A1:A1000` **18.40 → 6.87 µs（37%）**、`export a 512-row trace_csv` **337.6 → 260.5 µs（77%）**、`MEDIAN over A1:A1000` **15.74 → 13.78 µs（88%）**、`SUM over 1000 mostly blank cells` **1.32 → 1.07 µs（81%）**；`edit a literal cell` 100%、`evaluate a 200-cell chain directly (no sweep)`（未改动对照）103%；`full recalc 2000` 在 PR/CI bench-gate 97% 与 93%（噪声内无退化）。早期把 `crit_match` 内联成两级 match 的版本被 bench-gate 抓到 SUMIF/COUNTIF 130%，回退 helper 加数值判据循环后为 67–70%。
- 文档：`docs/validation.md` 第 43 条、`docs/performance.md` 0.3.43 节、`docs/adr/0008` 两条、`docs/scope.md`、`docs/publishing.md` 历史。

**为什么**

- 数值判据与在界内区间是 `SUMIF`/`SUMIFS`/`COUNTIFS` 每次重算的主体：逐格函数调用、重复边界检查与行列乘法在 1000 格上各占一截；单列 `SUM` 每行做一次页除法；`MEDIAN` 对 1000 个几乎相同的数做整排排序；trace/JSON 导出在 512 行上反复建字段串与小 Map。一次把所有还能量到的调用与分配收掉。

**代价 / 边界**

- 公开 API 无变化；新增的函数均为私有/包内，`.mbti` 不变。
- 数值判据快路径只覆盖 `crit.is_num` 的两参数形式；其它判据/参数形状仍走 `crit_match`，语义与旧路径一致（`x - target` 对 NaN/inf 与旧 `order_of` 同为「既不小于也不大于」）；`MEDIAN` 只在无 NaN 时走 quickselect，含 NaN 保持旧排序结果。
- `stoppers_with` 是包内函数，输出对齐 `report.trace`；`trace_csv`/`trace_html` 的精确输出测试守住，`report_json` 字段名与顺序不变。
- 测试 127 条（wasm-gc + js）与 `--include-skipped` 128/128、`bench.mjs --check` 五组计数、70 项冒烟不变；bundle 重新打包。

## [0.3.42] - 2026-12

**改了什么**

- **清空与连续同文本解析快路径**：`install_cell_idx` 对空文本直接 `clear_deps` + 记 `installed_cells` + `formulas[idx] = Some(ALit(VBlank))` 后返回，跳过 `expand_names` 与解析缓存；`parse_for_install` 在 64 槽哈希记忆前加了私有的一格 `parse_last_text` / `parse_last_ast`，连续安装同一公式文本（如粘贴 2000 格同式）只做字符串比较而不重复哈希，槽位命中时也更新这一格。
- **trace 导出**：`stoppers_with` 不再建 `why`/`outgoing`/`result` 三张 Map 和每节点一格的 `Array[Int32]`，改为按 trace 下标建紧凑邻接（`head` / `edge_to` / `edge_next`）与稠密 `dist` / `stop_of` 数组，BFS 后一次写回结果 Map；`trace_csv` 行循环直接读 `sheet.values[node]` / `sheet.texts[node]`（不再经 `value_at` / `text_at` 的边界与 Option），并用一次除法算 `row`/`col`。
- **单除法行列拆分**：`mark_affected_col`、`sweep` 的变化格标记与 `reason_at` 都改成 `row = idx / cols; col = idx - row * cols`。
- 基准（本机交替探针，宿主抖动较大，取最好）：`export a 512-row trace_csv` **231.5 → 195.4 µs**（84%）、`paste 2000 cells carrying the same formula` 722.1 → 668.2 µs（93%）、`edit a literal cell on a 400 x 250 sheet` 95.5 → 86.9 ns（91%）、`edit one input with 5000 consumers` 334.3 → 326.2 µs（98%）、`full recalculation of 2000 formulas` 338.8 → 326.6 µs（96%）；未改动对照 `evaluate a 200-cell chain directly (no sweep)` 100%。
- 文档：`docs/validation.md` 第 42 条、`docs/performance.md` 0.3.42 节、`docs/adr/0008`、`docs/scope.md`、`docs/publishing.md` 历史。

**为什么**

- 批量粘贴先清空再写入：清空格的文本一定是空，仍走 `expand_names` 与解析记忆；同式粘贴 2000 格时每个格都对同一文本重新哈希。`trace_csv` 512 行导出里 `stoppers_with` 为链上每个节点分配一个单元素数组，又用 Map 保存中间表；行循环还重复做 `value_at`/`text_at` 的边界检查和两次除法。

**代价 / 边界**

- 新增两个私有字段（`.mbti` 不暴露），公开 API 无变化；清空快路径不更新空文本的解析缓存槽（语义相同）。
- `stoppers_with` 的遍历顺序改为按 trace 下标的紧凑邻接，仍先按 stop 格号排序、同距离取较小 stop；`trace_report` / `report_html` / `api` 的精确输出测试与 70 项冒烟守住。
- 测试 127 条（wasm-gc + js）与 `--include-skipped` 128/128、`bench.mjs --check` 五组计数不变；bundle 重新打包。

## [0.3.41] - 2026-12

**改了什么**

- **同文本重装跳过**：`set_cell` / `set_cells` 的 `install_cell_idx` 在 `texts[idx] == text` 且已有可用 AST（非 `#PARSE!`）时直接返回 `""`，保留 AST 与依赖边，不再 `clear_deps`、解析、`collect_refs`、从矩形索引删除再插回；同文本的 `set_cell` 仍照常跑 sweep，计数器与 trace 不变。解析错误文本仍然重解析以返回错误消息；名称编辑的 `reinstall_name_users` 走 `install_cell` / `install_cell_cached` 的 `force = true` 路径。
- **小矩形 SUM 快路径**：`sum_range_sheet` 对面积 ≤16 的矩形直接逐格行走，不再为小范围付页索引与跨页除法；大范围仍用 `value_page_nonblank` 跳空页。
- **sweep 局部计数**：`report.recomputed/skipped/changed/cycles` 与 `sheet.total_recomputes` 在循环内用局部变量累计，结束时写回；`trace_cap` 提前算好。
- 基准（本机同轮，与 0.3.40 交替取两次中最好）：`edit a cell that owns a rectangle` **562.0 → 229.3 ns**（41%）、`install 2000 rectangle formulas` **789.2 → 482.7 µs**（61%）、`a sheet holding 10000 rectangles` **2.54 → 1.56 ms**（61%）、`edit a literal cell on a 400 x 250 sheet` 117.8 → 112.8 ns（96%）、`same-value edit under SUM(A1:A1000)` 325.1 → 306.8 ns（94%）；未改动对照 `evaluate a 200-cell chain directly (no sweep)` 103%，其余 `full recalculation of 2000 formulas` 102%、`5000 consumers` 102%、`trace_csv` 98%、`rewrite one rectangle` 105%（噪声内）。
- 文档：`docs/validation.md` 第 41 条、`docs/performance.md` 0.3.41 节、`docs/adr/0008` 同文本重装行、`docs/scope.md`、`docs/publishing.md` 历史。

**为什么**

- 重复把同一个值或同一条公式写回同一格是常见操作（同值写回、重复粘贴、同一公式的批量安装）：文本没变时 AST 与依赖边也不会变，但原路径每次都拆掉矩形再从区间树插回，`a sheet holding 10000 rectangles` 每次重写 1 万条相同 `=SUM(A1:A2)` 都在付这笔钱。

**代价 / 边界**

- 同文本跳过只发生在 `set_cell` / `set_cells` 且 AST 可用时；`#PARSE!` 文本仍重新解析；名字区间变化走 `reinstall_name_users` 的强制重装。
- 小矩形阈值 16 是经验值；大范围仍按页跳空页，`SUM over 1000 mostly blank cells` 等不经过小矩形分支。
- 测试 127 条（wasm-gc + js）与 `--include-skipped` 128/128、`bench.mjs --check` 五组计数与 70 项冒烟不变；bundle 重新打包。

## [0.3.40] - 2026-12

**改了什么**

- **无矩形表的直边快路径**：`collect_affected` 在 `sheet.col_tree.root < 0`（表里没有活矩形）时直接沿 `fwd` 做 BFS，不再经过 `append_dependents` 与 `sweep_deps` 暂存数组；`dfs_order` 在 `live_ranges == 0` 时走新的 `dfs_order_direct`，只维护 `stack`/`poss` 两条游标栈，去掉 `modes`/`rows`/`cols` 与矩形扫描分支。有区间的表仍走原 `dfs_order`，语义与环处理不变。
- **打包位直读**：`dfs_order_direct` 与 `dfs_order` 的区间路径都把 `gen` / `gen << 2` 提到循环外，直接用 `sheet.seen[p] >> 2` 与 `& 3` 读写代际与 DFS 颜色，删掉每次前驱边都读 `sheet.gen` 的 `state_of` / `set_state` 辅助函数；`sweep` 在 `cycle_count == 0` 时跳过每格的 `in_cycle[node]` 读取，`live_ranges` 也提到循环外。
- **热点循环少一次函数调用**：无区间时 `sweep` 直接内联 `bwd` 的 changed 位检查，不再调用 `any_precedent_changed`；三个 `push_trace` 调用改为内联（`push_trace` 函数移除）；`set_cell_with` / `set_cells_with` 只做一次 `idx_of` 并调用新的 `install_cell_idx`（`install_cell` / `install_cell_cached` 保留给测试与 `load_cells`）。
- 基准（本机同一轮，与 0.3.39 交替取两次中最好）：`edit a literal cell on a 400 x 250 sheet` **150.4 → 111.8 ns**（74%）、`propagate along a 200-cell chain` **25.21 → 20.10 µs**（80%）、`edit one input with 5000 consumers` **579.9 → 369.1 µs**（64%）、`edit one input with 5000 consumers, untraced` **521.8 → 347.9 µs**（67%）、`full recalculation of a 200-cell chain` **16.02 → 11.59 µs**（72%）；不变的 `evaluate a 200-cell chain directly (no sweep)` 100%、`same-value edit under SUM(A1:A1000)` 99%、`full recalculation of 2000 formulas` 103%（噪声内）。
- 文档：`docs/validation.md` 第 40 条、`docs/performance.md` 0.3.40 节、`docs/adr/0008` 无矩形快路径、`docs/scope.md`、`docs/publishing.md` 历史。

**为什么**

- 0.3.38 的单格成本表里增量 ~115 ns/格 vs 全量 ~78 ns/格，差值来自 `collect_affected`、`dfs_order` 的游标/状态维护与 `any_precedent_changed`；这批基准（200 格链、5000 消费者、无区间的字面量/粘贴）都没有矩形，但原路径仍为每格推 4 条矩形游标栈、每条前驱边两次读 `seen` 并调用 `state_of`，BFS 每节点经 `append_dependents` 与 `sweep_deps`。

**代价 / 边界**

- `dfs_order_direct` 只覆盖 `live_ranges == 0`；有区间的表继续走原 `dfs_order`（仍做了 hoist 与直接位读）。`state_of`/`set_state` 移除，打包位语义不变（`seen` 高比特代际、低两位 DFS 颜色）。
- 测试 127 条（wasm-gc + js）与 `--include-skipped` 128/128、`bench.mjs --check` 五组计数与 70 项冒烟不变；bundle 重新打包。

## [0.3.39] - 2026-12

**改了什么**

- **扫掠戳列合并**：`Sheet.state` 折进 `seen` 的低两位（高比特存代际号），`Sheet.changed_gen` 折进 `root_gen` 的第 1 位（第 0 位仍是 root 标记）。`new_sheet` 少分配两条 n 格 `Array[Int32]`（10 万格少清零 800 KB），热路径仍是一维数组直接下标（位移/掩码代替第二组数组）。先按评审建议把两列改成 256 格/页的 `Paged`，实测逐边查页在 5000 消费者、200 格链传播、同值 SUM 上把 bench-gate 推到 120–143%，于是改成打包；`open a 400 x 250 sheet` 本机 1.58 → 1.23–1.40 ms（wasm-gc，单跑）、2.36 → 1.83 ms（默认 js），`bench-gate` 同轮 84%（1.65 → 1.38 ms）。
- **同值写回的停点**：`stoppers_with` 与 `cutoff_reason` 的停点条件由 `input_changed && changed=false` 扩为 `(input_changed 或 root) && changed=false`。把同一个值再敲一遍时 trace 是 `A1 root changed=no` + 下游 `cutoff`；现在 `cutoff_reason(C1)` 给出 `stop=A1, steps=2`、`cutoff_reason(A1)` 给出 `steps=0`，`trace_csv` / `report_json` 的 `stopped_by` 同样指向 root。root 值真的变了仍然返回 `None`（触发格不是停点）。
- **`Value` 实现 `Show`**：`pub impl Show for Value` 复用 `to_text`，`println(@cutoff.value_at(...))` 与字符串插值直接可用，consumer 在已发布包上用插值断言。
- **bench-gate 也看 main 的 push**：`bench-gate` job 去掉 `pull_request` 限定；PR 上仍失败，push 到 main 用 `continue-on-error`，退化时发 `::warning::` 不挡合并，base 取 `github.event.before`。
- **文档**：`docs/validation.md` 新增第 38、39 条，`docs/adr/0011` / `docs/adr/0008`、`docs/scope.md`、`docs/performance.md` 0.3.39 节、`docs/publishing.md` 历史、`README.md` 的 `Value` Show 示例；测试 125 → 127。

**为什么**

- 外部评审按形状拆解建表成本（400×250 / 30×1000 / 1000×100 / 100×1000），指出成本只随格子数走、来自 `new_sheet` 的 per-cell 稠密数组；本机 bench-gate 对 0.3.34 是 104%（1.61 → 1.67 ms），没有复现外部报的 3.3×，但 `state` / `changed_gen` 确实是两条每次建表都清零的 n 格数组，于是合并进现有戳列。评审提出的 256 格/页 `Paged` 先试过：逐边查页在热点循环里更贵（bench-gate 120–143%），所以最终没有采用 `Paged`，而是去掉数组本身。
- 同值写回是最常见操作，但 `cutoff_reason` 只认 `input_changed` 停点，答不出「为什么停」；`Value` 没有 `Show`，消费者要绕到 `to_text`。
- bench-gate 原来只在 PR 上跑，直接进 main 的 perf commit 没有门禁。

**代价 / 边界**

- `Sheet.state` / `Sheet.changed_gen` 两条公开字段移除（合并进 `seen` / `root_gen`，`.mbti` 可见）；`seen` 高比特是代际号、低两位是 DFS 颜色，`root_gen` 高比特是代际号、bit0 root、bit1 changed；`gen << 2` 可用代际号上限 2^30−1。热路径读改写多一次位移/掩码。
- 同值写回时 trace 行的 `why` 仍是 `root`（下游是 `cutoff`），只是 `cutoff_reason` 把 root 当停点；`full` 报告仍一律 `None`。
- `Value` 的 `Show` 是新增 trait impl，不破坏既有调用。
- 测试 127 条（wasm-gc + js）、`bench.mjs --check` 五组计数与 70 项浏览器冒烟不变；bundle 重新打包。

## [0.3.38] - 2026-12

**改了什么**

- **稀疏 SUM 跳过空页**：`Sheet` 维护 `value_page_nonblank`（`values` 每 256 格一页的非空格计数，只在值在空白/非空之间切换时更新）。`sweep` 通过 `eval_formula` 对顶层且落在表内的 `SUM(range)` 走 `sum_range_sheet`：单列按页跳转（整页为空直接跳到下一页首行），多列先跳过整行全页为空的页；其余公式与越界范围仍走 `eval_ast`（保留首个错误按行主序的语义）。新基准 `SUM over 1000 mostly blank cells under a changed literal`：3.63 µs → **0.807 µs**（22%）；`change a literal cell under SUM(A1:A1000)` 3.86 → **3.30 µs**（85%）。
- **单格成本拆分微基准**：新增 `full recalculation of a 200-cell chain` 与 `evaluate a 200-cell chain directly (no sweep)`；`docs/performance.md` 写进 200 格链同轮成本表（增量 ~116 ns/格、全量 ~78 ns/格、只求值 ~18 ns/格）并说明增量与全量的差值来自 `collect_affected` BFS 与 `any_precedent_changed`，不是依赖重建——`clear_deps` 只在编辑根的 `install_cell_with` 调用，传播中的重算不拆装依赖边。
- **50,000 种子 nightly 收敛测试**：`convergence_wbtest.mbt` 增加一条 `#skip` 的 50,000 序列测试（默认 `moon test` 仍 125 条不计它），新增 `.github/workflows/nightly.yml`（schedule + workflow_dispatch）用 `--include-skipped` 运行；本机运行 126 条（含 nightly）4.8 s 全绿。
- **版本说明**：`CHANGELOG.md` 顶部补「0.3.17–0.3.38 同一轮性能/验证迭代 + 0.3.x 公开 API 冻结」说明，减少 Releases 页的 churn 误读。
- 文档：`docs/performance.md` 0.3.38 节与单格成本拆分表、`docs/scope.md`、`docs/adr/0008`、`docs/publishing.md` 历史。

**为什么**

- 稀疏列求和是表格常见形状：全空格和全数字一样逐格 dispatch；页级非空计数让空页 O(1) 跳过（4.5×）。补上「只求值、不 sweep」的微基准后，200 格链的 ~116 ns/格可拆成 ~18 ns 求值 + ~60 ns sweep 排序/记账 + 其余 BFS/cutoff 检查，后续优化有基线。

**代价 / 边界**

- `value_page_nonblank` 只在 `sweep` 写值处维护（`Sheet.values` 唯一写入口）；每 256 格多一个 Int32 计数。`sum_range_sheet` 只覆盖顶层、单 `SUM(单一区域)`、表内的情况，错误/越界/嵌套表达式回退 `eval_ast`，语义由 125 测试 + 差分/收敛/fuzz 守住。
- 单列页跳转按 `idx / 256` 推进行；`cols > 256` 时仍正确（`next_r <= r` 时退化为逐行），只是页面内可能只有少数行。
- 50,000 种子测试默认 `#skip`，CI 不增加耗时；需要 `--include-skipped` 或 nightly workflow。
- 公开 API 无变化（新增字段为 `priv`），bundle 重新打包，测试默认 125 条、`bench.mjs --check` 五组计数不变。

## [0.3.37] - 2026-12

**改了什么**

- **单格求值固定开销**：`read_cell` 去掉每次引用求值的 `rows_of` 除法与 `cell_index` Option（先判列界、再用 `row * cols + col < values.length()` 判行界）；`arith` 对 `(VNum, VNum)` 走快速路径，跳过两次 `to_num` 与 `Result` 匹配；新增 `sum_args` 专用 `SUM` 路径（不建 `Acc`、不逐格函数调用，保持首错/空白/文本/出界语义），`aggregate_args` 对 `SUM` 直接走它。
- **无区间热路径跳过死代码**：`live_ranges == 0` 时 `dfs_order` 跳过 mode 1 的 `ranges_head` 查询与矩形循环、`any_precedent_changed` 在直接引用后直接返回 false；`cycle_count == 0` 时跳过 `propagate_cycles`；`sweep` 只在 `live_ranges > 0` 时更新按列变化水位（省掉每个变化格的两次 `%`/`/`）。
- **基准（bench-gate，base 0.3.36 `a1f6faa`，同机同轮）**：`GATE: ok`，无退化（最大 105%，`dependents of A1 with 10000 rectangles over A2` 的 ns 级噪声）；`edit one input with 5000 consumers` 843.52 µs → **723.55 µs**（86%）、untraced 851.07 → **688.30 µs**（81%）、`propagate along a 200-cell chain` 38.04 → **33.18 µs**（87%）、`change a literal cell under SUM(A1:A1000)` 8.75 → **5.63 µs**（64%）、`change a literal cell under SUMIF over A1:A1000` 12.05 → **10.16 µs**（84%）；`edit a literal cell on a 400 x 250 sheet` 94%，`paste 2000` 93%，`full recalculation of 2000 formulas` 102%。
- **文档**：`docs/validation.md` 新增第 37 条（PR #44 首次 CI bench-gate 抓到 `edit a literal cell on a 400 x 250 sheet` 115%，跳过无环 `in_cycle` 复位后回到 104%）；`docs/scope.md` 更新过时的产物大小（`ui.mjs` 582 KB / gzip 71 KB → 705 KB / gzip 88 KB）与验证记录计数 36 → 37；`docs/performance.md` 0.3.37 节、`docs/scope.md`、`docs/adr/0008`、`docs/publishing.md` 历史。

**为什么**

- 0.3.36 之后剩余的单格编辑固定成本集中在每次 `=A1+1` 的求值与 sweep 记账（`read_cell` 的除法、`arith` 的两次转换、无区间时仍查 `ranges_head`/水位、`cycle_count == 0` 仍走 `propagate_cycles`）以及 2000 条 `SUM` 每次建 `Acc`。顺便把材料里过时的首屏大小与验证记录补齐。

**代价 / 边界**

- `read_cell` 假定 `values.length()` 是 `cols` 的整数倍（`Sheet.values` 恒满足）；列越界/行越界语义与旧 `cell_index` 一致。
- `sum_args` 与 `aggregate_args` 的 `SUM` 语义等价（125 测试 + 差分/收敛/fuzz 通过）；`aggregate_args` 仍保留通用路径给其他聚合。
- 无区间/无环的短路只在 `live_ranges == 0` / `cycle_count == 0` 时生效，有区间或有环时走原路径；实测无退化。
- 测试 125 条（wasm-gc + js）、`bench.mjs --check` 五组计数与 70 项浏览器冒烟不变。

## [0.3.36] - 2026-12

**改了什么**

- **`dfs_order` 矩形扫描按受影响行水位剪枝**：`Sheet` 新增 `aff_col_stamp` / `aff_row_min` / `aff_row_max`（按列记录本次 sweep 受影响集合的行范围，过近似，首次遇到矩形时惰性构建）与 `cycle_count`（所有 `in_cycle` 写入统一走 `set_cycle_flag` 维护）。无环（`cycle_count == 0`）时矩形扫描只扫与受影响行相交的区间，没有受影响格则跳过整个矩形（保持原访问顺序）；有环时回退旧的逐格扫描，保留旧环污染检查。每个栈层不再需要额外数组，恢复时重算行上限。
- **`installed_cells`**：`install_cell_with` 在 `formulas` 槽首次变成 `Some` 时追加格号；`recompute_all` 遍历该列表而不是 `0..<n` 全表扫描（公式集合与结果不变，访问顺序按安装顺序）。
- **基准（bench-gate，base 0.3.35 `a075780`，同机同轮）**：`GATE: ok`，最大 113%（`edit a literal cell on a 400 x 250 sheet`，仍低于 15% 门限）；`same-value edit under SUM(A1:A1000)` 5.23 µs → **271.8 ns**（5%）、`same-value edit under SUM(A1:A100)` 742.0 ns → **273.7 ns**（37%）、`change a literal cell under SUM(A1:A1000)` 10.49 → **5.44 µs**（52%）、`change a literal cell under SUMIF over A1:A1000` 11.94 → **6.26 µs**（52%）、`change a literal cell under SUMIFS over A1:B1000` 28.27 → **14.78 µs**（52%）、`change a literal cell under COUNTIF over A1:A1000` 11.12 → **6.47 µs**（58%）、`change a literal cell under COUNTIFS over A1:A1000` 16.89 → **11.99 µs**（71%）、`change a literal cell under PRODUCT over A1:A1000` 7.48 → **2.55 µs**（34%）、`change a literal cell under MEDIAN over A1:A1000` 14.72 → **10.19 µs**（69%）、`change a literal cell under CONCAT over A1:A1000` 11.86 → **6.64 µs**（56%）、`full recalculation of 2000 formulas` 375.14 → **258.91 µs**（69%）；其余 94%–113%。
- 文档：`docs/performance.md` 0.3.36 节、`docs/scope.md`、`docs/adr/0008`、`docs/publishing.md` 历史。

**为什么**

- 0.3.35 之后单格编辑和区间聚合的剩余固定成本：`dfs_order` 仍按面积逐格扫矩形前驱，全量重算仍扫 100,000 个空槽找 2000 条公式。无环时只需要访问受影响格，行水位能把 O(面积) 降到 O(受影响行 × 宽)；全量重算改遍历已安装格。

**代价 / 边界**

- 行水位是过近似（同一列 `min..max`），多个受影响格分散时会多扫中间行；有环时退回旧的逐格扫描（`cycle_count > 0`），保证旧环污染语义不变。
- 全量重算的访问/trace 顺序按安装顺序而不是格号顺序（值、计数、公式集合不变）；`docs/adr/0008` 记了这两条边界。
- 测试 125 条（wasm-gc + js）、`bench.mjs --check` 五组计数与 70 项浏览器冒烟不变。

## [0.3.35] - 2026-12

**改了什么**

- **单格安装也走 parse memo**：`install_cell` 改为 `install_cell_with(..., true)`，复用 `parse_for_install` 的 64 槽解析缓存（原来只有批量安装走缓存）。同一个公式文本重复安装（列填充、重写公式、重复按键）不再重新 lex/parse；缓存键是展开命名区间后的文本，AST 只读共享。
- **安装引用列表复用**：`Sheet` 新增私有 `install_cells_scratch` / `install_rects_scratch`，`install_cell_with` 的 `collect_refs` 改为清空后复用暂存数组；`ALit` / `AOmitted` 直接跳过 `collect_refs`（字面量编辑不再分配两个空数组）。
- **基准（bench-gate，base 0.3.34 `8bb6de0`，同机同轮）**：`GATE: ok`，无退化（最大 107%，ns 级 `dependents` 噪声）；`a sheet holding 10000 rectangles` 8.61 ms → **2.28 ms**（26%）、`install 2000 rectangle formulas` 2.73 ms → **0.72 ms**（26%）、`install 2000 wide rectangle formulas (100 columns)` 2.17 ms → **0.31 ms**（14%）、`edit a cell that owns a rectangle` 1.53 µs → **525.6 ns**（34%）、`rewrite one rectangle on a sheet holding 10000 of them` 1.60 µs → **530.9 ns**（33%）、`rewrite the only rectangle on a 100k-cell sheet` 1.70 µs → **589.2 ns**（35%）、`edit a cell on a sheet holding 2000 rectangles` 324.4 ns → **144.4 ns**（45%）、`edit a literal cell on a 400 x 250 sheet` 281.7 ns → **120.3 ns**（43%）；`paste 2000` 同式 91% / 8 种 90%，`same-value edit under SUM(A1:A100)` 81%，`full recalculation of 2000 formulas` 94%。
- 文档：`docs/performance.md` 0.3.35 节、`docs/scope.md`、`docs/adr/0008`、`docs/publishing.md` 历史。

**为什么**

- 每次单格编辑/安装的固定成本里，重复解析同一公式文本与每次分配 `collect_refs` 结果数组占了明显一块；0.3.34 已经复用 sweep 暂存数组，这条补上安装路径。

**代价 / 边界**

- 暂存引用列表与 sweep 暂存数组一样挂在 `Sheet` 上（不可重入/并发安装，引擎本身单线程）；`install_*_scratch` 容量保留历史最大值。
- parse memo 对每个文本多一次 `String::hash` 与槽位比较；公式文本唯一且不重复的编辑会付这点固定成本（bench-gate 未出现退化）。
- 测试 125 条（wasm-gc + js）、`bench.mjs --check` 五组计数与 70 项浏览器冒烟不变。

## [0.3.34] - 2026-12

**改了什么**

- **sweep 暂存数组复用**：`Sheet` 新增一组私有 `sweep_*` 缓冲（`sweep_roots` / `sweep_affected` / `sweep_order` / `sweep_queue` / `sweep_stack` / `sweep_modes` / `sweep_poss` / `sweep_rows` / `sweep_cols` / `sweep_deps`）。`collect_affected`、`dfs_order`、`propagate_cycles`、`sweep` 开头 `clear()` 后复用，不再每次编辑新分配 `affected` / `queue` / `order` / `stack` / 游标数组；`set_cell_with`、`set_cells_with`、`recompute_all`、`recompute_all_untraced` 共用 `sweep_roots` 暂存根集合（单格编辑不再分配 `[i]`）。
- **`append_dependents`**：`dependents_of` 拆成 `append_dependents(sheet, node, out)` + 返回新数组的包装；BFS（`collect_affected` / `propagate_cycles`）改为复用 `sweep_deps`，不再为每个被访问节点分配一个结果数组；公开 `direct_dependents` 仍返回新数组，行为不变。
- **基准（bench-gate，base 0.3.33 `c821ae5`，同机同轮）**：`GATE: ok`，最大 113%（`install 2000 wide rectangle formulas (100 columns)`）；编辑类基准明显下降：`edit a literal cell on a 400 x 250 sheet` 465.3 ns → **326.5 ns**（70%）、`propagate along a 200-cell chain` 32.72 → **23.81 µs**（73%）、`edit a cell on a sheet holding 2000 rectangles` 511.3 → **394.0 ns**（77%）、`same-value edit under SUM(A1:A100)` 86%、`edit the only rectangle on a 100k-cell sheet` 90%；只读基准 91%–102%。
- 文档：`docs/performance.md` 0.3.34 节、`docs/scope.md`、`docs/adr/0008`、`README.md`、`docs/publishing.md` 历史。

**为什么**

- 每次编辑仍要为一次性的扫描工作分配一批临时数组（受影响集合、BFS 队列、DFS 的 order/stack/游标、每节点一份 `dependents_of` 结果）。小编辑的固定成本里这些分配占比明显。

**代价 / 边界**

- `Sheet` 多 10 个私有 `Array[Int32]` 字段（空表不分配，首次用到才增长）；`sweep_affected` / `sweep_order` 在一次 `sweep` 结束后仍保留容量（历史最大受影响集合的大小），这是用一点常驻内存换零分配。
- 暂存数组不可重入：同一个 `Sheet` 上不能并发/嵌套跑两次 `sweep`（引擎本来就单线程，公开 API 没有嵌套回调）；`direct_dependents` / `dependents_of` 仍返回新数组。
- 测试 125 条（wasm-gc + js）、`bench.mjs --check` 五组计数与 70 项浏览器冒烟不变；[ADR-0008](docs/adr/0008-known-limits-and-where-to-change.md) 记了这条边界。

## [0.3.33] - 2026-12

**改了什么**

- 新增公开 API `ranges_overlapping(sheet, col1, row1, col2, row2) -> Array[(Int32, Int32)]`：返回依赖矩形与查询矩形相交的目标格（查询矩形归一化并夹到表内，按行主序去重）。外层列树按 `c1 <= qc2 && max_c2 >= qc1` 剪枝，内层行树按 `r1 <= qr2 && max_end >= qr1` 剪枝，复用 `query_slots` 暂存；只返回矩形依赖（直接引用仍用 `direct_dependents` 点查询）。
- 删除恒 0 的 `SheetStats.tombstones` 字段；`webui/view.mbt` 去掉墓碑显示分支；`sheet_stats` 只报告活矩形、活跃列桶、最大桶、generation、累计重算。
- 新基准 `ranges overlapping A1:A10 with 10000 rectangles`：**5.33 µs**（100 个目标格，去重排序）；`range_index_wbtest.mbt` 在既有测试里补跨列、多区间、空交、越界断言（测试数保持 125）。
- 文档：`docs/performance.md` 0.3.33 节、`docs/scope.md`、`docs/adr/0008`、`docs/adr/0012`、`README.md`、`docs/onepager.md`、`cutoff/README.mbt.md`、`docs/publishing.md` 历史。

**为什么**

- 0.3.32 收尾的两条边界：矩形交叠查询不在公开 API，以及恒为 0 的墓碑字段仍会误导读者。

**代价 / 边界**

- `ranges_overlapping` 按轴对齐矩形查询并把目标格去重排序；直接单格引用不在其中；任意非轴对齐/几何查询仍要另建结构。
- 移除 `SheetStats.tombstones` 是公开结构字段变更（0.3.x）。
- `scripts/bench-gate.mjs`（base 0.3.32 `a8fde2b`）`GATE: ok`，最大 106%；125 测试（wasm-gc + js）、70 项冒烟、计数门禁不变。

## [0.3.32] - 2026-12

**改了什么**

- 区间索引改为**列/行两级区间树**：外层 `col_tree`（treap，节点按 `(c1,c2)` 分组列跨度，`max_c2` 剪枝）每个列节点挂一棵内层行区间树（按 `(r1,r2)` 分组，`max_end` 剪枝）；矩形只登记一次，与宽高无关。点查询走外层列树并在覆盖列跨度的节点查行树；单列单区间有快速路径。
- **直接删除 + 槽位复用**：槽位记录 `slot_col_node`/`slot_node`/`slot_pos`；节点 `slots` swap-remove、空行/空列节点从 treap 旋转删除并回收节点索引、槽位回 `free_slots` 复用。删除 `dead_ranges` / `compact_ranges` / `RANGE_RECLAIM_FLOOR` / `dead_range`；`sheet_stats` 的 `ranges` 是活矩形数，`tombstones` 保留字段恒 0，`buckets`/`max_bucket` 改为活跃列桶统计。
- **`ranges_of` 侵入式链表**：`ranges_head`/`ranges_tail : Paged[Int32]` + `slot_next_owned`；`precedent_list`、`dfs_order` 游标、`any_precedent_changed`、`trace_edges` 沿链表遍历；不再为每个公式格分配 `Array[Int32]`。
- 新基准 `install 2000 wide rectangle formulas (100 columns)`：**6.11–6.60 ms → 3.64 ms**（0.3.31 逐列登记 100 列）。
- 文档：新增 [ADR-0012](docs/adr/0012-2d-interval-tree-and-direct-deletion.md)，0009 标为被取代；`docs/performance.md` 0.3.32 节、`docs/scope.md`、`docs/design.md`、`docs/comparison.md`、`docs/adr/0001/0008`、`README.md`、`cutoff/README.mbt.md`、`docs/onepager.md`、`docs/publishing.md` 历史。

**为什么**

- 0.3.31 的三条边界：单轴每列行树让宽区间登记随列数线性增长；`ranges_of` 每公式格一个小数组；墓碑 + 压缩让槽位膨胀且需要重建。2D 区间树直接覆盖列跨度与行跨度；直接删除让槽位稳定复用；侵入式链表去掉每格分配。

**代价 / 边界**

- 不同列跨度/行区间的插入/删除是 treap 的期望 O(log)；相同跨度/相同区间仍 O(1) 追加（粘贴/填充快路径）。
- `SheetStats.tombstones` 保留但恒 0；`ranges` 数组长度是槽位高水位（由 `free_slots` 复用控制）；不做任意矩形交叠范围查询（只做编辑传播的点查询）。
- `scripts/bench-gate.mjs`（base 0.3.31 `e5030b3`）`GATE: ok`，最大 109%；125 测试（wasm-gc + js）、70 项冒烟、计数门禁不变。

## [0.3.31] - 2026-12

**改了什么**

- `range_by_col` 从「列 × 16 行桶」换为每列一棵**区间树**：treap 节点按 `(r1, r2)` 分组相同区间，`slots` 按登记顺序保存槽号；子树 `max_end` 剪枝，`r1 > row` 时只走左子树。插入迭代化（父指针 + 旋转），相同区间 O(1) 追加；`compact_ranges` 按旧→新槽号映射原地重写各节点 `slots`，只有出现空节点时才重建树。
- `sheet_stats.max_bucket` 仍是单列矩形条目数（由 `RangeTree.count` 维护）；`range_by_col` 改为私有字段，`RangeNode`/`RangeTree` 为包内类型。
- 新基准两条：`dependents of A16 with 10000 rectangles over A1` **39.59 µs → 15.6 ns**，`dependents of A1 with 10000 rectangles over A2` **35.46 µs → 17.1 ns**；既有 `dependents of A1 with 10000 rectangles in column A` **0.72 µs → 0.21 µs**（29%）。
- 文档：`docs/performance.md` 0.3.31 节（「何时换树」结案）、`docs/scope.md`、`docs/adr/0008`、`docs/adr/0001`、`README.md`、`cutoff/README.mbt.md`、`docs/onepager.md`、`docs/publishing.md` 历史。

**为什么**

- ADR-0008 的替换点：行桶仍有「同一行桶 1 万条不覆盖查询行也要全扫」与「长矩形按行桶重复登记」两类结构性成本；区间树把点查询变成 O(log n + k)、登记变成每列 1 个条目（相同区间共享节点）。

**代价 / 边界**

- 每个不同区间一个树节点（含 left/right/parent/max_end/prio/slots），大量不同区间时插入 O(log n)；相同区间（粘贴/填充常见）只追加槽号。
- 点查询只按行索引（每列一棵树），不做二维区间查询；删除仍是墓碑 + 压缩（ADR-0009）。
- `scripts/bench-gate.mjs`（base 0.3.30 `8a15eb9`）`GATE: ok`，最大 108%；125 测试、70 项冒烟、计数门禁不变。

## [0.3.30] - 2026-12

**改了什么**

- `range_by_col` 在列桶下面加第二级行桶（`RANGE_ROW_BUCKET = 16` 行，按列惰性分配）：矩形登记到覆盖的每个列 × 行桶，`dependents_of` 只扫 `range_by_col[col][row / 16]`，命中行区间检查与墓碑过滤不变；`compact_ranges` 整桶重建。
- `sheet_stats` 的 `max_bucket` 改为一个「列 × 行桶」里的最大矩形数（`buckets` 仍是有矩形的列数）；文档措辞同步。
- 新增基准 `dependents of A1 with 10000 rectangles in column A`：**37.10 µs → 0.71 µs**（约 52×），达成评审表「列桶 1 万条时 `dependents_of` ≤ 2 µs」。
- `scripts/bench-gate.mjs` 在计轮之前先丢弃一次预热运行：同一台机器上第一次整套基准会把前六条跑快约 1.5×，交替轮次 + best-of-2 会把唯一一次冷运行永远留给先跑的 base，导致 6 项假退化。
- 文档：`docs/performance.md` 0.3.30 节、`docs/scope.md` 条目、`docs/adr/0008` 说明、`docs/publishing.md` 历史。

**为什么**

- 评审功能/性能表最后一项未达标：列桶 1 万条时列里所有矩形都要扫一遍；按行分桶后单格查询只看覆盖它所在行桶的矩形。
- bench-gate 的冷启动偏差是本轮本地验证抓到的：已把预热运行计入校验流程，且本地验证以 0.3.29 为 base 得 `GATE: ok`（最大 109%）。

**代价 / 边界**

- `open a 400 x 250 sheet` 不为行桶分配数组（列级 `None` 惰性分配）；`sheet_stats` 多扫一层行桶（O(列 × 行桶)）。
- 矩形登记成本随覆盖行桶数增长（宽 × 行桶跨度），整表跨度的极端矩形登记条目更多；完整区间树仍留在 ADR-0008 的替换点。

## [0.3.29] - 2026-12

**改了什么**

- 新增 `scripts/bench-gate.mjs`：`--base <ref>` 用临时 git worktree 检出 base，在 base 与 HEAD 交替跑 `moon bench cutoff`（`--rounds` 默认 2，取 best mean），HEAD 超过 base 的 `1 + tolerance`（默认 0.15）即失败；两边都有的基准才比较；`cutoff/*.mbt`（忽略 `api.mbt` 与 `*_test.mbt`）无改动时跳过。
- CI 新增 `bench-gate` job（仅 `pull_request`，`fetch-depth: 0`，base 取 `github.event.pull_request.base.sha`）。
- 文档：`docs/performance.md` 0.3.29 节、`docs/scope.md` 条目、`docs/publishing.md` 历史。

**为什么**

- 评审红线「计时门禁（>15% 退化即红，基线入库）」。绝对基线跨机器不可比、同机也漂 50%；同机同轮对比 base commit 把机器速度约掉，门限就是 15%。

**代价 / 边界**

- 只在 pull_request 跑（push main 不跑）；本地验证以 0.3.26 为 base：所有既有基准 ≤108%，`GATE: ok`。
- 不替代 `bench.mjs --check` 的计数门禁；bench-gate job 每次 PR 多跑两轮基准（约 1–2 分钟）。

## [0.3.28] - 2026-12

**改了什么**

- 把 `formulas`、`texts` 从 `Paged[T]` 改回密集 `Array`；`fwd`、`bwd`、`ranges_of` 继续用 256 格/页的 `Paged[T]`。
- 文档：`docs/performance.md` 0.3.28 节、`docs/scope.md`、`docs/validation.md` 第 36 条、`docs/publishing.md` 历史。

**为什么**

- 0.3.27 分页范围过大：对比脚本量出 `full recalculation of 2000 formulas` 384.7 → 675.0 µs（175%）、`edit a literal cell` 402.3 → 473.1 ns（118%）。全量重算扫 `0..<n` 的 `formulas` 和每次安装写 `texts`/`formulas` 都被分页查表拖慢。

**代价 / 边界**

- open 400×250 表 2.41 → 1.65 ms（比 0.3.27 的 1.04 ms 慢，但仍比 0.3.26 快 32%）；full recalc 369 µs、edit literal 477.7 ns、所有既有基准在 15% 内。
- `values` 仍密集（`eval_ast` 签名要求）；分页只覆盖三个依赖索引。

## [0.3.27] - 2026-12

**改了什么**

- `eval_criteria_multi` 支持所有范围参数同形状时直读矩形（SUMIFS/COUNTIFS）；`PRODUCT`/`MEDIAN`/`CONCAT` 的 `ARange` 直接遍历，不再经 `collect_values`。越界仍按 `#REF!`，形状不同仍回退旧路径。
- 新增 `trace_on` 与 `set_cell_untraced` / `set_cells_untraced` / `recompute_all_untraced`：不记录逐格 trace，计数与 changed 集合一致，`trace_truncated == false`。
- 新增 `cutoff/paged.mbt`：`Paged[T]` 256 格/页惰性分配；`formulas`、`texts`、`fwd`、`bwd`、`ranges_of` 改为分页列，`values` 保持密集。
- 新增 7 条引擎基准（SUMIFS/COUNTIFS/PRODUCT/MEDIAN/CONCAT 各一条、5000 消费者有/无 trace 各一条）。

**为什么**

- 上一版只把 `SUMIF`/`AVERAGEIF`/`COUNTIF` 接上直读，剩下五个 `collect_values` 调用方还是每次分配展开数组。
- 评审要求 `want_trace` 开关与 `new_sheet` 惰性分页；打开 10 万格新表不应先零初始化 11 个数组。

**代价 / 边界**

- SUMIFS 34.84 → 24.59、COUNTIFS 20.39 → 18.63、PRODUCT 14.67 → 7.77、MEDIAN 21.57 → 15.63、CONCAT 17.70 → 12.29 µs；`open a 400 x 250 sheet` 2.35 → 1.04 ms。
- `values` 仍是密集数组（`eval_ast` 取 `Array[Value]`）；宽表上 trace 开销本来就在 ~1% 内。
- 形状不同的 SUMIFS/COUNTIFS 与标量范围参数仍走旧路径。

## [0.3.26] - 2026-12

**改了什么**

- `eval_criteria_fn` 对单矩形参数改为直读：`SUMIF`/`AVERAGEIF`/`COUNTIF` 不再经 `collect_values` 生成 `Array[Value]`；带 `sum_range` 且两矩形同形状时同步遍历，形状不同回退旧路径。抽出 `finish_criteria` 保持两条路径输出一致。
- 新增两条基准：`change a literal cell under SUMIF over A1:A1000`、`change a literal cell under COUNTIF over A1:A1000`。
- 文档：`docs/performance.md` 0.3.26 节、`docs/scope.md` 0.3.26 条目、`docs/publishing.md` 历史。

**为什么**

- 0.3.22 只覆盖了 `SUM`/`AVERAGE`/`MIN`/`MAX`/`COUNT`/`COUNTA`；`SUMIF`/`COUNTIF` 仍按面积展开数组，1000 格条件下每次编辑多分配并填充 1000 个 `Value`。

**代价 / 边界**

- SUMIF 20.04 → 11.28 µs、COUNTIF 17.98 → 11.83 µs；`SUMIFS`/`COUNTIFS`、`PRODUCT`、`MEDIAN`、`CONCAT` 仍走 `collect_values`。
- 同形状条件是刻意保守的：形状不同的矩形仍走旧的按位置配对 + 长度检查路径，语义不变。

## [0.3.25] - 2026-12

**改了什么**

- 新增 `trace_html(sheet, report)`：把一次重算导成单文件离线 HTML——计数卡片（visited / recomputed / skipped / changed / cycles / trace 行）、内嵌 SVG 传播子图（沿 `trace_edges` 分层，节点按 root / input_changed / cutoff / cycle 着色）、与 `trace_csv` 同序的逐格 trace 表；所有文本 HTML 转义，页面不引用任何外部脚本/样式。
- 页面工具栏新增「传播报告 HTML」按钮（下载 `cutoff-report-<date>.html`），命令行新增 `--html`（打印同一份）；`ui smoke` 新增一条断言（70 项），引擎测试新增 `report_html_wbtest.mbt`（125 个测试）。
- 文档：README 页面/导出说明、`docs/scope.md` 0.3.25 条目、`docs/validation.md` 第 35 条（HTML 转义兜底 bug 被新测试当场抓到）。

**为什么**

- 评审表「单文件 HTML 报告：离线可开，内嵌 trace + 图 + 计数」缺失；CSV 要表格软件，页面要服务器，单文件 HTML 可以直接作为评审附件打开。
- 报告只读同一份 `RecalcReport` / `trace_edges` / `stoppers_with`，不另走一遍图，所以不会和页面、CSV 的数字打架。

**代价 / 边界**

- 图是分层布局而不是原页面的力导向图；层级很深的链（512 格）会很高，放在 `overflow:auto` 的容器里滚动；导出大小随 trace 行数线性增长。
- 不走 `cutoff_api` 协议（页面和命令行直接调用引擎）；没有把 HTML 报告加进 `verify-live`。

## [0.3.24] - 2026-12

**改了什么**

- 新增 `cutoff/convergence_wbtest.mbt`：
  - `convergence: 10,000 deterministic edit sequences match a full recomputation`——4×4 表、每序列 3 次随机编辑，之后调用一次 `recompute_all`，逐格必须与增量状态相同；
  - `counts: recomputed + skipped == visited and changed names every changed cell`——每次编辑都校验 `recomputed + skipped == visited`、`cycles <= recomputed`、`changed == changed_cells.length()`、`changed` 等于编辑前后值真正变化的格数；
  - `differential: 100,000 edits against the naive oracle`——固定种子，每轮都与朴素实现逐格对拍。
- 解析器随机串测试从 1,500 条加到 **100,000 条**（固定种子，只允许 Ok / 带位置的 Err）。
- 新增本 `CHANGELOG.md`。

**为什么**

- 评审口径要求「增量」必须是可验收的性质：任意编辑序列之后做一次全量重算必须与增量结果相同，否则环标记、`changed_gen`、墓碑或矩形索引的残留状态不会被值类测试发现。
- 计数不变量里 `recomputed` 已包含环格（`cycles` 是它的子集），所以正确形式是 `recomputed + skipped == visited`，不是把 `cycles` 再加一遍。

**代价 / 边界**

- 测试数从 121 增加到 124，测试时间 wasm-gc 约 1.4s → 2.7s、js 约 1.7s → 4.1s；仍然远低于 CI 超时。
- 不改引擎行为；只加强验证与文档。

## [0.3.23] - 2026-12

**改了什么**

- `parse_for_install` 从单格 `last_text/last_ast` 改为 64 槽按 `String::hash` 直接映射的 AST 缓存（冲突覆盖，解析错误不缓存）。
- `trace_csv` 复用 changed 集合、`write_cell_name` 直写地址、`StringBuilder(capacity=…)`、`get_or_default` 去 Option 分配、`trace_edges` 不再逐格分配 `precedent_list`。
- README 顶部加官网六条验收标准对照表与三层定位一句话。

**为什么**

- 外部报告：8 种公式循环粘贴时单格缓存每格都 miss（3.14 ms），`trace_csv` 512 行 421.8 µs。
- 评审需要 30 秒内看到每条标准对应的证据。

**代价 / 边界**

- 8 种公式粘贴 3.14 → 0.84 ms；512 行 trace_csv 421.8 → 241.8 µs；输出逐字节不变。
- 直接映射冲突时会重复解析（只影响速度，不影响结果）；64 槽缓存每个 Sheet 多占 64 个槽位。

## [0.3.22] - 2026-12

**改了什么**

- `dfs_order` 栈上每层改存游标（`bwd` 下标 / 矩形下标 + 行 / 列），不再为每个节点分配 `precedent_list` 数组。
- `SUM`/`AVERAGE`/`AVG`/`MIN`/`MAX`/`COUNT`/`COUNTA` 直接在矩形上累加，不再经 `collect_values` 建中间 `Array[Value]`。

**为什么**

- 外部报告：同一个 `SUM(A1:A1000)` 矩形在一次按键里被物化两次（DFS 与求值各一次），比真正求和还贵。

**代价 / 边界**

- 同值编辑 12.1 → 5.45 µs，真重算 22.2 → 11.41 µs，2000 公式整表重算 446 → 368 µs。
- `precedent_list` 保留给 `direct_precedents` 公共 API；`SUMIF`/`COUNTIF` 等仍走 `collect_values`。

## [0.3.21] - 2026-12

**改了什么**

- 按列维护本代变化行水位（`changed_col_stamp` / `changed_row_min` / `changed_row_max`），`any_precedent_changed` 对范围是 O(宽)。
- `paste 2000` / `install 2000` 不再把 `new_sheet` 包进计时；新增 `open a 400 x 250 sheet`。

**为什么**

- 外部报告：`SUM(A1:A1000)` 早停检查每次按键按面积扫 10.5 ns/格。

**代价 / 边界**

- 同值编辑 28.4 → 22.4 µs（100 格版 3.7 → 3.2 µs）；建表 3.2 ms、粘贴 1.96 ms 分开计。
- 水位只会过近似（两次变化夹着范围时多报一次 true），不会漏。

## [0.3.20] - 2026-12

**改了什么**

- `trace_edges` 不再对每条前驱扫整条 trace；`report_json` 的边只算一次。
- `scripts/bench.mjs --check` 把 5 组计数变成 CI 门禁；`scripts/verify-live.mjs` 验证线上站点。

**为什么**

- 同一个平方级形状在导出路径里又出现了一次；计数是最稳的门禁。

**代价 / 边界**

- `set` 3.09 → 2.75 ms，`trace` 1.99 → 1.44 ms；`verify-live` 打公网，刻意不进 CI。

## [0.3.19] - 2026-12

**改了什么**：`explain_steps` 返回 `(steps, cut)`，协议多 `truncated`，面板在截断时写「只画了前 96 步」。

**为什么**：`explain_cell` 超过 96 步时把前缀当全量。

**代价 / 边界**：`explain_cell` 保持旧形状；截断仍不补全。

## [0.3.17] - 2026-12

**改了什么**：冷启动 `moon add` 三次实测 188 / 319 / 448 秒写进 README；补 `moon add --upgrade` 的正确升级路径。

**为什么**：外部使用者复现时发现 `moon update` 不改写死的版本，再 `moon add` 会被拒。

**代价 / 边界**：纯文档修正，无引擎变化。

## [0.3.16] - 2026-12

**改了什么**：补四种环形状的测试，修第二轮外部运行指出的文档小错。

**为什么**：环语义（在环上 vs 被环污染）只在少数形状上被钉住。

**代价 / 边界**：纯测试与文档。

## [0.3.15] - 2026-12

**改了什么**：修第一轮外部运行暴露的文档与模板错误。

**为什么**：别人按 README 在新目录 `moon add` 时的实际体验。

**代价 / 边界**：纯文档。

## [0.3.14] - 2026-12

**改了什么**：协议加 `explain` / `cycle`；流程改为 Issue → 分支 → PR → 自审合并。

**为什么**：页面能答的四个问题里协议只有两个；改动需要可追溯记录。

**代价 / 边界**：`cycle` 对不在环上的格子返回空数组而不是错误。

## [0.3.13] - 2026-12

**改了什么**：`error_source` / `cause` 错误溯源；JS 协议层两处平方级循环改掉；新增 `visited == 闭包` 随机断言。

**为什么**：`cutoff_reason` 只解释跳过，不解释错误从哪来。

**代价 / 边界**：`why` 0.77 → 0.06 ms；环与污染仍分开报告。

## [0.3.12] - 2026-12

**改了什么**：`trace_rows` / `trace_truncated` 自报 trace 上限（512）；CLI、页面、面板写明「只留前 512 格」。

**为什么**：`report_json` 之前写 `visited=6016` 而节点只有 512，没人知道那是前缀。

**代价 / 边界**：上限仍是 512；只把事实说出来。

## [0.3.11] - 2026-12

**改了什么**：整表重算的 `cutoff_reason` 返回 `None`；改名/删名/开切片后关闭回放。

**为什么**：整表重算没有传播前沿，旧口径会把「重算后没变」误报成停点。

**代价 / 边界**：`full` 报告没有停点可问，面板直说「整表重算」。

## [0.3.10] - 2026-12

**改了什么**：`cutoff_api` 加 `why` / `trace`；`report_json` 节点加 `stopped_by`；Node 示例打印停点。

**为什么**：页面外（JS/Node）也要能问「为什么停」。

**代价 / 边界**：协议字符串接口不变，只是多两个命令。

## [0.3.9] - 2026-12

**改了什么**：`cutoff_reason` 因果解释、12 步回放、382 格逐行清单页、Node 直接调用 JS 产物。

**为什么**：trace 是逐格账本，但「为什么这一格被跳过」需要一句话答案。

**代价 / 边界**：停点只沿本次 trace 的边走，不凭图补故事。

## [0.3.8] - 2026-12

**改了什么**：`trace_csv(sheet, report)`、CLI `--trace`、工具栏「传播报告」按钮（ADR-0011）。

**为什么**：重算报告需要能带走的文件，且不能另走一遍图造成不一致。

**代价 / 边界**：CSV 512 行上限（0.3.12 起自报）。

## [0.3.7] - 2026-12

**改了什么**：体检加「名字定义了却没人用」；命令行接受 `--name=预算=A1:B2`；名称框自动补全。

**为什么**：静态体检与输入体验的剩余小缺口。

**代价 / 边界**：体检规则仍然只报四类，不是完整 lint。

## [0.3.6] - 2026-12

**改了什么**：体检加「名字盖住的格子里一个数字也没有」。

**为什么**：`=SUM(空区域)` 会静默给 0。

**代价 / 边界**：只提醒，不阻止。

## [0.3.5] - 2026-12

**改了什么**：命令行 `--name` / `--names`；控制台名称框支持删除。

**为什么**：命名区间不能只有库 API 能用。

**代价 / 边界**：名字存在 Sheet 内，不随 xlsx 持久化（没有 xlsx）。

## [0.3.4] - 2026-12

**改了什么**：「求值过程」与 `lint` 先展开命名区间再解析。

**为什么**：带名字的公式之前一条解释步骤也没有。

**代价 / 边界**：展开发生在解析前，求值器不变。

## [0.3.3] - 2026-12

**改了什么**：批量安装加一格解析记忆（`install_cell_cached`）。

**为什么**：粘贴一列相同公式时解析占一次安装的大半。

**代价 / 边界**：粘贴 2000 格相同公式 4.7 → 2.9 ms；只覆盖重复文本。

## [0.3.2] - 2026-12

**改了什么**：墓碑矩形压缩从 O(格子数) 降为 O(活矩形 + 列数)。

**为什么**：摘一条矩形曾经重建整张索引表。

**代价 / 边界**：一张只有一条 `SUM` 的表上 5.9 → 1.9 µs；上万条矩形仍待区间树（ADR-0008）。

## [0.3.1] - 2026-12

**改了什么**：数字判据把能解析成数字的文本按数字比（`=COUNTIF(A1:B1,">0")`）。

**为什么**：第一语料 5612 → 5614，与 Excel 对齐；这是判据语言里唯一一次强转。

**代价 / 边界**：`=A1+1` 仍拒绝文本。

## [0.3.0] - 2026-12

**改了什么**：命名区间（解析前替换成区间文本）、`set_name` / `remove_name` / `names_of`、控制台名称框与 localStorage 恢复（ADR-0010）。

**为什么**：公式里写 `预算` 比写 `A1:B2` 可读。

**代价 / 边界**：定义/删除名字会重装提到它的格子。

## [0.2.1] - 2026-12

**改了什么**：`AND`/`OR` 忽略引用来的文本与空格子，没有逻辑值时给 `#VALUE!`。

**为什么**：第三语料 C 抓到 3 格加 2 格下游与 Excel 不一致。

**代价 / 边界**：字面量文本仍是 `#TYPE!`。

## [0.2.0] - 2026-12

**改了什么**：新增 `CHOOSE`/`FIND`/`SUBSTITUTE`/`SQRT`，另开 800 格第二语料。

**为什么**：函数覆盖补齐，且不污染已引用的第一语料数字。

**代价 / 边界**：第二语料一致率 96.7%，逐函数门禁。

## [0.1.9] - 2026-12

**改了什么**：修正 `AVERAGEIF` 分母（`""` 判据匹配空格子时返回 `#DIV/0!`）。

**为什么**：第二语料跨引擎对拍抓到。

**代价 / 边界**：语义与 Excel 对齐。

## [0.1.8] - 2026-12

**改了什么**：新增 12 个函数（SUMIFS/COUNTIFS/AVERAGEIF、ISERROR/ISBLANK/ISNUMBER/ISTEXT、MEDIAN、ROUNDUP/ROUNDDOWN/TRUNC、POWER）。

**为什么**：常用函数缺口。

**代价 / 边界**：新增第二语料覆盖。

## [0.1.7] / [0.1.6] / [0.1.5] / [0.1.4] / [0.1.3] / [0.1.2] / [0.1.1]

- **0.1.7**：省略的文本实参读作空串（`=LEFT(,1)`）。
- **0.1.6**：文本函数原样传出错误值（`=RIGHT(错误格,3)` 不再给 `"SE!"`）。
- **0.1.5**：布尔上下文里的文本判 `#TYPE!`（`=NOT("a")` 不再是 `FALSE`）。
- **0.1.4**：聚合里的文本字面量判 `#TYPE!`（`=MAX("a")` 不再给 0）。
- **0.1.3**：省略实参读作 0，`SUMIF` 增加第三参数 `sum_range`。
- **0.1.2**：`version()` 字符串跟随发布版本（之前 0.1.1 里还写着 0.1.0）。
- **0.1.1**：`COUNT`/`COUNTA`/`SUMIF`/`COUNTIF` 容忍坏格子（跨引擎对拍找到的）。

## [0.1.0] - 2026-11

首个版本：MoonBit 增量重算引擎（公式解析、依赖图、区间矩形索引、DFS 后序、early cutoff）、命令行、示例与用 MoonBit 写的控制台页面；Apache-2.0。
