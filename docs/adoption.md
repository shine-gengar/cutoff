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
| `moon add`（**删掉 registry 缓存**后的首次） | **448 秒**（隔天复测 **319 秒**） |
| `moon run --target wasm-gc .` | 4 秒 |

瓶颈是 registry index 的克隆，包本身 644 KB。这几分钟里 `moon add` **一行输出都没有**，结束才打印两行——新人容易以为卡死而 Ctrl+C。两次实测差 40%（448 / 319），全是网络，所以文档里写的是区间，不写单一数字。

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

## 2026-12-14 · 第二轮（0.3.15）

同一位群友，同样删缓存，跑刚发布的 0.3.15：

```
consumer ok · cutoff 0.3.15
PASS 0.3.15
```

- `grep -qx "PASS 0.3.15"` 通过，`·` 那行是 UTF-8 `C2 B7`——ASCII 分流的目的是让脚本有东西可抓，这一步验证了。
- `moon run .`（不显式给 target，走 `preferred_target`）、`--target js`、`moon check --deny-warn` 全部照旧通过，本版没有回归。
- 冷启动复测 **319 秒**（上一轮 448 秒），差 40% 纯看网络；三份文档里的 448 因此改成了区间。

### 他们验对、但没有测试守着的一点

「区间包含自身」的四种环都稳定给 `#CYCLE!`、`cycle_path` 长度 1：`A3 = SUM(A1:A3)`、`A1 = SUM(A1:A3)`、命名区间 `区=A1:A3` 再 `=SUM(区)`、单格 `=A1+1`；新建即环与事后改成环结果一致。

结论是对的，但仓库里没有一条测试专门钉住这个形状（`engine_wbtest.mbt:46` 的 `=SUM(A1:A3)` 写在 A4，不在区间里）。0.3.16 补了 `cutoff/cycle_wbtest.mbt`。

### 他们又指出的三处文案

1. 448 秒是单次测量——已改成「319–448 秒（两次实测）」；
2. README 第 9 条的注释写成 `"12"`，按第 1–8 条实际是 `"6"`（`D1 = C1+1`，`C1 = 5`）——已改，并注明来源；
3. 「跑起来」第一句要求装 Node，但只 `moon add` 的消费者用不到——已改成「只当库用不需要 Node」。

## 2026-12-14 · 第三轮（0.3.16）

同样一次通过，而且把三种目标写法都试了：`--target wasm-gc`、不给 target（走 `preferred_target`）、`--target js`，三条路都打出

```
consumer ok · cutoff 0.3.16
PASS 0.3.16
```

`moon check --deny-warn` 零警告。这一轮他们还**把发布包解压出来直接 `moon test`**：wasm-gc 与 js 各 **120/120** 通过——第一次有人从包里而不是从仓库里跑测试，也顺带验证了 `cutoff/cycle_wbtest.mbt` 那四条确实在包里。

### 冷启动第三个样本

同一台机器、同样删 `~/.moon/registry`：**188 / 319 / 448 秒**，波动 2.4 倍。写「区间」会被下一个样本打破，所以文档改成**列样本**：「首次约 3–8 分钟（本机三次 188 / 319 / 448 秒）」。

### 升级路径（我们之前完全没写）

他用 0.3.15 的项目试了三种：

| 命令 | 结果 |
|---|---|
| `moon update` | 只刷索引 + 重解析，`moon.mod` 仍是 `@0.3.15`，跑出来还是 0.3.15 |
| 再跑 `moon add shine-gengar/cutoff` | 拒绝：`already exists, will not update it` |
| `moon add --upgrade shine-gengar/cutoff` | 升到 `@0.3.16`，正常 |

README、`docs/publishing.md` 与 `consumer/README.md` 现在都写了这句：升级用 `--upgrade`，另外两个看起来像升级、实际都不升。
