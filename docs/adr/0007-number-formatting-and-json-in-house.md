# 0007 · 数字格式化与 JSON 拼接自己做

- 状态：已采纳
- 影响：`cutoff/util.mbt`、`cutoff/value.mbt`

## 背景

同一个引擎要跑在两个后端上（wasm-gc 跑测试，js 出货给浏览器）。如果数字的打印依赖宿主的浮点格式化，那么「值相等」和「值看起来相等」会分家：同一份代码在两个后端可能打出 `0.1` 和 `0.10000000000000001`，差分对拍会因为这种噪声失败，页面上也会出现两个后端不一致的显示。

## 决定

`util.mbt` 自己做 `fmt_num` / `parse_num`（含指数、尾零裁剪、`-0` 归一），`value.mbt` 自己做 JSON 拼接（`jstr` / `jint` / `jobj` / `jarr`）。

## 代价

- 多写了约 300 行工具代码，其中数字格式化最难写对；
- `ROUND` 走 IEEE-754：`ROUND(2.345, 2)` 得 2.34 而不是 2.35，这是浮点表示决定的，测试里只用能精确表示的输入。

## 验证

`util.mbt` 的「fmt_num basics」「parse_num basics」；跨后端一致性由 `moon test --target wasm-gc` 与 `moon test --target js` 跑同一批用例来保证。
