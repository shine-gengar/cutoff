# 0011 · 传播报告就是那次 sweep 的 trace，不是第二遍遍历

- 状态：已采纳（0.3.8；0.3.9 加 `cutoff_reason` 与 `stopped_by`；0.3.10 把 `why`/`trace` 加进 JSON 协议；0.3.11 让 `full` 报告不再被读成停点；0.3.12 让 trace 上限自报（`trace_rows` / `trace_truncated`）；0.3.13 把另一半因果补上：`error_source` 回答「这个错误从哪来」，环上时连带环路；0.3.39 把同值写回的 `root`（`changed=false`）也算停点，`stopped_by` / `cutoff_reason` 同一条件；本轮统一三份 CSV 默认带表头、表格裁到活跃矩形，`CsvOptions` / `--no-header` / `--full` 保留旧格式）
- 影响：`cutoff/trace_report.mbt`、`cutoff/reason.mbt`（新增）、`cmd/cutoff`（`--trace`）、`webui/`（「传播报告」与「为什么」面板、回放）

## 背景

一次重算的结果已经有两份表示：页面上的四个计数与传播子图，以及 `cutoff_api` 的 JSON。两者都从同一个 `RecalcReport` 来——`trace` 里每一格记着它为什么被访问（`root` / `input_changed` / `cutoff` / `cycle`），`changed_cells` 记着哪些格真的换了值。但这两份都只在内存和屏幕里：想把「这一次编辑到底做了什么」带走，只能截图。

一个自然的做法是再走一遍依赖图，生成一份报告。这会把报告变成一个**重建**：它和引擎看到的图是否一致，取决于重建写得对不对；而 `slice` 已经证明过一次，读引擎自己的边比再建一张图更难出错。

## 决定

**直接把 `report.trace` 导出来。** `trace_csv(sheet, report)` 只做五件事：按地址排序（两次运行得到同一份文件）、把 `why` 用 JSON API 同一个词表写出来、附上当前值与源文本、再补 `changed` 与 `stopped_by` 两列。

列是 `cell,why,value,text,changed,stopped_by`：

- `why` 是 `trace_why_name` 的输出，页面、JSON 与文件因此说同一种话；
- `changed` 是 `changed_cells` 的成员关系，不是根据值的猜测；
- `stopped_by` 是停点：一行 `input_changed` 加 `changed=no`（或同值写回时 `root` 加 `changed=no`）就是 cutoff 本身（这一格重算了、答案没变），下面那些 `cutoff` 行写的就是它的地址。

`cutoff_reason(sheet, report, col, row)` 把同一份数据变成结构化答案（停点、公式、值、隔几跳）：停点是 trace 里 `(input_changed 或 root) && changed=false` 的格子，沿 `trace_edges` 反向走最近的一个；不是第二套求值，也不猜。

**默认带表头、按活矩形裁剪。** 三份 CSV 现在统一：`csv_from_sheet`、`slice_csv`、`trace_csv` 默认第一行都是列名；`csv_from_sheet` 默认只导出有内容的活跃矩形，并用 `A,B,C...` 作表头。需要旧式无表头或完整表形时用 `CsvOptions`（`with_header(false)` / `with_full(true)`），命令行对应 `--no-header` / `--full`。传播报告仍然可以独立打开阅读，且现在与另外两份文件共用同一套表头约定。

**上限照旧是 `TRACE_CAP`（512）。** 导出的是页面画的那一份 trace，不是一次新的全表扫描；一张 10 万格的表做全量重算时，文件只有前 512 个被访问的格子——这与子图的上限一致，也写在文档里。

## 代价

- 没有「旧值」列：`RecalcReport` 不保留重算前的值，补它要给每次 sweep 多存一份数组。现在用 `changed` 回答「变没变」，用当前值回答「变成了什么」。
- 只包含**被访问**的格子。没被这次 sweep 碰到的格子不在文件里，这是 trace 的定义，不是遗漏。
- 文件不是可重载的 `cell,text` 子工作簿；要那个用途，用 `slice_csv`（默认带 `cell,text` 表头，`--no-header` 得到纯数据行）。

## 验证

- `cutoff/trace_report.mbt` 两条：一条钉住「传播在 B1 停下」的完整 CSV（`A1,root,5,5,yes,` / `B1,input_changed,1,=A1-A1+1,no,B1` / `C1,cutoff,2,=B1+1,no,B1`），一条钉住带逗号与双引号的文本字段仍是一列；
- `cutoff/reason.mbt` 两条：B1 是停点（`steps=0`），C1 与 J1 都指回 B1（`steps=1` / `8`），A1 是触发格没有 reason；变化过的格与不在 trace 里的格也没有；
- `consumer/main.mbt.in` 在空目录 `moon add` 后调用 `cutoff_reason`，验证发布包里它真的可用；
- `cutoff/api.mbt` 的 `api roundtrip` 追加 `why` / `trace`：D1 被跳过时 `stop=C1`、`steps=1`，`trace` 的 CSV 含 `D1,cutoff`；`report_json` 的 node 带 `stopped_by`；
- `examples/node/main.mjs` 在 CI 里直接调用 `why\t2\t0`，打印 `why C1 -> B1 (=A1-A1+5, 5, 1 hop)`，证明页面外也能问「为什么停」；
- `criteria_wbtest.mbt` 里数字文本判据的用例改用文档中的原式 `=TRIM("2")`，让 `docs/interop.md` C 类那一行的数字有测试托底；
- 本机浏览器探针 `verify_trace.py` 十八项：落地页（12 格 trace：A1 是 root、B1 重算但没变、C1…J1 与 B3/C3 都是 cutoff）、发票页编辑 B2 后（B2 root、D2 与 D7 跟着变、E2 重算但值没变），以及文件行数与提示里的 `visited` 一致；
- 本机浏览器探针 `verify_why_replay.py` 十二项：C1 的「为什么」面板点名 B1 与 `=A1-A1+5`，B1 说「重算后仍是 5」，A1 是触发格；回放 12 步后停在 `重算 2 · 跳过 10`；
- `scripts/ui-smoke.mjs` 四条：按钮真的下载了以 `cutoff-trace-` 开头的文件，文件里有 `B2,root,40,40,yes` 与 `D2,input_changed,796,=B2*C2,yes`；选中 C1 时「为什么」面板点名 B1；回放结束在计数器上。
