# interop

Cross-engine comparison: the same sheets evaluated by this repository's engine
and by [`buguoshixc/mooncalc`](https://mooncakes.io/docs/buguoshixc/mooncalc),
with the disagreements classified instead of hidden.

## 为什么是 `.in` 文件

`interop/` 里的三个文件是**模板**，不是这个仓库里可编译的包。原因是：一个目录只要带着 `moon.pkg`，就会被上层模块当成自己的包去编译，而这里需要的依赖（`buguoshixc/mooncalc`）不应该进入 `shine-gengar/cutoff` 的依赖图——本项目与它是并列关系，不是上下游。

所以模板放在这里供人阅读，运行前复制出去：

```bash
tmp=$(mktemp -d)
cp interop/main.mbt.in   "$tmp/main.mbt"
cp interop/moon.pkg.in   "$tmp/moon.pkg"
cp interop/moon.mod.in   "$tmp/moon.mod"
cd "$tmp" && moon run .
```

`moon.mod.in` 里的 `preferred_target = "wasm-gc"` 是为了让它在 `moonrun` 下直接跑，不需要 Node。

## 输出怎么读

程序会打印 6000 次求值的分类计数、一段 `speed:` 计时（同一批语料在两个引擎上各跑一次批量装入 + 一次整表求值，不进门禁），以及、按函数名排序的分歧数、以及每一类的样例；「一方是值、一方是错误」的格子会按**谁先拒绝**再分一次，`IF` 的分歧还会按**原因**分桶（自己的实参 / 上游传下来的 / 空对 0 / 求值顺序），分法与结论写在 [`../docs/interop.md`](../docs/interop.md)。

**它是门禁，但守的不是一致率。** 程序末尾把上面报告的每个数字拼成一行（求值数、五个分类桶、形状两侧、前六个函数），与 `main.mbt.in` 里记录的一行比对；动一个就非零退出。分歧仍然是事实、不是失败；门禁挡住的是「记录过的差异不许悄悄变了没人知道」。要改就先读、先写进 `docs/interop.md`，再更新那行记录。

`moon run --target wasm-gc . -- --dump` 额外打印 `ROW\t类别\t格\t函数\t公式\tcutoff\tmooncalc\t自身/下游` 行；`web/disagreements.html` 的 382 行就是这些行生成的。CI 不带 `--dump`，所以门禁输出与以前一样。

想换一组语料：改 `main()` 里的 `Rng::{ s: 20261212 }` 种子，或 `sheets` 的数量。生成器只使用两个引擎都声称支持的语法：算术与比较、`A1:B3` 区间、`SUMIF` 的三参数形式（含第三参数 `sum_range`，两个引擎都实现了），以及 26 个函数里能在 mooncalc 里找到对应的那些。
