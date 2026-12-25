# xlsx 模板体检 + 可解释重算（内部工具）

`tools/xlsx-check` 是一个独立的 MoonBit 命令行工具 / GitHub Action：用
`moonbitlang/mbtexcel@0.4.1` 读取 `.xlsx` 模板，把选中的工作表交给
`shine-gengar/cutoff@0.3.46` 重算，然后输出：

1. **模板体检**：Cutoff 的 `lint_sheet`（断行公式、引用出表、空命名区间、未使用名称）＋
   所有公式解析错误、所有错误值（`#DIV/0!`、`#NAME?`、`#CYCLE!` 等，附 `error_source`
   来源与环路径）＋ **不支持特性清单**（当前识别数组公式/数据表并从重算中跳过，避免被
   当成普通公式静默算错）。
2. **可解释重算**：`--edit A1=150 --trace` 做一次增量 sweep，给出
   `visited / recomputed / skipped / changed / cycles` 与逐格
   `cell,why,value,text,changed,stopped_by` trace（`cutoff@0.3.46` 的 `trace_csv`）。
3. **依赖切片**：`--slice D1` 导出 `D1` 的依赖闭包为可重载的 `cell,text` CSV。
4. **可复核产物**：Markdown 报告，以及按需写出的 `cells.csv`、`lint.csv`、`errors.csv`、
   `trace.csv`、`slice_<CELL>.csv`、`summary.json`。

这个工具**不进入**已发布的 `shine-gengar/cutoff` 包：它有自己的 `moon.mod`，依赖
`moonbitlang/mbtexcel`（读/写 xlsx，纯 MoonBit）和已发布的 Cutoff 0.3.46；根目录
`.moonignore` 排除了 `tools/`，所以 `moon add shine-gengar/cutoff` 的消费者不会多拉
xlsx 依赖，引擎本身仍然不做 xlsx I/O。

## 运行 CLI

需要 MoonBit 工具链（`moon` 会把依赖下载到本目录的 `.mooncakes/`），以及 Node
（`--target js` 由 `moon run` 调起；`mbtexcel` 支持 native/js/wasm，不支持 wasm-gc）。

在仓库根目录：

```bash
cd tools/xlsx-check
moon update
moon run --target js . -- fixtures/clean.xlsx
moon run --target js . -- fixtures/budget-template.xlsx --slice E7
moon run --target js . -- fixtures/sample.xlsx \
  --edit A1=150 --trace --slice D1 --out "$RUNNER_TEMP/xlsx-check-out"
```

只体检不修改模板文件；`--edit` 只作用于内存里的 Cutoff 工作表。

### 选项

```text
用法：moon run --target js . -- <模板.xlsx> [选项]

  --sheet <名称>     选择工作表（不指定时用活动工作表）
  --edit A1=41       改一格做一次增量重算，可写公式：--edit B1==A1*2（可多次）
  --slice D1         导出 D1 的依赖闭包（cell,text CSV，可多次）
  --trace            在报告中展开逐格 trace（有 --edit 时总会在 --out 写 trace.csv）
  --out <目录>       写出 report.md、cells.csv、lint.csv、errors.csv、summary.json、
                     trace.csv（有编辑/trace 时）与 slice_<CELL>.csv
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

仓库里的 `tools/xlsx-check/action.yml` 是一个复合 Action，会安装 MoonBit 工具链、解析
工具模块依赖并运行检查；输入路径/输出目录相对 `GITHUB_WORKSPACE`（也接受绝对路径）：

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
| `lint.csv` | `cell,message` |
| `errors.csv` | `cell,value,kind,formula,source,detail`（解析错误详情/环路径） |
| `trace.csv` | Cutoff 原样导出的 `cell,why,value,text,changed,stopped_by`（有 `--edit` 或 `--trace` 时） |
| `slice_<CELL>.csv` | 每个 `--slice` 的依赖闭包 `cell,text`（最多 512 格，排序、可重载） |
| `summary.json` | 机器可读摘要：尺寸、载入/公式/字面量数、全量计数、lint/错误/不支持特性数、edit/trace 摘要、切片、`status: pass/fail` |

不指定 `--out` 时只把 Markdown 报告打到 stdout；`--trace` 的完整 trace 与 `--slice`
的完整 CSV 会嵌在报告里。

## 从 xlsx 到 Cutoff 的转换规则（会写进报告）

- **公式文本**：xlsx 里公式不带前导 `=`，工具补上 `=`；`original` 列保留原拼写。
- **共享公式**：通过 mbtexcel 的 `SharedFormulaMaster::translate_to` 展开每个跟随格
  （`kind=shared_formula`），再走同一套方言归一化与依赖图；`fixtures/budget-template.xlsx`
  的 E/F/B7:D7 列就是这样生成的。
- **`$` 绝对引用与大小写坐标**：Cutoff 公式语言不解析 `$A$1` / 小写 `a1`；工具在交给
  Cutoff 前把它们归一化为 `A1`（求值结果不变）。原始公式与归一化公式都写进
  `cells.csv` / `report.md`。
- **填充模式 lint 修正**：Cutoff 的 `shift_formula` 把所有引用当作相对引用，带 `$` 的
  正确填充会被误报；工具按原始公式做 Excel 语义的 `shift_formula_excel` 重新核对这一条
  规则（`=$A$1+B2` 下拉到 `=$A$1+B3` 不报，真正的断行会给出带 `$` 的正确期望）。
- **数组公式 / 数据表**：不展开成标量；检测到 `FormulaType::Array` / `DataTable` 时把
  整个区域跳过，在“不支持的特性”里列出并计入问题（退出码 1），避免把数组公式当成普通
  公式算出错误答案。
- **命名区间**：读取工作簿级/当前表级定义名称，仅支持指向当前工作表单个单元格或
  `A1:B2` 矩形的引用；其它工作表、内置 `_xlnm.*`、不支持的作用域/公式会列在“命名区间”
  表里标为跳过。名称若超过 Cutoff 的 32 字符/字符集/保留字限制也会标出原因。
- **字面量**：数字、布尔按类型写入；数字文本/布尔文本/以 `=` 开头的文本会包成
  `="..."` 以保持文本语义（含双引号且必须包起来的极端情况会写入读入警告并跳过）；
  字符串单元格按文本保留，公式单元格忽略 xlsx 缓存值由 Cutoff 重算。数字单元格另存
  `xlsx_display`（例如 Excel 日期样式渲染成 `01-15-26`），但 Cutoff 仍用原始数值计算。
- **工作表尺寸**：取已用单元格、命名区间与公式中出现的最大坐标；总格数超过 Cutoff
  引擎上限 262144（或单边 >65535）时报错退出 2，而不是悄悄截断。
- **范围**：一次检查一个工作表（默认活动工作表）；其它工作表不检查并在报告里列出。
  Cutoff 当前公式语言是 42 个函数的子集：跨表引用（`Sheet2!A1`）会给出明确的“跨表/
  外部引用，本工具一次只重算一个工作表”解析诊断；`INDIRECT`/`VLOOKUP` 等未实现的函数
  按 `#NAME?` 报告，数组公式见上。

## 开发与测试

```bash
cd tools/xlsx-check
moon fmt
moon check --deny-warn
moon test --target js
```

用**本地工作树里的 Cutoff**（而不是已发布 pin）跑工具测试：

```bash
# 在仓库根目录
cat > moon.work <<'EOF'
members = [".", "./tools/xlsx-check"]
EOF
moon test --target js -p shine-gengar/cutoff-xlsx-check
rm moon.work
```

- `xlsx_check_wbtest.mbt` 是白盒测试（8 条）：Excel 方言归一化/移位、跨表诊断、从 xlsx
  字节载入单元格/名称、共享公式展开、数组公式检测与“不支持特性”上报、完整分析与 lint
  修正/错误归因/trace/切片/CSV/JSON、命令行参数解析、Windows 风格 `--out` 路径归一化与
  文件写出、真实风格预算模板。
- Fixtures：`clean.xlsx`（干净最小模板，退出 0）、`budget-template.xlsx`（多工作表 +
  共享公式 + 命名区间 + 日期 + 合并单元格的真实风格预算模板，退出 0）、`sample.xlsx`
  （故意包含 lint/错误/环/解析错误/文本布尔字面量，退出 1）。fixture 由 `mbtexcel` 生成，
  仓库里直接读取，不需要运行生成脚本。
- CI：`template-check`（Ubuntu：fmt/check/测试/CLI fixtures/真实模板/本地引擎 workspace
  测试/复合 Action 实测）与 `template-check-windows`（Windows：测试 + Windows 路径 CLI
  输出）。
- `moon.mod` 里的 Cutoff 版本是发布版 pin（当前 `0.3.46`）；引擎发布新版本后把这一行
  同步改掉即可，工具只使用 Cutoff 的公开 API（发布流程见 `docs/publishing.md`）。
