# 第一个外部使用者（运行记录）

这一页只记**别人**跑出来的结果，不记我自己。每次一条，附环境、命令与输出；能复现的失败比成功更有价值。

## 2026-12-13 · 第一次外部冷启动

| 项 | 值 |
|---|---|
| 运行者 | 一位群友（GitHub ID 待补——对方回执里留了占位符，没填自己的账号） |
| 环境 | Linux（Debian 12，内核 6.6，x86_64）· `moon 0.1.20261207` · `moonc v1.0.0-rc2` |
| 命令 | `moon add shine-gengar/cutoff && moon run --target wasm-gc .` |
| 结果 | **一次通过**，无编译错误、无断言失败 |

```
consumer ok · cutoff 0.3.14
```

同一轮他们还跑了：`moon check --deny-warn` 零警告；`--target js` 输出同一行；`mooncakes.io` 文档页 HTTP 200。

### 他们量出来的数字

| 步骤 | 耗时 |
|---|---|
| `moon add`（**删掉 registry 缓存**后的首次） | **448 秒** |
| `moon run --target wasm-gc .` | 4 秒 |

瓶颈是 registry index 的克隆，包本身 644 KB。这 7 分半里 `moon add` **一行输出都没有**，结束才打印两行——新人容易以为卡死而 Ctrl+C。README 与 `docs/publishing.md` 现在都写了这句提醒。

### 他们指出的、已经改掉的

1. 「八件事」与实际不符：README 的示例里没有 `value_at` / `to_text` / `find_all` / `names_of` / `version`，而 `consumer/` 第一行断言就在用它们——现在补了第 9 条「读回来」，并把开头的数字改成与示例一致。
2. `consumer/` 的注释写着 "API the README advertises"，在补第 9 条之前这句话是不成立的；现在成立，注释也改成「README 里出现过的那些」。
3. `--target wasm-gc` 的解释会和模板自相矛盾（模板的 `moon.mod` 已经 `preferred_target = "wasm-gc"`）；`consumer/README.md` 改成「CI 显式写目标是为了不依赖默认值」。
4. 输出里的 `·` 是 U+00B7，GBK 控制台下会乱码，脚本 `grep` 匹配不上：`consumer/main.mbt.in` 之后多打一行纯 ASCII `PASS <version>`，给人看的那行不变。
5. 我给的转发说明让用 `curl` 拉三个模板，其实**发布包里就带着** `consumer/`（`.mooncakes/…/consumer/main.mbt.in` 等四个文件）——`moon add` 之后本地就有，`consumer/README.md` 已写明。

### 他们指出、但没改的

- `moon add` 的静默与慢是 MoonBit 工具链的行为，只能在文档里提醒；
- 包解压后 `docs/` 占 121 KB（他们量的是 168 KB），作为库消费者确实偏重——但发布设计文档是这个项目的明确取舍（`docs/publishing.md`），保持；
- 漏写 `import` 时 `moonc` 会为每个 `@cutoff` 各报一条 `[4037]`，一次刷十几条——这是编译器的行为，报错本身准确，不改。
