# 发布到 mooncakes

`shine-gengar/cutoff@0.3.53` 已经在注册表上。这份文件只记**下一次发布**要做什么，以及上次踩过的地方。

## 为什么模块叫 `shine-gengar/cutoff`

mooncakes 给每个账号一个独立命名空间，模块名的第一段必须是发布它的那个账号。用 GitHub 登录时账号就是 GitHub 用户名，而仓库也在这个用户名下，所以两者对齐——`cutoff-labs/cutoff` 那种「项目名当组织名」的写法，只有在注册表里真的存在这个账号时才发得出去。

## 一次发布

```bash
moon login                 # 需要真实终端；成功后写 ~/.moon/credentials.json
moon fmt && moon check --deny-warn && moon test && moon test --target js
moon publish --dry-run     # 打印 Server status，并把包解压后再跑一次 moon check
moon publish
```

`--dry-run` 不是走个过场：它把 zip 解到一个临时目录、在那里重新 `moon check`，所以能提前发现「本地能编、包里缺文件」。`moon package --list` 可以先看会传哪些文件。

**引擎发布后同步工具 pin**：`tools/xlsx-check` 是独立包 `shine-gengar/xlsx-check`（独立模块），`tools/xlsx-check/moon.mod` 里把 Cutoff pin 在已发布的版本（当前 `0.3.53`），`moon add` 的消费者不会拉入它（`.moonignore` 排除 `tools/`）。发布新的 Cutoff 版本后，在 release commit 里把这一行改成刚发布的版本，并在 `tools/xlsx-check` 里重跑 `moon update && moon test --target js`；发布前不要把它改成尚未上架的新版本，否则 `template-check` CI job 会解析不到依赖。

**`shine-gengar/cutoff@0.3.53` 已发布（2026-12）**：把 `[Unreleased]` 的代码结构整理正式发布（`engine.mbt` / `functions.mbt` / `webui/main.mbt` / `view.mbt` 拆分，无公开 API 与行为变化，`pkg.generated.mbti` 零 diff）；CI 三平台新增 `scripts/check-moonc-version.mjs` 显式断言 `moonc ≥ 1.0.0-rc3`；`NOTICE` 补记 `moonbitlang/x` 在 `moon.mod` 声明 Apache-2.0（仓库根用 `licenserc.toml`）；README / README.en 测试数措辞改为「132 过 / 1 跳过（共 133 条）」；`docs/adoption.md` 的历史冷启动输出加注；`version()` / `moon.mod` 0.3.53，bundle 重打（source hash `a8ee12f7f6c47abd`）；发布包 87 个文件，压缩 350 KB / 解压 898 KB，`moon publish` 200 OK，解包后 `moon check` 通过。

**`shine-gengar/cutoff@0.3.52` 已发布（2026-12）**：安全审计加固（64 MB 输入上限、262144 存储格上限、JSON/Markdown/HTML 转义、导出文件名与本地服务加固、CI 供应链收紧）与 5 处验收反馈修复（lint fill-break 默认 block 模式、规则标签与 `--ignore`、`--lint-mode=pair`；`set_name` 重名抛 `NameExists` 并新增 `redefine_name`；三份 CSV 默认带表头且表格裁到活跃矩形，新增 `CsvOptions` 与 CLI `--csv` / `--full` / `--no-header`；`RecalcReport` / `ErrKind` / xlsx-check `Issue` 补 `Show`；`letters_of_col` 返回 `String?`）；测试 131 → 133（132 默认 + 1 nightly）；`version()` / `moon.mod` 0.3.52，bundle 重打（source hash `f38727bbc1379bc2`）；发布包 81 个文件，压缩 343 KB / 解压 890 KB，`moon publish` 200 OK，解包后 `moon check` 通过。

**`shine-gengar/cutoff@0.3.51` 已发布（2026-12）**：文档与验收收尾——README / README.en 补 `moonc ≥ 1.0.0-rc3` 门槛与 rc3 实测；`docs/adoption.md` 增 rc3 复核（rc2 保留为历史记录）；`docs/validation.md` 两处 127 → 131；`moon.mod` / `version()` 0.3.51，bundle 重打（source hash `e4320107211dc32b`）；发布包 81 个文件，压缩 335 KB / 解压 865 KB，`moon publish` 200 OK，解包后 `moon check` 通过。

**`shine-gengar/cutoff@0.3.50` 已发布（2026-12）**：非破坏性新增 A1 地址 API（`set_a1(sheet, "C1", "=A1*2")`、`value_a1(sheet, "C1")`）与结构化 trace（`trace_entries(report) -> Array[TraceEntry]`，`why` 直接是 `TraceWhy` 枚举）；控制台 `GNode.why` / 「为什么」面板 / 回放文案改用 `TraceWhy` 比较而不是字符串；新增 `moon bench` 场景「open and first edit the last row of a 400 x 250 sheet」（共 41 个），`scripts/bench-gate.mjs` 的机器无关门禁从 open/alloc（实测 0.025、上限 1.0，40× 冗余）换成 open+末行首次编辑/alloc（上限 20，实测约 11.6）；文档同步测试数 129 → 130（另有 1 条 nightly `#skip` 收敛测试，`--include-skipped` 共 131）。发布包 81 个文件，压缩 328 KB / 解压 849 KB，`moon publish` 200 OK，解包后 `moon check` 通过。

**独立模块 `shine-gengar/xlsx-check@0.1.0` 已发布（2026-12）**：xlsx 模板体检的 CLI + GitHub Action + 浏览器 bundle 独立成包，依赖 `shine-gengar/cutoff@0.3.47` 与 `moonbitlang/mbtexcel@0.4.1`。发布时把 `tools/xlsx-check` 复制到仓库外干净目录再 `moon publish`（仓库内会继承根 `.moonignore` 的 `tools/` 排除规则，打出空包）；`--dry-run` 返回 202、正式发布 200 OK，包内 24 个文件（含 `webui/`），解包后 `moon check` 通过。

**独立模块 `shine-gengar/xlsx-check@0.1.1` 已发布（2026-12）**：依赖 `shine-gengar/cutoff@0.3.48`（`INDEX`/`MATCH` 与 `#N/A`）；把全部工作表铺成一张虚拟 Cutoff 表以真正求值跨表引用/范围/命名区间与跨表环，新增 `--all-sheets` 合并报告与多工作表 fixture。同样从仓库外副本发布：`--dry-run` 返回 202、正式发布 200 OK，包内 26 个文件，解包后 `moon check` 通过。

**独立模块 `shine-gengar/xlsx-check@0.1.2` 已发布（2026-12）**：面向消费者的修补——文首写明 CLI/示例/网页限 js 后端（当时 `core/` 也声明 `+js`；`mbtexcel` 支持 native+js+wasm、只是不支持 wasm-gc，0.1.3 更正并放宽 `core/`）、README 库示例改为可编译的 `try ... catch { @xlsxcheck.Failure(msg) => ... }` 并补上 `moon add moonbitlang/x`、新增 CI 实测的 `examples/consumer/` 与不需要 MoonBit 工具链的 Node 一行 CLI `bin/xlsx-check.mjs`（复用网页 bundle；根 `.moonignore` 排除 `bin/` 与 `package.json`）；依赖 `shine-gengar/cutoff@0.3.49`，浏览器 bundle 重打（source hash `28c9e9bdc088d679`）。同样从仓库外副本发布：`--dry-run` 返回 202、正式发布 200 OK，包内 29 个文件（含 `examples/consumer/`），解包后 `moon check` 通过。

**独立模块 `shine-gengar/xlsx-check@0.1.3` 已发布（2026-12）**：复核修补——`examples/consumer` 体检有问题时退出 1（`opts.soft` 跳过；预算 0、读取失败 2），`core/` 的 `supported_targets` 放宽为 `native+js+wasm`（CI 检查 native 与 wasm；wasm-gc 仍缺 `mbtexcel` 上游声明），文档归因更正为 `mbtexcel` 支持 native+js+wasm、只是不支持 wasm-gc，judge 页与中英文 README 首屏给出不依赖 GitHub Pages 的入口（mooncakes 文档、60 秒演示脚本、空目录跑发布包），`scripts/verify-live.mjs` 对 503 重试；依赖 `shine-gengar/cutoff@0.3.49`，bundle 重打（source hash `3916ef231359e1e0`）。同样从仓库外副本发布：`--dry-run` 返回 202、正式发布 200 OK，包内 29 个文件（含 `examples/consumer/`），解包后 `moon check` 通过。

**独立模块 `shine-gengar/xlsx-check@0.1.4` 已发布（2026-12）**：文档与体量校准——明确 Node 一行 CLI `bin/xlsx-check.mjs` 与 `web/vendor/xlsx-check.mjs` 在仓库根目录、被 `.moonignore` 排除，不随包发布（需 clone 仓库）；工具 README 补 native / wasm CI 证据（`moon check --target native ./core`、`--target wasm ./core` 日志）；评委页补独立包体量（约 240 KB / 24 个文件）与 native/js/wasm 说明；依赖 `shine-gengar/cutoff@0.3.49`，bundle 重打（source hash `28db61159b7e032f`）。同样从仓库外副本发布：`--dry-run` 返回 202、正式发布 200 OK，包内 29 个文件（压缩 70 KB / 解压 180 KB），解包后 `moon check` 通过。

**独立模块 `shine-gengar/xlsx-check@0.1.5` 已发布（2026-12）**：评审 API 与单文件 Release CLI——`CheckOptions::default()` + `with_edits` / `with_slices` / `with_all_sheets` 等 builder、`check_issues(...) -> Array[Issue]`、`Status` 枚举、单文件 `xlsx-check.mjs` 资产（GitHub Release `xlsx-check-v0.1.5`，顶部注释内嵌完整 `NOTICE` 与 `LICENSE`，sha256 `8caa803f3108eaf37ca39952a9569790c04dc17464f3b9c1d9634eda367e7c0c`，`releases/latest/download/xlsx-check.mjs` 下载字节一致并实测 budget 退出 0 / sample 退出 1 / multisheet `--all-sheets` 退出 0）、`docs/adoption.md` 互动记录；依赖 `shine-gengar/cutoff@0.3.50`，bundle 重打（source hash `968c28c141343ced`）。同样从仓库外副本发布：`--dry-run` 返回 202、正式发布 200 OK，包内 29 个文件（压缩 71 KB / 解压 186 KB），解包后 `moon check` 通过。

**独立模块 `shine-gengar/xlsx-check@0.1.9` 已发布（2026-12）**：同步 Cutoff 依赖 pin 到 `0.3.53`（结构整理版，无 API 或行为变化）；`moon.mod` / `package.json` 0.1.9，browser bundle 重打（source hash `c8c0363364398cf9`），单文件资产 GitHub Release `xlsx-check-v0.1.9`（顶部注释内嵌完整 `NOTICE` 与 `LICENSE`，sha256 `00111f7ad130dc4b48215a84ee1ff680d9e6de9f681276b6e9c16e46f3f99532`，4.23 MB）；从仓库外副本发布：`moon publish --dry-run` 返回 202、`moon publish` 200 OK，包内 29 个文件（压缩 76 KB / 解压 202 KB），解包后 `moon check` 通过。

**独立模块 `shine-gengar/xlsx-check@0.1.8` 已发布（2026-12）**：同步 Cutoff 依赖 pin 到 `0.3.52`，并同步 0.3.52 的体检与导出约定（lint block/pair 模式、`LintOptions` / `check_bytes_with_lint` / `check_issues_with_lint`、规则标签与 `--lint-mode` / `--ignore`、`lint.csv` 增 `rule` 列、slice CSV 增 `cell,text` 表头、`Issue` / `IssueKind` `Show`、`sample.xlsx` 默认 6 项问题）；`moon.mod` / `package.json` 0.1.8，browser bundle 重打（source hash `8f21af9b48d7c8c0`），单文件资产 GitHub Release `xlsx-check-v0.1.8`（顶部注释内嵌完整 `NOTICE` 与 `LICENSE`，sha256 `8b77841b7eb09bc6c247518093e85da7b76f24edfa5fd6e4b72ff245893d5e27`，4.23 MB）；从仓库外副本发布：`moon publish --dry-run` 返回 202、`moon publish` 200 OK，包内 29 个文件（压缩 76 KB / 解压 202 KB），解包后 `moon check` 通过。

**独立模块 `shine-gengar/xlsx-check@0.1.7` 已发布（2026-12）**：同步 Cutoff 依赖 pin 到 `0.3.51`；`moon.mod` / `package.json` 0.1.7，browser bundle 重打（source hash `364a02ad47a48a5e`），单文件资产 GitHub Release `xlsx-check-v0.1.7`（顶部注释内嵌完整 `NOTICE` 与 `LICENSE`，sha256 `d4e43625ba2f5cd86937a65e2851eaff2aea08956f57a72affb14b6148f19d14`）；从仓库外副本发布：`--dry-run` 返回 202、正式发布 200 OK，包内 29 个文件（压缩 72 KB / 解压 187 KB），解包后 `moon check` 通过。

**独立模块 `shine-gengar/xlsx-check@0.1.6` 已发布（2026-12）**：修复非 `--soft` 报告自称 `--soft`——JS 桥接 `xlsx_check(..., soft)` 补 `soft` 参数并透传（`bin`/单文件传真实标志，浏览器页面没有退出码、固定传 `false`），新增白盒 / CI / 浏览器 smoke 断言；单文件资产 GitHub Release `xlsx-check-v0.1.6`（顶部注释内嵌完整 `NOTICE` 与 `LICENSE`，sha256 `14f557095404e883c63678cf0fea75a3607af698d6036a973e9bb152553bee0c`）；依赖 `shine-gengar/cutoff@0.3.50`，bundle 重打（source hash `08ecc6b7095e1e7e`）。从仓库外副本发布：`--dry-run` 返回 202、正式发布 200 OK，包内 29 个文件（压缩 72 KB / 解压 187 KB），解包后 `moon check` 通过。

## 名字和版本

- 模块名改一次要动六处：`moon.mod`、`cmd/cutoff/moon.pkg`、`examples/recalc/moon.pkg`、`webui/moon.pkg`、`docs/onepager.md`、`webui/view.mbt` 的页脚。`.mbti` 由 `moon check` 重新生成。
- **版本号不可复用。** `0.1.0` 发出去之后，改动只能以 `0.1.1` 再发；`moon.mod` 里的 `version` 要先改。
- 已经发过的版本：`0.1.0` 首个；`0.1.1` 让 `COUNT`/`COUNTA`/`SUMIF`/`COUNTIF` 容忍坏格子（跨引擎对拍找到的）；`0.1.2` 补上 `version()` 里还写着 0.1.0 的字符串；`0.1.3` 接受调用里省略的实参（`=IF(a,,b)` 读作 0）并给 `SUMIF` 加上第三参数 `sum_range`；`0.1.4` 把聚合里的文本**字面量**判成 `#TYPE!`（之前当空处理，`=MAX("a")` 给了 0）；`0.1.5` 把布尔上下文里的文本也判成 `#TYPE!`（`=NOT("a")` 之前是 `FALSE`）；`0.1.6` 让文本函数把错误原样传出去（之前把错误码当字符串切，`=RIGHT(错误格,3)` 给 `"SE!"`）；`0.1.7` 让省略的**文本**实参读作空串（`=LEFT(,1)` 之前给 `0`，Excel 给空）；`0.1.8` 新增 12 个函数（SUMIFS/COUNTIFS/AVERAGEIF、ISERROR/ISBLANK/ISNUMBER/ISTEXT、MEDIAN、ROUNDUP/ROUNDDOWN/TRUNC、POWER）；`0.1.9` 修正 `AVERAGEIF` 的分母（`""` 判据匹配到空格子时之前返回 `0`，应为 `#DIV/0!`——第二语料里跨引擎对拍抓到的）；`0.2.0` 再加四个函数（`CHOOSE`/`FIND`/`SUBSTITUTE`/`SQRT`），进第二语料并重录门禁（守的是逐条：每个函数的分歧数都在记录里）；`0.2.1` 让 `AND`/`OR` 忽略从引用里来的文本与空格子、一个逻辑值都不剩时给 `#VALUE!`（第三语料 C 抓到的那 3 格；字面量文本仍是 `#TYPE!`，与 0.1.4 对聚合的分法同一条规矩）；`0.3.0` 加命名区间（`=SUM(预算)`）：解析前替换成区间文本，求值器不改；`set_name`/`remove_name`/`names_of` 三个 API，控制台加名称框，名字随 localStorage 保存与恢复（ADR-0010）；`0.3.1` 让数字判据把能解析成数字的文本按数字比（`=COUNTIF(A1:B1,">0")` 那两格，第一语料 5612 → 5614）；`0.3.2` 把矩形的压缩从 O(格子数) 降成 O(活矩形 + 列数)（一张只有一条 `SUM` 的表上 5.9 → 1.9 µs）；`0.3.3` 给批量安装加了一格解析记忆（粘贴 2000 格相同公式 4.7 → 2.9 ms）；`0.3.4` 让「求值过程」与 `lint` 先展开命名区间再解析（之前带名字的公式一条步骤也没有）；`0.3.5` 命令行能定义与列出命名区间（`--name 预算=A1:B2`、`--names`），控制台的名称框多了「删除」；`0.3.6` 体检多一条：名字盖住的格子里一个数字也没有时提醒「用到它只会得到 0」；`0.3.7` 体检再加「名字定义了却没人用」，命令行接受 `--name=预算=A1:B2` 的连写形式，名称框带自动补全（`datalist`）；`0.3.8` 加传播报告：`trace_csv(sheet, report)` 把一次重算的逐格 trace 导成 `cell,why,value,text,changed`，命令行 `--trace`，页面工具栏一个按钮（ADR-0011）；`0.3.9` 把同一份 trace 变成因果解释：`cutoff_reason` 返回停点/公式/值/跳数，`trace_csv` 多一列 `stopped_by`，页面加「为什么」面板与 12 步回放，382 格对拍清单可逐行筛，Node 示例直接调用同一份 JS 产物；`0.3.10` 把 `why` / `trace` 加进 `cutoff_api`，JS/Node 消费者也能拿到停点与 CSV（`report_json` 的 node 多一列 `stopped_by`）；`0.3.11` 让整表重算不再冒充传播停点：`cutoff_reason` 对 `full` 报告返回 `None`（没有前沿就没有停点），「为什么」面板改为直说「整表重算，没有传播停点」；顺手修掉两处结构变更（改名、删除名字）后回放没被关掉，`name` / `unname` 也回写 `state_report`；`0.3.12` 让 trace 上限自报：`trace_rows` / `trace_truncated` 两个读取函数，`report_json`、`why`、`trace` 都带这两列，命令行在 CSV 后补一句「trace kept 512 of 6016 visited cells」，页面的日志与 toast 写明「6016 格（trace 留前 512 格）」；`0.3.13` 补上错误溯源：`error_source(sheet, col, row)` 说出这个错误是自己算的还是上游哪一格传来的（隔几跳），若源头在环上就给出环路；`cutoff_api` 加 `cause`，面板直接写这句话；同一版把 JS 协议层的两个平方级循环改掉（单格查询 0.77 → 0.06 ms），并加一条 `visited` 等于闭包的随机断言；`0.3.14` 把协议与页面对齐：`explain` 给「求值过程」（同一个 `explain_cell`），`cycle` 给回路，不在环上返回空数组而不是错误（Issue #1 / PR #2，第一次走 Issue → 分支 → PR → 自审合并的流程）；`0.3.19` 让「求值过程」也自报上限：`explain_steps` 返回 `(steps, cut)`，协议多一个 `truncated`，面板写「只画了前 96 步」（Issue #3）；`0.3.20` 把 `trace_edges` 的平方级循环去掉（边只算一次），并把 bench 计数与线上验证变成仓库里的脚本；`0.3.21` 加上按列变化行水位（`any_precedent_changed` 由 O(面积) 变 O(宽)，SUM 早停 28.4 → 22.4 µs），并把 `new_sheet` 从粘贴基准里拆出来单计；`0.3.22` 让区间不再物化两次（`dfs_order` 每层游标 + 聚合直接读矩形，SUM 同值编辑 12.1 → 5.5 µs、真重算 22.2 → 11.4 µs，Issue #15）；`0.3.23` 加 64 槽解析缓存与更瘦的 `trace_csv`（8 种公式粘贴 3.14 → 0.84 ms；512 行 trace 421.8 → 241.8 µs，Issue #17）；`0.3.24` 加收敛性 / 计数不变式测试与 100,000 轮差分 + 100,000 条 fuzz，补 `CHANGELOG.md`；`0.3.25` 加 `trace_html` 单文件离线 HTML 传播报告（页面按钮 + 命令行 `--html`）；`0.3.26` 把 `SUMIF`/`AVERAGEIF`/`COUNTIF` 的矩形参数改成直读（SUMIF 20.04 → 11.28 µs、COUNTIF 17.98 → 11.83 µs）；`0.3.27` 收尾 SUMIFS/COUNTIFS/PRODUCT/MEDIAN/CONCAT 直读、`want_trace` 开关与 `new_sheet` 惰性分页（open 2.35 → 1.04 ms）；`0.3.28` 把分页收紧到 `fwd`/`bwd`/`ranges_of`（`formulas`/`texts` 回密集；full recalc 675 → 369 µs，open 2.41 → 1.65 ms）；`0.3.29` 加 `scripts/bench-gate.mjs` 与 CI `bench-gate`（同机同轮对比 PR base，退化 >15% 即红）；`0.3.30` 给列桶加 16 行第二级行桶（列桶 1 万条时 `dependents_of` 37.10 → 0.71 µs，Issue #31）；`0.3.31` 把列桶换成每列区间树（相同区间共用节点；`dependents_of` 0.72 → 0.21 µs，同行桶最坏情况 39.59 µs → 15.6 ns，Issue #33）；`0.3.32` 换成列/行两级区间树（矩形只存一次）、直接删除 + 槽位复用（去掉墓碑/压缩，ADR-0012）与侵入式 `ranges_of` 链表（宽 100 列基准 6.1–6.6 ms → 3.64 ms，Issue #35）；`0.3.33` 新增矩形交叠查询 `ranges_overlapping`（重叠 100 格基准 5.33 µs），删除恒 0 的 `SheetStats.tombstones` 字段（Issue #37）；`0.3.34` 复用 sweep 暂存数组（每次编辑不再分配受影响集合/BFS/DFS 缓冲，`edit a literal cell on a 400 x 250 sheet` 465.3 → 326.5 ns，Issue #39）；`0.3.35` 单格安装复用 parse memo 与引用列表暂存（`a sheet holding 10000 rectangles` 8.61 → 2.28 ms，Issue #41）；`0.3.36` 用受影响行水位剪枝 `dfs_order` 矩形扫描并让全量重算只走已安装格（`same-value edit under SUM(A1:A1000)` 5.23 µs → 271.8 ns，`full recalculation` 375 → 259 µs，Issue #43）；`0.3.37` 给单格求值/无区间无环路径加快速短路（`5000 consumers` 843.52 → 723.55 µs、`SUM(A1:A1000)` 8.75 → 5.63 µs，Issue #45），并修正 `docs/scope.md` 过时产物大小与 `docs/validation.md` 第 37 条；`0.3.38` 给稀疏 `SUM(range)` 加页级非空跳页（空白列 3.63 → 0.807 µs，Issue #47）、补单格成本拆分微基准与 50,000 种子 nightly，并在 CHANGELOG 顶部说明 0.3.x 公开 API 冻结；`0.3.39` 把 `state` / `changed_gen` 合并进 `seen` / `root_gen`（建表单跑 1.58 → 1.23–1.40 ms wasm-gc、2.36 → 1.83 ms 默认 js，Issue #49）、同值写回的 root 也算停点（`cutoff_reason` 给出 `stop=A1, steps=2`）、`Value` 实现 `Show`，bench-gate 也挂到 main 的 push（只告警）；`0.3.40` 给无矩形表加直边 BFS/DFS 快路径与打包位直读（单格编辑 150 → 112 ns、200 格链传播 25.2 → 20.1 µs、5000 消费者 580 → 369 µs、200 格链全量 16.0 → 11.6 µs，Issue #51）；`0.3.41` 同文本重装跳过（edit cell owns rect 562 → 229 ns、install 2000 789 → 483 µs、10000 rectangles 2.54 → 1.56 ms）与小矩形 SUM 快路径（Issue #53）；`0.3.42` 加清空/连续同文本解析快路径、`stoppers_with` trace 下标紧凑邻接与 trace_csv 直接取值（trace_csv 231.5 → 195.4 µs，Issue #55）；`0.3.43` 数值判据/在界内区间快路径、MEDIAN 三路 quickselect、stoppers 对齐 trace 数组与 JSON 单 builder 直写、fmt_num 直写 builder（SUMIF 10.22 → 6.89 µs、SUMIFS 23.60 → 10.06 µs、trace_csv 337.6 → 260.5 µs，Issue #57）；`0.3.44` 把开表拆成机器无关比率并把六条 per-cell 列改成行高水位（open 1.60 ms → 4.2–6.9 µs、open÷alloc 7.3 → 0.02–0.03，bench-gate 上限 1.0）、字面量编辑拆成同值/交替两基准、冷启动说明改为几十秒到七分钟（Issue #59）；`0.3.45` 删除重复的 `slice_field` 与六个 JSON helper、全部协议响应直写单 builder、`write_json_string` 整段写、`find_all` 零分配 `contains_ci`（新增第 40 个基准）与小表稠密 trace 索引（`find` 107.6 → 51.7 µs、`trace_csv` 157.0 → 122.8 µs，Issue #61）；`0.3.46` 删 4 个重复资源/修图片脚本输出、sweep/DFS 局部缓存与 `seen` 低位直连传播标记、`eval_ast` 内联叶子、`eval_formula` 吸收 `eval_sum_range`、`find_all` 数字文本缓存、`MEDIAN` 全等快路径（find 60%、5000 consumers 84%、eval direct 75%、MEDIAN 91%；Issue #63）；`0.3.47` 新增独立内部工具 `tools/xlsx-check/`（mbtexcel 读 xlsx → Cutoff 体检/切片/trace，不进发布包）、真实模板兼容性与复合 GitHub Action，工具 pin 同步到 0.3.47（Issue #69）；`0.3.48` 新增 `INDEX` / `MATCH` 与第 8 类错误 `#N/A`（Issue #75，回应外部反馈里“示例用 INDEX/MATCH、工作簿跨多个表”的两条边界）；`0.3.49` 把根 `moon.mod` 的 `preferred_target` 统一为 `wasm-gc`（与 `consumer/` 模板和 README 的 `--target wasm-gc` 一致；只是偏好元数据，无 API/测试变化）。
- **`version()` 也要跟着改。** `cutoff/api.mbt` 里 `#export_name("cutoff_version")` 返回的字符串就是页面页脚显示的版本，它不会自动跟随 `moon.mod`：0.1.1 发出去之后才发现还写着 0.1.0，于是有了 0.1.2。
- 页脚那句文本在 bundle 里，改它要重打 `web/vendor/*.mjs` 的来源戳（见 `docs/performance.md` 旁边那套流程）。

## 包里有什么

`.moonignore` 排掉了 `web/`、`webui/`、`scripts/`、截图和 CI 配置，所以发布出去的是引擎、命令行、示例、设计文档和测试——0.3.53 的包 350 KB（压缩后，解压 898 KB，87 个文件）。`webui` 不在包里是故意的：它是仓库自己的验证台，消费方不需要，也不该被 `extern "js"` 绑住后端。

## 消费方验证：每一条都从空目录开始

`consumer/` 是这个检查的正文：三个模板文件（`main.mbt.in` / `moon.pkg.in` / `moon.mod.in`）。CI 的 `consumer` job 把它们拷到一个**空目录**，`moon add shine-gengar/cutoff` 取注册表上最新的那一版，`moon run --target wasm-gc .` 跑一遍：

```bash
mkdir -p "$RUNNER_TEMP/consumer" && cd "$RUNNER_TEMP/consumer"
cp consumer/{main.mbt.in,moon.pkg.in,moon.mod.in} .   # 换成 main.mbt / moon.pkg / moon.mod
moon add shine-gengar/cutoff
moon run --target wasm-gc .        # consumer ok · cutoff 0.3.53
```

CI 的机器上 registry 索引已经在了；**别人第一次跑不会这么快**。一位外部使用者删掉缓存后量了六次：**29–448 秒**（取决于到 GitHub 的链路），`moon run --target wasm-gc .` 4 秒——而且那几分钟里 `moon add` 一行输出都没有，只在结束时空降两行。README 的「作为库使用」那句因此加了提醒，见 [`docs/adoption.md`](adoption.md)。

同一轮他试出了升级路径：`moon update` 只刷索引、不改 `moon.mod` 里写死的版本；再跑 `moon add` 会被拒（`already exists, will not update it`）；只有 `moon add --upgrade shine-gengar/cutoff` 会真的换版本。README 与 [`consumer/README.md`](../consumer/README.md) 都写了这一句。

模板里的 `main.mbt.in` 末尾会打两行：`consumer ok · cutoff <version>` 给人看，`PASS <version>` 给脚本看——`·` 是 U+00B7，GBK 控制台下会乱码，用漂亮那行做 `grep` 门禁会在 Windows 上因为跟引擎无关的原因失败。

程序只用 README 上写着的 API：单格写与 `RecalcReport`、批量写、命名区间、`explain_cell`、`cycle_path`、`slice_csv`、`trace_csv`、`cutoff_reason`、`lint_sheet`、`sheet_stats`、`find_all`、`version`，每条都断言。换句话说，它检的不是「本地能编」，而是「别人 `moon add` 拿到的那份能跑」。

第一次跑它就抓到一件真事：`moon add` 只写依赖，**包导入还得自己写进 `moon.pkg`**，而 README 的「作为库使用」那句当时只提了 `moon add`。那句话已经补上一行 `import { "shine-gengar/cutoff/cutoff" @cutoff }`——这就是「把别人的用法当需求」的具体样子。

## GitHub Release 单文件 CLI（`xlsx-check.mjs`）

`xlsx-check` 的单文件 Node CLI 作为 GitHub Release 资产发布，README 的一行安装命令是
`curl -fsSLO https://github.com/shine-gengar/cutoff/releases/latest/download/xlsx-check.mjs && node xlsx-check.mjs 模板.xlsx`。

1. 先 `node scripts/build-xlsx-web.mjs`（生成 `web/vendor/xlsx-check.mjs`），再 `node scripts/build-xlsx-cli.mjs`：它把 bundle 内联进 `bin/xlsx-check.mjs` 写到 `_build/xlsx-check.mjs`，并在顶部注释内嵌完整的 `NOTICE` 与 `LICENSE` 文本（Apache-2.0 §4(a)/§4(d)；CI 的 `template-check` job 会构建、grep 这两份文本并实测 budget/sample/multisheet）。`--out PATH` 可改输出位置。
2. 上传资产：`gh release create xlsx-check-v<版本> _build/xlsx-check.mjs --target main --title "..." --notes "..."`；或用 API `POST /repos/shine-gengar/cutoff/releases` 后 `POST https://uploads.github.com/repos/shine-gengar/cutoff/releases/<id>/assets?name=xlsx-check.mjs`（`Content-Type: application/octet-stream`）。资产名必须是 `xlsx-check.mjs`，`releases/latest/download/xlsx-check.mjs` 才指向它。
3. 验证：`curl -fsSL .../releases/latest/download/xlsx-check.mjs | sha256sum` 与本地 `_build/xlsx-check.mjs` 一致；再 `node xlsx-check.mjs tools/xlsx-check/fixtures/budget-template.xlsx`（退出 0）与 `node xlsx-check.mjs tools/xlsx-check/fixtures/sample.xlsx`（退出 1）各跑一次。
4. 单文件不随 mooncakes 包发布（包内只有 `core/`、`webui/` 源码、`examples/`、`fixtures/`、CLI 源码与 README）；每次改 `web/vendor/xlsx-check.mjs` 或 `bin/xlsx-check.mjs` 都要重建单文件并替换 Release 资产，同时更新本文件与 `CHANGELOG.md` 里的 sha256 记录。

## 想自动化的话

GitHub Actions 里做发布需要把 `~/.moon/credentials.json` 的完整内容放进仓库 secret（例如 `MOONCAKES_CREDENTIALS_JSON`），workflow 里落地成文件再 `moon publish`。凭据只放 secret，不进仓库、不进日志。目前没有加这个 workflow：手动发布一年也就几次，而多一条能拿到令牌的流水线就多一个需要守的东西。
