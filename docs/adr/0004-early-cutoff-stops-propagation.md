# 0004 · 值不变就停止传播（early cutoff）

- 状态：已采纳
- 影响：`cutoff/engine.mbt`（重算循环）、`cutoff/value.mbt`（`value_eq`）

## 背景

重算一个格子之后，它的下游**可能**变，也可能不变。`B1 = A1-A1+5` 恒等于 5：把 A1 从 10 改成 42，B1 仍然重算，但结果没变。如果继续往下传，C1…J1 全都会被重算，而它们的输入其实没动。

## 决定

每算完一个格子就与旧值比较：

- 相等 → 不标记变化，它的下游整片跳过，计入 `skipped`；
- 不等 → 标记变化，继续按后序推进，计入 `changed`。

比较用 `value_eq` 而不是 `==`：`NaN` 与错误值需要按「同一类错误算相等」处理，浮点也要避免把 `-0.0` 和 `0.0` 当成不同值。

## 代价

- 每格多一次比较和一次历史值读取；
- 必须保证「值相等 ⇒ 下游结果必然相同」这个前提成立：本库的求值是纯函数，没有时间、随机、IO，所以成立。将来若加 `RAND()` 或 `NOW()`，这条决定要重审。

## 验证

`engine.mbt` 的「engine cutoff stops downstream work」断言 `recomputed` / `skipped`；`bench.mjs` 的 cutoff 场景（visited=12 / recomputed=2 / skipped=10）把它量出来；页面上可以逐个看到被跳过的格子变灰。
