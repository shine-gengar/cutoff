# recalc

最小可运行示例：建一张小表、改一格、读报告。没有 DOM，没有 JSON——和页面用的是同一批调用。

```bash
moon run examples/recalc
```

## 四段输出分别对应什么

**1. 一张发票。** `load_cells` 一次装入 13 格，`recompute_all` 全量算一遍：

```
SKU         QTY         PRICE       AMOUNT
MB-01       4           249         996
MB-02       30          8.5         255
                                    1251
```

`AMOUNT` 是公式（`=B2*C2`），最后一行是 `=SUM(D2:D3)`——一条区间依赖，在引擎里存成**一个矩形**而不是两条边（[ADR-0001](../../docs/adr/0001-range-dependencies-as-rectangles.md)）。

**2. 改一格，看报告。**

```
-- after B2 = 40
visited=3  recomputed=3  skipped=0  changed=3
```

`visited` 是受影响集合，`recomputed` 是真正求值的格数，`skipped` 是因为值没变被跳过的，`changed` 是值真的变了的。四个数字都来自 `RecalcReport`，页面右侧那块面板读的就是它们。

**3. early cutoff 长什么样。**

```
-- cutoff chain, A1 = 42
visited=4  recomputed=2  skipped=2  changed=1
42          5           6           7
```

`B1 = A1-A1+5` 恒等于 5。改 A1 之后，B1 重算了但值没变，于是 C1、D1 **不重算**——`skipped=2`。这是整个项目最想说明的一件事（[ADR-0004](../../docs/adr/0004-early-cutoff-stops-propagation.md)）。

**4. 环往下游传染。**

```
#CYCLE!     #CYCLE!     #CYCLE!
```

`A1 = B1`、`B1 = A1` 成环，C1 只是读了 A1，也被标成 `#CYCLE!`。这不是省事：如果 C1 拿着算了一半的值继续算，增量实现和全量实现就会给出不同结果，逐格对拍立刻失效（[ADR-0003](../../docs/adr/0003-cycles-pollute-downstream.md)）。

## 换一个后端

引擎不碰 DOM，所以这个例子也能编到 native：

```bash
moon run examples/recalc --target native
```

只有 `webui/` 那个包需要 `extern "js"`。CI 里有一条专门的步骤跑上面这行，见 `.github/workflows/ci.yml`。
