#!/usr/bin/env node
// One-line Node CLI over the committed browser bundle (web/vendor/xlsx-check.mjs).
// No MoonBit toolchain required: `node bin/xlsx-check.mjs template.xlsx`.
// This copy runs from a clone of the repository (the mooncakes package does not
// ship `bin/` or `web/vendor/xlsx-check.mjs`); the single-file release asset is
// built from this file by `scripts/build-xlsx-cli.mjs` and runs standalone.
// Flags / exit codes mirror tools/xlsx-check: 0 pass, 1 findings, 2 usage/read failure.

import { mkdirSync, readFileSync, statSync, writeFileSync } from "node:fs";
import { basename, join } from "node:path";
import { xlsx_check_with_lint } from "../web/vendor/xlsx-check.mjs";

const USAGE = `用法: node xlsx-check.mjs <模板.xlsx> [选项]

  --sheet <名称>     选择要报告的工作表（不指定时用活动工作表；跨表引用始终会求值）
  --all-sheets       检查整个工作簿的所有工作表（合并报告；不能与 --edit/--slice/--trace 同用）
  --edit A1=41       改当前表一格做一次增量重算，可写公式：--edit B1==A1*2（可多次）
  --slice D1         导出当前表 D1 的依赖闭包（可多次；可跨表）
  --trace            在报告中展开逐格 trace
  --out <目录>       写出 report.md、cells.csv、lint.csv、errors.csv、summary.json、
                     trace.csv（有编辑/trace 时）与 slice_<CELL>.csv
  --lint-mode MODE   lint 填充模式：block（默认）或 pair（旧相邻行严格模式）
  --ignore RULE      忽略 lint 规则：fill-break / off-sheet / name-shadow / name-unused（可重复）
  --soft             体检发现问题时也以 0 退出（默认：有问题 1，用法/读取失败 2）
  -h, --help         显示本帮助

说明：Node 即可运行，不需要 MoonBit 工具链；GitHub Release 的单文件 xlsx-check.mjs 可直接下载运行，
      仓库里的 bin/xlsx-check.mjs 复用 web/vendor/xlsx-check.mjs（需在 clone 的仓库根目录运行）；
      网页/CLI 限定 js 后端（mbtexcel 暂不支持 wasm-gc；core 库支持 native/js/wasm），
      本脚本与网页/CLI 的体检结果一致。`;

const MAX_XLSX_BYTES = 64 * 1024 * 1024;
const SLICE_CELL_RE = /^[A-Z]{1,4}[0-9]{1,7}$/;

function fail(msg, code = 2) {
  console.error("xlsx-check: " + msg);
  process.exit(code);
}

const argv = process.argv.slice(2);
let input = "";
let sheet = "";
let allSheets = false;
let trace = false;
let soft = false;
let outDir = null;
let lintMode = "block";
let help = false;
const edits = [];
const slices = [];
const ignored = [];
function pushIgnored(spec) {
  for (const part of String(spec).split(",")) {
    const rule = part.trim();
    if (rule) ignored.push(rule);
  }
}
for (let i = 0; i < argv.length; i++) {
  const arg = argv[i];
  if (arg === "--help" || arg === "-h") help = true;
  else if (arg === "--all-sheets") allSheets = true;
  else if (arg === "--trace") trace = true;
  else if (arg === "--soft") soft = true;
  else if (arg === "--lint-mode") {
    if (i + 1 >= argv.length) fail("--lint-mode 需要 block 或 pair");
    lintMode = argv[++i];
  } else if (arg.startsWith("--lint-mode=")) lintMode = arg.slice(12);
  else if (arg === "--ignore") {
    if (i + 1 >= argv.length) fail("--ignore 需要一个规则名");
    pushIgnored(argv[++i]);
  } else if (arg.startsWith("--ignore=")) pushIgnored(arg.slice(9));
  else if (arg === "--sheet") {
    if (i + 1 >= argv.length) fail("--sheet 需要一个工作表名");
    sheet = argv[++i];
  } else if (arg.startsWith("--sheet=")) sheet = arg.slice(8);
  else if (arg === "--edit") {
    if (i + 1 >= argv.length) fail("--edit 需要 CELL=TEXT");
    edits.push(argv[++i]);
  } else if (arg.startsWith("--edit=")) edits.push(arg.slice(7));
  else if (arg === "--slice") {
    if (i + 1 >= argv.length) fail("--slice 需要一个单元格坐标");
    slices.push(argv[++i]);
  } else if (arg.startsWith("--slice=")) slices.push(arg.slice(8));
  else if (arg === "--out") {
    if (i + 1 >= argv.length) fail("--out 需要一个目录");
    outDir = argv[++i];
  } else if (arg.startsWith("--out=")) outDir = arg.slice(6);
  else if (arg.startsWith("-")) fail("未知选项：" + arg);
  else if (!input) input = arg;
  else fail("多余的参数：" + arg);
}
if (help) {
  console.log(USAGE);
  process.exit(0);
}
if (!input) fail("缺少 xlsx 文件。\n" + USAGE);
if (allSheets && (sheet || edits.length || slices.length || trace)) {
  fail("--all-sheets 不能与 --sheet / --edit / --slice / --trace 同用");
}

let bytes;
try {
  const info = statSync(input);
  if (info.size > MAX_XLSX_BYTES) {
    fail(`xlsx 文件过大：${info.size} 字节（上限 ${MAX_XLSX_BYTES} 字节 / 64 MB）`);
  }
  bytes = readFileSync(input);
} catch (e) {
  fail(`读取文件失败：${input}（${e && e.message ? e.message : e}）`);
}
let res;
try {
  res = JSON.parse(
    xlsx_check_with_lint(
      bytes.toString("base64"),
      basename(input),
      sheet,
      edits.join("\u001f"),
      slices.join("\u001f"),
      trace,
      allSheets,
      soft,
      ignored.join("\u001f"),
      lintMode,
    ),
  );
} catch (e) {
  fail(`检查失败：${e && e.message ? e.message : e}`);
}
if (!res.ok) fail(res.error || "检查失败");

if (outDir) {
  try {
    mkdirSync(outDir, { recursive: true });
    const files = {
      "report.md": res.report,
      "summary.json": res.summary,
      "cells.csv": res.cells_csv,
      "lint.csv": res.lint_csv,
      "errors.csv": res.errors_csv,
    };
    if (res.trace_csv) files["trace.csv"] = res.trace_csv;
    for (const s of res.slices || []) {
      const cell = String(s.cell ?? "");
      if (!SLICE_CELL_RE.test(cell)) {
        fail(`切片单元格坐标无效：${cell || "?"}`);
      }
      files[`slice_${cell}.csv`] = s.csv;
    }
    for (const [name, content] of Object.entries(files)) {
      writeFileSync(join(outDir, name), content, "utf8");
    }
  } catch (e) {
    fail(`写出文件失败：${outDir}（${e && e.message ? e.message : e}）`);
  }
}
process.stdout.write(res.report);
if (!res.report.endsWith("\n")) process.stdout.write("\n");
let issues = 0;
try {
  issues = JSON.parse(res.summary).issues ?? 0;
} catch {
  issues = 0;
}
process.exit(issues > 0 && !soft ? 1 : 0);
