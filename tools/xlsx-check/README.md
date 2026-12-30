# xlsx-check · xlsx 模板体检 + 可解释重算

> **MoonBit 里能对一个 `.xlsx` 模板做体检、用 Cutoff 做全量/增量重算并解释传播停点的检查器。**

English one-liner: a standalone MoonBit xlsx template checker — mbtexcel reads the workbook (all worksheets, cross-sheet references, `INDEX`/`MATCH`), Cutoff recomputes it, and the report explains lint findings, error cells, cycles, dependency slices and **where propagation stopped**. The `core` library runs on **native, js and wasm** (`mbtexcel` declares `supported_targets = "native+js+wasm"`); **wasm-gc is not supported yet** because `mbtexcel` does not list it, and the CLI, example and browser bundle are js-only. It ships as a pure-frontend web page (no upload), a MoonBit CLI, a zero-toolchain Node one-line CLI (a single-file release asset `xlsx-check.mjs`; the in-repo `bin/xlsx-check.mjs` needs a clone) and a composite GitHub Action.

> **后端支持**：`mbtexcel@0.4.1` 声明 `supported_targets = "native+js+wasm"`，**不支持 wasm-gc**（上游的 `supported_targets` 声明里没有它；把 `core/` 的声明加上 `wasm-gc` 后仍会报依赖图不支持）。因此 `core/` 库支持 **native / js / wasm**（可嵌进服务端或 wasm 调用方，直接调 `check_bytes`）；工具 CLI、`examples/consumer/` 与浏览器 bundle 目前声明 `supported_targets = "+js"`（`moon.mod` 的 `preferred_target = "js"`），请用 `--target js` 或 `node bin/xlsx-check.mjs`。引擎包 `shine-gengar/cutoff` 本身仍同时支持 wasm-gc 与 js。

- **纯前端网页版（拖入 xlsx → 报告，不上传）**：<https://shine-gengar.github.io/cutoff/xlsx-check.html>
- **MoonBit CLI**：`cd tools/xlsx-check && moon run --target js . -- 模板.xlsx`
- **Node 一行 CLI（Release 单文件，不需要 MoonBit 工具链、也不需要 clone）**：`curl -fsSLO https://github.com/shine-gengar/cutoff/releases/latest/download/xlsx-check.mjs && node xlsx-check.mjs 模板.xlsx`
- **仓库内 Node CLI（需 clone 仓库）**：`node bin/xlsx-check.mjs 模板.xlsx [选项]`（复用 `web/vendor/xlsx-check.mjs`）
- **mooncakes 包**：<https://mooncakes.io/docs/shine-gengar/xlsx-check>（`shine-gengar/xlsx-check@0.1.9`，独立模块）
- **GitHub Action**：`uses: shine-gengar/cutoff/tools/xlsx-check@main`

它**不进入**已发布的 `shine-gengar/cutoff` 引擎包：它有独立的 `moon.mod`，依赖 `moonbitlang/mbtexcel@0.4.1` 与已发布的 Cutoff（当前 pin `0.3.53`），根目录 `.moonignore` 排除了 `tools/`，所以 `moon add shine-gengar/cutoff` 的消费者不会多拉 xlsx 依赖。引擎内核仍然不做 xlsx I/O。

## 什么时候用它

- 在 CI 里给 `.xlsx` 模板做体检门禁：lint（块内断行 `fill-break` / 引用出表 `off-sheet` / 空命名区间 `name-shadow` / 未用名称 `name-unused`，可用 `--lint-mode=block|pair` 与 `--ignore=RULE` 控制）、解析错误、错误值、环、数组公式/数据表等不支持特性；
- 想知道「改一个格子之后 Cutoff 会重算哪些、跳过哪些、停在哪」：`--edit A1=150 --trace` 给出增量计数与逐格 trace；
- 想复核一个格子的依赖闭包：`--slice D1` 导出排序、可重载的 `cell,text` CSV；
- 想在不打开 Excel 的情况下看真实模板里的日期显示、共享公式、命名区间与公式方言（`$A$1` / 小写坐标）。

## 真实模板案例

| Fixture | 它是什么 | 体检结果 |
| --- | --- | --- |
| [`fixtures/budget-template.xlsx`](fixtures/budget-template.xlsx) | 真实风格预算模板：2 个工作表（预算表 / 说明），8 × 9，47 个单元格（16 公式、31 字面量），共享公式 `E3:E7` / `F3:F7` / `B7:D7`，命名区间 预算总额，日期样式（`01-15-26`），合并单元格，`IFERROR`/`MAX`/`IF` | **通过**（0 问题，退出码 0）：8 条公式方言归一化；共享公式经 `SharedFormulaMaster::translate_to` 展开；命名区间已载入；日期显示在 `cells.csv` 的 `xlsx_display` 列 |
| [`fixtures/sample.xlsx`](fixtures/sample.xlsx) | 故意做坏的问题样例：18 个单元格（14 公式 / 4 字面量），2 个工作表 | **6 项问题**（退出码 1）：1 条 lint（E3，带 `$A$1+B3` 期望，按 Excel 语义校正；B2/G2/A4 是两行不同公式的混合列，block 模式不再误报，`--lint-mode=pair` 可复现旧的 4 条 lint / 9 项问题）、1 条解析错误（I1 `=SUM(`）、4 个错误值（F1 `#DIV/0!`、G1/G2 `#CYCLE!` 环 `G1 → G2`、H1 `#NAME?`）；加 `--edit A1=150 --trace` 后 `visited=10 / recomputed=9 / skipped=1 / changed=8`，trace 停在 `B1`（`stopped_by=B1`），`--slice D1` 得到 3 个单元格 |
| [`fixtures/multisheet-template.xlsx`](fixtures/multisheet-template.xlsx) | 多工作表样例：3 个工作表（Inputs / Summary / Notes），15 个单元格；跨表引用 `Inputs!B1*2`、跨表范围 `COUNTIF(Inputs!A1:A3,">15")`、工作簿名称 `Prices`、工作表局部名称 `Inputs!InputTotal`、`INDEX(Inputs!A1:A3, MATCH(25, Inputs!A1:A3, 1))`、`IFERROR(1/0,"safe")` | **通过**（0 问题，退出码 0）：`--sheet Summary` 单表体检也解析跨表引用并得到 `120 / 60 / 20 / safe / 30 / 60 / 2 / 20`；`--all-sheets` 汇总 3 个工作表全部通过 |

网页版 `web/xlsx-check.html` 内置这三个 fixture 的一键运行与逐项说明；也可以在网页里拖入自己的 `.xlsx`（文件只在浏览器本地处理）。

## 纯前端网页版

打开 <https://shine-gengar.github.io/cutoff/xlsx-check.html>，把 `.xlsx` 拖进页面即可：

- 由 `web/vendor/xlsx-check.mjs` 在浏览器里解析并重算（MoonBit 编译产物，`mbtexcel` + Cutoff 核心 + 检查逻辑，无 Node 内置依赖）；
- 默认报告活动工作表（跨表引用始终求值）；可填工作表、what-if 编辑（如 `A1=150`）、依赖切片（如 `D1`）与 trace 开关；
- 勾选「检查全部工作表」等价于 `--all-sheets`：一份报告汇总全部工作表（此时暂不支持编辑/切片/trace）；
- 输出概览卡片、Markdown 报告，以及 `report.md` / `summary.json` / `cells.csv` / `lint.csv` / `errors.csv` / `trace.csv` / `slice_<CELL>.csv` 下载；
- 文件不上传，只做内存体检，不修改原 `.xlsx`。

重新生成浏览器产物与冒烟测试（在仓库根目录）：

```bash
node scripts/build-xlsx-web.mjs          # 编译 tools/xlsx-check/webui → web/vendor/xlsx-check.mjs
node scripts/build-xlsx-web.mjs --check  # 校验产物与源码 source-hash 一致
node scripts/xlsx-check-smoke.mjs        # 浏览器冒烟：预算/样例/多工作表全部 3 表、文件输入、430px 布局
```

## CLI

```bash
cd tools/xlsx-check
moon update
moon run --target js . -- fixtures/budget-template.xlsx
moon run --target js . -- fixtures/multisheet-template.xlsx --sheet Summary
moon run --target js . -- fixtures/multisheet-template.xlsx --all-sheets
moon run --target js . -- fixtures/sample.xlsx \
  --edit A1=150 --trace --slice D1 --out "$RUNNER_TEMP/xlsx-check-out"
```

只体检不修改模板文件；`--edit` 只作用于内存里的 Cutoff 工作表。

### 一行 Node CLI（不需要 MoonBit 工具链）

**Release 单文件（推荐，无需 clone 仓库）**：GitHub Release 资产 `xlsx-check.mjs` 把网页 bundle 与 CLI 打成一个文件（约 4.2 MB，由 `node scripts/build-xlsx-cli.mjs` 生成并在 CI 实测），只需要 Node：

```bash
curl -fsSLO https://github.com/shine-gengar/cutoff/releases/latest/download/xlsx-check.mjs
node xlsx-check.mjs 模板.xlsx
node xlsx-check.mjs 模板.xlsx --edit A1=150 --trace --slice D1 --out out/
```

**仓库内副本**：仓库根目录自带 `bin/xlsx-check.mjs`，直接复用网页的 `web/vendor/xlsx-check.mjs`（同一份 MoonBit → JS 产物、同一套参数与报告），只需要 Node。**它需要 clone 仓库**：根目录 `.moonignore` 排除了 `bin/` 与 `web/`，mooncakes 包里没有这两个目录（包内只有 `core/`、`webui/` 源码、`examples/`、`fixtures/`、CLI 源码与 README）；下面命令都在 clone 下来的仓库根目录运行：

```bash
node bin/xlsx-check.mjs tools/xlsx-check/fixtures/sample.xlsx \
  --edit A1=150 --trace --slice D1 --out out/
node bin/xlsx-check.mjs tools/xlsx-check/fixtures/multisheet-template.xlsx --all-sheets
node bin/xlsx-check.mjs tools/xlsx-check/fixtures/budget-template.xlsx   # 退出码 0
```

- 选项、退出码（0 通过 / 1 体检发现问题 / 2 用法或读取失败）、`--out` 产物与 MoonBit CLI 相同；`--edit` / `--slice` 可重复多次；
- `package.json` 的 `bin` 把仓库内副本注册为 `xlsx-check`：仓库根目录 `npm i -g .`（或 `npm link`）之后可直接 `xlsx-check 模板.xlsx`；
- 它跑的仍是 js 后端 bundle（网页/CLI 限定 js；`mbtexcel` 暂不支持 wasm-gc）；bundle 由 `node scripts/build-xlsx-web.mjs` 重建、CI 校验 source-hash，单文件由 `node scripts/build-xlsx-cli.mjs` 重建、CI 实测这条命令。

### 作为库使用（`shine-gengar/xlsx-check/core`）

包是独立模块 `shine-gengar/xlsx-check`；完整可编译的例子在 [`examples/consumer/`](examples/consumer/)（CI 会构建并运行它）。`core/` 库支持 **native / js / wasm**（示例的 CLI 外壳与浏览器 bundle 仍声明 `+js`）；下面是同样的三份文件，复制到一个空目录即可运行：

```bash
mkdir xlsx-consumer && cd xlsx-consumer
cat > moon.mod <<'EOF'
name = "xlsx-consumer"
version = "0.0.0"
preferred_target = "js"
EOF
moon add shine-gengar/xlsx-check
moon add moonbitlang/x   # 示例用 moonbitlang/x/fs 读文件；只处理字节可省
```

`moon.pkg`：

```moonbit
import {
  "shine-gengar/xlsx-check/core" @xlsxcheck,
  "moonbitlang/x/fs" @xfs,
  "moonbitlang/core/env",
}

supported_targets = "+js"

pkgtype(kind: "executable")
```

`main.mbt`（`check_bytes` 会 `raise ToolError`，它只有 `Failure(String)` 一个构造器，所以要 `try ... catch { @xlsxcheck.Failure(msg) => ... }`；直接 `let result = @xlsxcheck.check_bytes(...)` 编译不过。`CheckOptions` 用 `@xlsxcheck.CheckOptions::default()` 加 `with_edits` / `with_slices` / `with_all_sheets` / `with_sheet` / `with_trace` / `with_out` / `with_soft` 构造，不改原值；原有结构体字面量写法也保持可用）：

```moonbit
///|
fn main {
  // On the js backend @env.args() starts with the script path
  // (moonrun .../consumer.js); skip it like tools/xlsx-check's CLI does.
  let all = @env.args()
  let start = if all.length() >= 2 &&
    (
      all[1].has_suffix(".js") ||
      all[1].has_suffix(".mjs") ||
      all[1].has_suffix(".exe")
    ) {
    2
  } else {
    1
  }
  let args = all[start:]
  let path = if args.length() > 0 {
    args[0]
  } else {
    println("用法：moon run --target js . -- <模板.xlsx>")
    @env.exit(2)
  }
  let bytes = @xfs.read_file(path) catch {
    _ => {
      println("xlsx-check example: cannot read \{path}")
      @env.exit(2)
    }
  }
  let opts = @xlsxcheck.CheckOptions::default()
    .with_edits(["A1=150"])
    .with_slices(["D1"])
    .with_trace()
  let result = @xlsxcheck.check_bytes(bytes, path, opts) catch {
    @xlsxcheck.Failure(msg) => {
      println("xlsx-check example failed: \{msg}")
      @env.exit(2)
    }
  }
  println(result.report)
  if result.issues > 0 && !opts.soft {
    @env.exit(1)
  }
}
```

```bash
moon run --target js . -- /path/to/template.xlsx
```

- `moon add` 只写依赖，包导入要自己写进 `moon.pkg`；
- 示例导入 `moonbitlang/x/fs` 读文件，所以还要 `moon add moonbitlang/x`（不读文件、只把 `Bytes` 交给 `check_bytes` 可以省掉）；
- 示例的 `moon.pkg` 声明 `supported_targets = "+js"`，所以用 `--target js`；只依赖 `shine-gengar/xlsx-check/core` 时可把 `supported_targets` 改成 `native+js+wasm`，用 `moon check --target native .` / `moon check --target wasm .`（wasm-gc 仍缺 `mbtexcel` 上游支持，见文首）；
- 体检有问题时示例以**退出码 1**退出（0 通过、2 用法或读取失败；`opts.soft` 为 `true` 时跳过 1），与 CLI 一致，可直接当 CI 门禁；
- `result.report` / `result.summary` / `result.files` / `result.issues` / `result.status` 是检查结果；`result.files` 是 `(文件名, 内容)` 数组（`has_out` 为 `true` 时生成）；`result.status` 是枚举 `Status`（`Status::Pass` / `Status::Fail`，`result.status.name()` 给出 `"pass"` / `"fail"`）；
- 只要问题清单、不要渲染报告/CSV/JSON 文本时用 `check_issues(bytes, file_label, opts) -> Array[Issue]`：`Issue { kind : IssueKind, sheet : String, cell : String, message : String }`，`kind.name()` 为 `lint` / `parse_error` / `error` / `unsupported` / `edit`；支持 `sheet` / `all_sheets` / `edits`，忽略 `slices` / `want_trace` / `has_out`。`Issue` / `IssueKind` 实现 `Show`，可直接打印。
- lint 选项单独放在 `LintOptions::default().with_mode("block"|"pair").with_ignore(["fill-break", ...])`，通过 `check_bytes_with_lint` / `check_issues_with_lint` 传入；`CheckOptions` 字段保持不变，原有结构体字面量写法继续可用。

```moonbit
let issues = @xlsxcheck.check_issues(
  bytes,
  path,
  @xlsxcheck.CheckOptions::default(),
)
for issue in issues {
  println("\{issue.kind.name()} \{issue.sheet}!\{issue.cell} \{issue.message}")
}
```

#### native / wasm：CI 日志可直接核

`core/` 的 native / wasm 支持由 `template-check` job 每轮实测（不是口头声明）：

```console
$ cd tools/xlsx-check
$ moon check --target native ./core
Finished. moon: ran 12 tasks, now up to date
$ moon check --target wasm ./core
Finished. moon: ran 12 tasks, now up to date
```

native 用法只有上面 `main.mbt` 里那段 `@xlsxcheck.check_bytes(bytes, path, opts)`：把 `moon.pkg` 的 `supported_targets` 设为 `native`（或 `native+js+wasm`）、只 import `shine-gengar/xlsx-check/core`，由应用自己把 `.xlsx` 读成 `Bytes`（native 下 `moonbitlang/x/fs` 的 `read_file` 也可用，示例里的 `@xfs`/`@env` 外壳保留即可）。

### 选项

```text
用法：moon run --target js . -- <模板.xlsx> [选项]

  --sheet <名称>     选择要报告的工作表（不指定时用活动工作表；跨表引用始终会求值）
  --all-sheets       检查整个工作簿的所有工作表（合并报告；不能与 --edit/--slice/--trace 同用）
  --edit A1=41       改当前表一格做一次增量重算，可写公式：--edit B1==A1*2（可多次）
  --slice D1         导出当前表 D1 的依赖闭包（cell,text CSV，可多次；可跨表）
  --trace            在报告中展开逐格 trace（有 --edit 时总会在 --out 写 trace.csv）
  --out <目录>       写出 report.md、cells.csv、lint.csv、errors.csv、summary.json、
                     trace.csv（有编辑/trace 时）与 slice_<CELL>.csv
  --lint-mode MODE   lint 填充模式：block（默认，要求上方有 >=2 行同形）或 pair（旧相邻行严格模式）
  --ignore RULE      忽略某条 lint 规则（fill-break / off-sheet / name-shadow / name-unused，可重复/逗号分隔）
  --soft             体检发现问题时也以 0 退出（默认：有问题 1，用法/读取失败 2）
  -h, --help         显示本帮助
```

### 退出码（可直接作为 CI 门禁）

| 退出码 | 含义 |
| ---: | --- |
| `0` | 没有 lint 发现、没有错误值/解析错误、没有不支持特性（或指定了 `--soft`） |
| `1` | 体检发现问题：lint 发现、公式解析错误、错误值、循环引用、不支持特性（或 `--edit` 的公式解析失败） |
| `2` | 用法错误、找不到工作表、xlsx 读取/解析失败、写文件失败 |

CI 里可以把报告和 `summary.json` 一起存档：

```bash
moon run --target js . -- 模板.xlsx --out report/ || rc=$?
# rc=1 表示模板体检发现问题；report/report.md、errors.csv、lint.csv、summary.json 已写出
```

## 作为 GitHub Action 使用

仓库里的 `tools/xlsx-check/action.yml` 是一个复合 Action，会安装 MoonBit 工具链、解析工具模块依赖并运行检查；输入路径/输出目录相对 `GITHUB_WORKSPACE`（也接受绝对路径）：

```yaml
- id: template
  uses: shine-gengar/cutoff/tools/xlsx-check@main
  with:
    xlsx: templates/budget.xlsx
    args: "--edit A1=150 --trace --slice D1"   # 可选，空格分隔的额外 CLI 参数
    out: reports/xlsx-check                    # 默认 xlsx-check-report
    soft: "false"                              # "true" 时发现问题也返回成功
- run: echo '${{ steps.template.outputs.report }}'
```

输出 `report`（`report.md` 绝对路径）与 `summary`（`summary.json` 绝对路径）。本仓库 CI 的
`template-check` job 也会通过本地路径 `uses: ./tools/xlsx-check` 实测这个 Action。

## 产物说明（`--out DIR`）

| 文件 | 内容 |
| --- | --- |
| `report.md` | 完整中文报告：结论、lint、不支持特性、解析错误、错误值及来源/环、命名区间、全量重算计数、增量重算与 trace、切片 |
| `cells.csv` | `cell,kind,original,cutoff_text,value,error_kind,error_source,xlsx_display`：每个载入单元格的原文、交给 Cutoff 的文本、最终值与 xlsx 格式化显示（例如日期） |
| `lint.csv` | `cell,message,rule`（`rule` 为 `fill-break` / `off-sheet` / `name-shadow` / `name-unused`；`--all-sheets` 时首列多 `sheet`） |
| `errors.csv` | `cell,value,kind,formula,source,detail`（解析错误详情/环路径） |
| `trace.csv` | Cutoff 原样导出的 `cell,why,value,text,changed,stopped_by`（有 `--edit` 或 `--trace` 时） |
| `slice_<CELL>.csv` | 每个 `--slice` 的依赖闭包 `cell,text`（带表头；最多 512 格，排序、可重读） |
| `summary.json` | 机器可读摘要：尺寸、载入/公式/字面量数、全量计数、lint/错误/不支持特性数、edit/trace 摘要、切片、`issues`、`status: pass/fail`；`--all-sheets` 时带 `mode: all-sheets` 与 `sheets` 数组 |

`--all-sheets` 的 `cells.csv` / `lint.csv` / `errors.csv` 在首列多一个 `sheet`（单表模式列不变）。
不指定 `--out` 时只把 Markdown 报告打到 stdout；`--trace` 的完整 trace 与 `--slice`
的完整 CSV 会嵌在报告里。

## 从 xlsx 到 Cutoff 的转换规则（会写进报告）

- **公式文本**：xlsx 里公式不带前导 `=`，工具补上 `=`；`original` 列保留原拼写。
- **共享公式**：通过 mbtexcel 的 `SharedFormulaMaster::translate_to` 展开每个跟随格（`kind=shared_formula`），再走同一套方言归一化与依赖图；`fixtures/budget-template.xlsx` 的 E/F/B7:D7 列就是这样生成的。
- **`$` 绝对引用与大小写坐标**：Cutoff 公式语言不解析 `$A$1` / 小写 `a1`；工具在交给 Cutoff 前把它们归一化为 `A1`（求值结果不变）。原始公式与归一化公式都写进 `cells.csv` / `report.md`。
- **填充模式 lint 修正**：Cutoff 的 `shift_formula` 把所有引用当作相对引用，带 `$` 的正确填充会被误报；工具按原始公式做 Excel 语义的 `shift_formula_excel` 重新核对这一条规则（`=$A$1+B2` 下拉到 `=$A$1+B3` 不报，真正的断行会给出带 `$` 的正确期望）。
- **数组公式 / 数据表**：不展开成标量；检测到 `FormulaType::Array` / `DataTable` 时把整个区域跳过，在“不支持的特性”里列出并计入问题（退出码 1），避免把数组公式当成普通公式算出错误答案。
- **多工作表与跨表引用**：所有工作表按顺序排成一张虚拟 Cutoff 表（表与表之间隔一列空白），本地引用加上目标表的列偏移；`Sheet2!A1`、`'My Sheet'!B2:C3`、跨表命名区间与跨表环都真正求值；错误来源/环路径/切片/trace 会映射回 `Sheet!A1` 标签。外部工作簿引用（`[Book.xlsx]Sheet1!A1`）与不存在的工作表给出明确解析诊断。
- **命名区间**：支持工作簿级与工作表局部定义名称，可指向任意工作表单个单元格或 `A1:B2` 矩形；同一名称在局部作用域优先于工作簿级；内置 `_xlnm.*`、外部/不存在工作表的引用与超过 Cutoff 32 字符/字符集/保留字限制的名称会列在“命名区间”表里标为跳过。
- **字面量**：数字、布尔按类型写入；数字文本/布尔文本/以 `=` 开头的文本会包成 `="..."` 以保持文本语义（含双引号且必须包起来的极端情况会写入读入警告并跳过）；字符串单元格按文本保留，公式单元格忽略 xlsx 缓存值由 Cutoff 重算。数字单元格另存 `xlsx_display`（例如 Excel 日期样式渲染成 `01-15-26`），但 Cutoff 仍用原始数值计算。
- **工作表尺寸与资源上限**：每张表取已用单元格、命名区间与公式中出现的最大坐标（含跨表引用）；合并后的虚拟表超过 Cutoff 引擎上限 262144（或单边 >65535）时报错退出 2，并提示用 `--sheet` 分表检查，而不是悄悄截断。输入 xlsx 超过 64 MB（67108864 字节），或所有工作表存储的单元格记录合计超过 262144 时，也会在解析/展开前直接拒绝（退出 2；浏览器版显示错误卡片；Node CLI 先看文件大小）。
- **范围**：默认只报告一个工作表（不加 `--sheet` 时为活动工作表），其它工作表作为跨表依赖载入；`--all-sheets` 汇总所有工作表（合并报告；CSV 多一列 `sheet`；暂不支持 `--edit`/`--slice`/`--trace`）。Cutoff 当前公式语言是 44 个函数的子集（含 `INDEX` / `MATCH`，新增第 8 类错误 `#N/A`）：`INDIRECT`/`VLOOKUP` 等未实现的函数按 `#NAME?` 报告，数组公式/数据表见上。

## 开发与测试

```bash
cd tools/xlsx-check
moon fmt
moon check --deny-warn
moon test --target js
```

模块拆成三个包：`core/`（纯 MoonBit 检查逻辑 + `check_bytes`，无 Node 依赖，浏览器与 CLI 共用）、根包（CLI，负责文件读取/写出与参数解析）、`webui/`（`foreign_library`，导出浏览器函数 `xlsx_check(data_b64, file_name, sheet, edit, slice, want_trace, all_sheets, soft)`；`soft` 对应 CLI 的 `--soft`，浏览器页面没有退出码、固定传 `false`，所以报告不会出现「仍以 0 退出」）。

用**本地工作树里的 Cutoff**（而不是已发布 pin）跑工具测试：

```bash
# 在仓库根目录
cat > moon.work <<'EOF'
members = [".", "./tools/xlsx-check"]
EOF
moon test --target js -p shine-gengar/xlsx-check
moon test --target js -p shine-gengar/xlsx-check/core
rm moon.work
```

- 测试 11 条：`core/xlsx_check_wbtest.mbt` 9 条（Excel 方言归一化/移位、从 xlsx 字节载入单元格/名称、完整分析/lint 修正/错误归因/trace/切片/CSV/JSON、共享公式与数组公式、跨表引用与不存在工作表诊断、多工作表跨表/名称/跨表环、真实预算模板、多工作表 fixture、`CheckOptions::default()`/builders/`Status`/`check_issues`/soft 报告文案、`LintOptions`/lint block/pair 模式/`--ignore` rule 与 `Issue` / `IssueKind` 的 `Show`）与 `main_wbtest.mbt` 2 条（CLI 参数与 Windows 风格 `--out` 路径写出）。浏览器端另有 `scripts/xlsx-check-smoke.mjs`（14 条：预算通过、样例 6 项、多工作表 `--all-sheets` 3 表、文件输入、430px）。`core` 库另在 CI 做 `moon check --target native ./core` 与 `moon check --target wasm ./core`。
- 可编译示例 [`examples/consumer/`](examples/consumer/) 与 README 的三份文件相同：CI 用 `moon run --target js examples/consumer -- fixtures/budget-template.xlsx`（退出 0）与 `fixtures/sample.xlsx`（退出 1）实测；`bin/xlsx-check.mjs` 与单文件 `_build/xlsx-check.mjs` 在 CI 的 Ubuntu job 都实测（样例退出 1、预算退出 0、`--all-sheets` 3 表）。
- Fixtures：`clean.xlsx`（干净最小模板，退出 0）、`budget-template.xlsx`（真实风格预算模板，退出 0）、`multisheet-template.xlsx`（3 个表、跨表引用、命名区间与 INDEX/MATCH，退出 0）、`sample.xlsx`（故意包含 lint/错误/环/解析错误/文本布尔字面量，默认 block 模式下 6 项问题、退出 1；`--lint-mode=pair` 时恢复 9 项问题）。fixture 由 `mbtexcel` / openpyxl 生成，仓库里直接读取，不需要运行生成脚本。
- CI：`template-check`（Ubuntu：fmt/check/测试/`core` 的 native 与 wasm 检查/CLI fixtures/真实模板/多工作表/本地引擎 workspace 测试/示例包运行（预算 0、样例 1）/Node 一行 CLI/复合 Action 实测/浏览器 bundle 校验与冒烟）与 `template-check-windows`（Windows：测试 + Windows 路径 CLI 输出 + Node 一行 CLI）。
- `moon.mod` 里的 Cutoff 版本是发布版 pin（当前 `0.3.53`）；引擎发布新版本后把这一行同步改掉即可，工具只使用 Cutoff 的公开 API（发布流程见 `docs/publishing.md`）。
- 根目录 `.moonignore` 为引擎发布排除了 `tools/`，嵌套模块打包会继承父目录忽略规则——在仓库内直接 `moon publish` 会打出空包；把 `tools/xlsx-check` 复制到仓库外干净目录（含 `.mooncakes` 或先 `moon update`）再 `moon publish --dry-run` / `moon publish`（0.1.0、0.1.1、0.1.2、0.1.3、0.1.4、0.1.5、0.1.6、0.1.7、0.1.8 与 0.1.9 均按此发布，Server status 200 OK；0.1.6 包内 29 个文件（压缩 72 KB / 解压 187 KB），0.1.7 包内 29 个文件（压缩 72 KB / 解压 187 KB，bundle source hash `364a02ad47a48a5e`，依赖 `shine-gengar/cutoff@0.3.51`），0.1.8 包内 29 个文件（压缩 76 KB / 解压 202 KB，bundle source hash `8f21af9b48d7c8c0`，依赖 `shine-gengar/cutoff@0.3.52`），0.1.9 包内 29 个文件（压缩 76 KB / 解压 202 KB，bundle source hash `c8c0363364398cf9`，依赖 `shine-gengar/cutoff@0.3.53`），均含 `examples/consumer/`，解包后 `moon check` 通过；Node CLI 的 `bin/` 与 `web/` 不在包里，仓库内副本需 clone 仓库，Release 单文件 `xlsx-check.mjs` 不需要）。
