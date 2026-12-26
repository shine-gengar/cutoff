# 60 秒演示脚本（评委验收）

配套材料：

- 评委验收页：<https://shine-gengar.github.io/cutoff/judge.html>（仓库里是 [`web/judge.html`](../web/judge.html)）
- 自动演示与断言脚本：[`scripts/judge-demo.mjs`](../scripts/judge-demo.mjs) —— 驱动真实页面走完下面的路径，断言页面上的数字与文案，再用 `scripts/frames-to-gif.py` 生成 [`web/judge-demo.gif`](../web/judge-demo.gif)
- 中文 README：[`README.md`](../README.md) · English README：[`README.en.md`](../README.en.md)

## 准备

- 在线演示（推荐）：直接打开 <https://shine-gengar.github.io/cutoff/judge.html> 或 <https://shine-gengar.github.io/cutoff/>。
- 本地演示：仓库根目录 `node scripts/serve.mjs`，打开 `http://127.0.0.1:8787/judge.html`。
- 重新录制动图：`node scripts/judge-demo.mjs`（需要 Chromium 系浏览器 + Python Pillow；缺少浏览器时会打印 `SKIP` 并退出 0；只缺 Pillow 时仍会跑完断言，帧留在 `_build/judge-demo-frames/`）。

## 60 秒口播（现场 / 录屏）

| 时间 | 操作 | 屏幕上应看到 | 口播 |
| --- | --- | --- | --- |
| 0:00–0:08 | 打开 <https://shine-gengar.github.io/cutoff/judge.html> | 评委验收页：四个大数字 + 三条验收路径 | 「Excel 引擎回答这个格子算出来是什么；Cutoff 回答改一个格子之后，重算哪些、跳过哪些、为什么在某一格停下。这一页就是 3 分钟验收路径。」 |
| 0:08–0:22 | 点「线上验证台」，进入默认 Cutoff 链；点 B1 看求值过程，点 C1 看为什么，点「回放传播」 | `visited=12 / recomputed=2 / skipped=10`；B1 拆成五行子表达式；C1 的「为什么」点名上游 B1；回放走完 12 步停在 B1 | 「B1 恒等于 5，改 A1 之后传播在 B1 停住。不是页面上写死一句话：求值过程把公式拆开、为什么面板直接说停点、回放按 trace 逐格走完，传播报告 CSV 里 `B1,input_changed,5,=A1-A1+5,no,B1` 那一行就是停点。」 |
| 0:22–0:32 | 打开 `/?demo=invoice`，双击 B2 把 4 改成 40，回车；点「全量重算 vs 增量」 | 重算 7 格、值变化 6 格；同一格全量与增量当场对比 | 「发票场景改一格，只重算受影响的 7 格；全量重算和增量在同一格上当场比一次。」 |
| 0:32–0:46 | 打开 `/?demo=grid`，双击 D 列数字格（例如 D21）改成 101，回车 | 400 × 250、100,000 格；重算 7 / 跳过 0 / 受影响 7 / 值变化 7；标题「渲染写入 1 格」；耗时 0.1–0.3 ms | 「10 万格表改一格只重算 7 格，耗时约 0.1–0.3 毫秒，页面也只写 1 个格子；同一格全量重算是 3–5 毫秒，差 18–26 倍。」 |
| 0:46–0:56 | 打开 `interop.html` 与 `disagreements.html`，在类别里选「数值不同」 | 一致率 93.6%、5618 / 6000；382 行分歧清单；筛选后 15 / 382 | 「同一批 6000 次求值交给两个独立实现，一致率 93.6%。剩下 382 格全部列出来、按四类归因、每类配最小复现，包括我们确实输的那一条。」 |
| 0:56–1:05 | 回到 `judge.html` 底部「提前说清楚的边界」 | 44 函数、内核不做 xlsx、外部人类采用 0、性能边界 | 「验证不是只跑单测：130 个测试、70 项浏览器断言、47 条抓错记录、空目录 `moon add` 验证发布包、线上 6 条断言；边界也提前写清楚：公式语言是 44 个函数的子集，内核不做 xlsx，外部人类采用仍是 0。」 |

> 关键提醒：10 万格场景里双击 **D 列**的数字格（如 D21）才会看到「重算 7 格」；改 A1 会波及 A1 自己、行内 8 个公式与两个整列聚合，共 11 格。

## 30 秒极简版（时间不够时）

1. 打开 <https://shine-gengar.github.io/cutoff/>：`重算 2 / 跳过 10`，点 C1 看「为什么」；
2. 打开 `/?demo=grid` 改 D21：`重算 7 / 渲染写入 1 格`；
3. 打开 `disagreements.html`：93.6%、382 行逐行可筛；
4. 收尾一句：130 个测试 + 70 项浏览器断言 + 47 条抓错记录，0.3.50 发布包 326 KB，空目录 `moon add` 可运行。

## 自动演示脚本会检查什么

`node scripts/judge-demo.mjs` 会启动本地静态服务与无头浏览器，走完上面的主要页面，并对以下事实做断言（任何一条不成立就退出非零，不会生成一张与产品不符的图）：

- 评委验收页可打开、引用的数字与链接（`93.6%`、`130 个测试`、`47 条`、`326 KB`、`0.3.50`、`README.en.md`、`demo-script.md`、`judge-demo.gif`）存在，430px 宽度无横向溢出；
- 控制台页脚有「评委验收」链接；默认 Cutoff 链是 12 × 6、跳过 10；B1 的求值过程至少 5 步；点 C1 的「为什么」包含 B1、`=A1-A1+5`、跳过；回放结束在「重算 2 / 跳过 10」；
- 10 万格场景标题包含 `100,000`，编辑 D21 后不触发整表重建、渲染写入不超过 20 格，计数器里 `recomputed` 为 7；
- 382 行分歧页行数为 382，按「数值不同」筛选后计数为 `15 / 382`；
- 对拍页包含 `93.6%`、`5618`、`cutoff@0.3.47`。

## English in 30 seconds

1. Open <https://shine-gengar.github.io/cutoff/judge.html> and the live console. The default Cutoff chain shows `recomputed=2 / skipped=10`; click C1 to see why propagation stopped at B1 and replay the 12-step trace.
2. Open `/?demo=invoice`, change B2 from 4 to 40: 7 cells recompute. Open `/?demo=grid` (400 × 250, 100,000 cells) and edit a literal in column D (e.g. D21): 7 cells recompute in ~0.1–0.3 ms and the renderer writes 1 cell.
3. Open `interop.html` / `disagreements.html`: 6000 evaluations vs mooncalc, 93.6% agreement, all 382 disagreements listed and classified.
4. Close with the evidence chain: 130 tests on both wasm-gc and JS (131 with `--include-skipped`), 70 real-browser assertions, 47 validation rows, 0.3.50 package 326 KB / 81 files, empty-directory `moon add` verified in CI.
