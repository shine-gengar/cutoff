# 0006 · 页面直接读 `RecalcReport`，不套一层 JSON

- 状态：已采纳
- 影响：`cutoff/api.mbt`、`webui/main.mbt`

## 背景

引擎一开始只有一条字符串协议：`set \t A1 \t 42` 进、JSON 出。命令行、基准脚本和第三方都用它。但页面和引擎是同一门语言、同一个进程，页面再走一遍「拼 JSON → 解析 JSON」，多出一次分配和一次解析，还会把结构体字段名写死在两处。

## 决定

页面直接调引擎函数：`set_cell` 返回 `RecalcReport`，字段直接读；`value_at` / `text_at` / `provenance` / `trace_edges` 同理。

字符串协议保留在 `api.mbt` 里，但只服务仓库外的调用方（`scripts/bench.mjs`、命令行、第三方集成）。它是**对外接口**，不是页面和引擎之间的内部边界。

## 代价

- 两条调用路径都要维护：改引擎 API 时，`api.mbt` 的字符串协议要一起改；
- `api.mbt` 里有一份形状校验（`clamp_shape`），和引擎侧的上限必须一致——这个隐患在 2026-12 已经收口：上限下沉到 `new_sheet`，`api.mbt` 改为复用它。

## 验证

`api.mbt` 的「api roundtrip」「bulk restores a workbook in one sweep」保证协议仍然可用；浏览器冒烟保证页面路径没有回归。
