# 外部运行记录

这一页只记**别人**跑出来的结果，不记我自己。每次一条，附环境、命令与输出；能复现的失败比成功更有价值。

> **关于「别人」是谁。** 下面三次运行都由**豆包（Doubao）的工作模式代理**执行，结果由项目作者转达。它是一个真外部执行者：自己的机器、自己删缓存、自己从注册表装包——所以这些记录能证明「发布出去的包在干净环境里能跑」，也真找出了十来处文档错误。
>
> 但它**不是人类使用者**：没有人把它用在自己的工作里，也没有 GitHub 账号可以背书。所以本项目目前的真实口径是：**独立验证 1 个外部代理，外部维护者互动 1 次（未采用），多轮外部评审（逐条反馈、未背书），人类采用 0**。这条区别写在这里，是为了不让下一个人把这一页当成「有人用了」。
>
> 下面新增的两节是 2026-12 的真实外部互动：一次公开 GitHub issue 往来（`t-ujiie-g/yxl#142`，作者发起、维护者回复、最终未采用），以及几轮外部评审的逐条反馈与对应版本。它们证明「反馈被采纳并落到可核对的版本」，**不等于**「有人把 Cutoff 用在自己的工作里」——后者仍然是 0。

## 2026-12-13 · 第一轮外部冷启动（0.3.14）

| 项 | 值 |
|---|---|
| 运行者 | 豆包工作模式代理（外部执行，结果由作者转达） |
| 环境 | Linux（Debian 12，内核 6.6，x86_64）· `moon 0.1.20261207` · `moonc v1.0.0-rc2` |
| 命令 | `moon add shine-gengar/cutoff && moon run --target wasm-gc .` |
| 结果 | **一次通过**，无编译错误、无断言失败 |

```
consumer ok · cutoff 0.3.14
```

同一轮它还跑了：`moon check --deny-warn` 零警告；`--target js` 输出同一行；`mooncakes.io` 文档页 HTTP 200。

### 它量出来的数字

| 步骤 | 耗时 |
|---|---|
| `moon add`（**删掉 registry 缓存**后的首次） | **448 秒**（隔天复测 **319 秒**） |
| `moon run --target wasm-gc .` | 4 秒 |

瓶颈是 registry index 的克隆，包本身 762 KB。这几分钟里 `moon add` **一行输出都没有**，结束才打印两行——新人容易以为卡死而 Ctrl+C。两次实测差 40%（448 / 319），全是网络；后续样本继续拉到 29–448 秒（六次波动 15 倍），所以 README 与 publishing 现在直接说「几十秒到七分钟，取决于到 GitHub 的链路；全程静默，别 Ctrl+C」，不写看似 SLO 的区间。

### 它指出的、已经改掉的

1. 「八件事」与实际不符：README 的示例里没有 `value_at` / `to_text` / `find_all` / `names_of` / `version`，而 `consumer/` 第一行断言就在用它们——现在补了第 9 条「读回来」，并把开头的数字改成与示例一致。
2. `consumer/` 的注释写着 "API the README advertises"，在补第 9 条之前这句话是不成立的；现在成立，注释也改成「README 里出现过的那些」。
3. `--target wasm-gc` 的解释会和模板自相矛盾（模板的 `moon.mod` 已经 `preferred_target = "wasm-gc"`）；`consumer/README.md` 改成「CI 显式写目标是为了不依赖默认值」。
4. 输出里的 `·` 是 U+00B7，GBK 控制台下会乱码，脚本 `grep` 匹配不上：`consumer/main.mbt.in` 之后多打一行纯 ASCII `PASS <version>`，给人看的那行不变。
5. 我给的转发说明让用 `curl` 拉三个模板，其实**发布包里就带着** `consumer/`（`.mooncakes/…/consumer/main.mbt.in` 等四个文件）——`moon add` 之后本地就有，`consumer/README.md` 已写明。

### 它指出、但没改的

- `moon add` 的静默与慢是 MoonBit 工具链的行为，只能在文档里提醒；
- 包解压后 `docs/` 占 121 KB（它量的是 168 KB），作为库消费者确实偏重——但发布设计文档是这个项目的明确取舍（`docs/publishing.md`），保持；
- 漏写 `import` 时 `moonc` 会为每个 `@cutoff` 各报一条 `[4037]`，一次刷十几条——这是编译器的行为，报错本身准确，不改。

## 2026-12-14 · 第二轮（0.3.15）

同一个代理，同样删缓存，跑刚发布的 0.3.15：

```
consumer ok · cutoff 0.3.15
PASS 0.3.15
```

- `grep -qx "PASS 0.3.15"` 通过，`·` 那行是 UTF-8 `C2 B7`——ASCII 分流的目的是让脚本有东西可抓，这一步验证了。
- `moon run .`（不显式给 target，走 `preferred_target`）、`--target js`、`moon check --deny-warn` 全部照旧通过，本版没有回归。
- 冷启动复测 **319 秒**（上一轮 448 秒），差 40% 纯看网络；三份文档里的 448 因此改成了区间。

### 它验对、但没有测试守着的一点

「区间包含自身」的四种环都稳定给 `#CYCLE!`、`cycle_path` 长度 1：`A3 = SUM(A1:A3)`、`A1 = SUM(A1:A3)`、命名区间 `区=A1:A3` 再 `=SUM(区)`、单格 `=A1+1`；新建即环与事后改成环结果一致。

结论是对的，但仓库里没有一条测试专门钉住这个形状（`engine_wbtest.mbt:46` 的 `=SUM(A1:A3)` 写在 A4，不在区间里）。0.3.16 补了 `cutoff/cycle_wbtest.mbt`。

### 它又指出的三处文案

1. 448 秒是单次测量——已改成「319–448 秒（两次实测）」；
2. README 第 9 条的注释写成 `"12"`，按第 1–8 条实际是 `"6"`（`D1 = C1+1`，`C1 = 5`）——已改，并注明来源；
3. 「跑起来」第一句要求装 Node，但只 `moon add` 的消费者用不到——已改成「只当库用不需要 Node」。

## 2026-12-14 · 第三轮（0.3.16）

同样一次通过，而且把三种目标写法都试了：`--target wasm-gc`、不给 target（走 `preferred_target`）、`--target js`，三条路都打出

```
consumer ok · cutoff 0.3.16
PASS 0.3.16
```

`moon check --deny-warn` 零警告。这一轮它还**把发布包解压出来直接 `moon test`**：wasm-gc 与 js 各 **120/120** 通过——第一次有人从包里而不是从仓库里跑测试，也顺带验证了 `cutoff/cycle_wbtest.mbt` 那四条确实在包里。

### 冷启动第三个样本

同一台机器、同样删 `~/.moon/registry`：**188 / 319 / 448 秒**，波动 2.4 倍。写「区间」会被下一个样本打破；后续样本扩到六次 **29 / 79 / 188 / 210 / 319 / 448 秒**（波动 15 倍），0.3.44 起 README 与 publishing 改说「几十秒到七分钟，取决于到 GitHub 的链路；全程静默，别 Ctrl+C」。

### 升级路径（我们之前完全没写）

它用 0.3.15 的项目试了三种：

| 命令 | 结果 |
|---|---|
| `moon update` | 只刷索引 + 重解析，`moon.mod` 仍是 `@0.3.15`，跑出来还是 0.3.15 |
| 再跑 `moon add shine-gengar/cutoff` | 拒绝：`already exists, will not update it` |
| `moon add --upgrade shine-gengar/cutoff` | 升到 `@0.3.16`，正常 |

README、`docs/publishing.md` 与 `consumer/README.md` 现在都写了这句：升级用 `--upgrade`，另外两个看起来像升级、实际都不升。


## 2026-12-25/26 · GitHub 外部维护者互动：t-ujiie-g/yxl#142

| 项 | 值 |
|---|---|
| 位置 | <https://github.com/t-ujiie-g/yxl/issues/142>（作者 `shine-gengar` 发起；维护者 `t-ujiie-g` 回复；已关闭） |
| 建议 | 在 yxl 的 CI 里用 `shine-gengar/xlsx-check` 校验生成的工作簿（公式 lint / 错误值 / 环） |
| 维护者回复 | [comment 8080371260](https://github.com/t-ujiie-g/yxl/issues/142#issuecomment-8080371260)（2026-12-26）：**「I'll pass for now」**——yxl 的示例使用 `INDEX`/`MATCH`、很多工作簿跨多个工作表，超出当时 xlsx-check 的覆盖面；且 yxl 的 CI 已经跑 Open XML SDK validator 校验文件有效性 |
| 我们的跟进 | [comment 8084524984](https://github.com/t-ujiie-g/yxl/issues/142#issuecomment-8084524984)（2026-12-26）：告知两条边界已补上，附多表 fixture 与包链接；明确不要求任何动作（No action requested） |
| 结果 | **未采用**：维护者没有再回复，没有 PR、没有依赖、没有把 yxl 接入 CI；`yxl` 的 `Index/MATCH` + 多工作表边界被当作需求采纳进本项目 |

由这次交互落到仓库的改动：

- **引擎 `0.3.48`**：新增 `INDEX(array, row, [col])`、`MATCH(lookup, array, [type])`（匹配类型 1/0/-1，文本 ASCII 不区分大小写）与第 8 类错误 `#N/A`（未找到）；测试 127 → 129（Issue #75）。
- **`xlsx-check 0.1.1`**：把所有工作表铺进一张虚拟 Cutoff 表，真正求值跨表引用/跨表范围/工作簿级与局部命名区间/跨表环，错误来源、环、切片与 trace 映射回 `Sheet!A1`；新增 `--all-sheets`（以及浏览器复选框）与 3 表 fixture `multisheet-template.xlsx`（跨表 + 名称 + `INDEX`/`MATCH`）；测试 8 → 10，浏览器冒烟 11 → 14。
- **`0.3.49`**：根 `moon.mod` 的 `preferred_target` 统一为 `wasm-gc`（与 `consumer/` 模板和 README 一致）。
- **`xlsx-check 0.1.2`–`0.1.5`**：后续消费者毛边修补（见下一节）。

## 2026-12 · 多轮外部评审（逐条反馈，经对话转达）

这几轮反馈来自外部评审者（不是上面那个代理，也没有公开 GitHub 账号可以背书），按条目指出问题；作者逐条改代码/文档并在 CI、测试或发布包里验证。**它们不是采用记录**，只是「有人认真挑错、我们照做」的清单：

| 轮次 | 反馈内容 | 落到的版本 / 改动 |
| --- | --- | --- |
| 第 1 轮（0.1.1） | 六条消费者毛边：`mbtexcel` 不支持 wasm-gc 却没在文首说明；工具 README 的库示例编译不过；示例还要 `moon add moonbitlang/x`；`preferred_target` 在根模块/示例/README 不一致；文档残留旧版本号；没有 MoonBit 工具链时缺少一行可跑的 CLI | `xlsx-check 0.1.2`：文首后端边界、可编译 README 示例、`examples/consumer/`、`bin/xlsx-check.mjs` + 根 `package.json`、版本号清理；`0.3.49` 统一 `preferred_target` |
| 第 2 轮（0.1.2） | 复核：`examples/consumer` 有问题仍退出 0，照抄做 CI 门禁会漏；`core/` 能否声明 native/wasm 需要 CI 证据；`mbtexcel` 归因写错（它支持 native+js+wasm、只是不支持 wasm-gc）；judge 页残留 `127/127`；Pages 503 时缺少替代入口 | `xlsx-check 0.1.3`：consumer 退出码 1（`--soft` 保留 0）、`core/` 声明放宽为 `native+js+wasm` 并加 `moon check --target native/wasm ./core`、更正归因、修 `127/127`、`verify-live.mjs` 对 503 重试、首屏给 mooncakes/演示脚本/空目录入口 |
| 第 3 轮（0.1.3） | 复核：Node CLI 需要 clone 仓库却没写清（`.moonignore` 排除了 `bin/` 与 `web/`）；工具 README 缺 native/wasm 实测日志；评委页补独立包体量 | `xlsx-check 0.1.4`：工具/根中英文 README、`web/xlsx-check.html`、CLI 帮助明确 clone 说明；工具 README 补 CI 日志；评委页补独立包体量 |
| 第 4 轮（0.3.49 / 0.1.4） | 七条：① 单文件 CLI 作为 GitHub Release 资产并给一行 `curl` 安装；② 给 `moonbitlang/mbtexcel` 提跨表/`INDEX`/`MATCH` 边界与 wasm-gc 声明两个 issue，并把外部互动写进 `docs/adoption.md`；③ `CheckOptions` 缺 `default()` / `with_edits` / `with_slices` / `with_all_sheets`；④ `check_bytes` 强制生成所有报告字符串，应提供 `report: Bool` 或 `check_issues()`；⑤ `CheckResult.status: String` 改枚举 `Status { Pass, Fail }`，字符串 `why` 改 `TraceWhy`；⑥ Cutoff 增加 A1 地址 API `set_a1` / `value_a1`；⑦ 文档写 129 测试而 `moon test` 打 130（`#skip` 的 nightly 收敛测试），bench-gate 的 open/alloc 上限 1.0 实际只有 0.025（约 40× 冗余），换成 open+末行首次编辑 | `cutoff 0.3.50`：`set_a1` / `value_a1` / `trace_entries`、控制台 `why` 用 `TraceWhy` 枚举、41 个 bench 场景与 `open+末行首次编辑/alloc ≤ 20` 门禁、文档测试数 130（`--include-skipped` 131）；`xlsx-check 0.1.5`：`CheckOptions::default()` + builders、`check_issues() -> Array[Issue]`、`Status` / `IssueKind` 枚举；`scripts/build-xlsx-cli.mjs` 生成单文件 `xlsx-check.mjs`（Release 资产，`curl -fsSLO …/releases/latest/download/xlsx-check.mjs && node xlsx-check.mjs 模板.xlsx`）；本页与 `docs/upstream-issues/` 的 issue 草稿 |

### 上游 issue 草稿（未能真正提交）

维护者要求给 `moonbitlang/mbtexcel` 提两个 issue，但截至本次修改：

- `github.com/moonbitlang/mbtexcel` 与 `github.com/moonbitlang/office.mbt` 的 **GitHub Issues 已关闭**（`has_issues=false`，README 说明迁移到 MoonHub）；`gh issue create`/API 无法创建 issue；
- MoonHub（`moonhub-dev.mooncakes.io`）注册需要邀请码，本会话没有 MoonHub 账号/邀请码。

所以两个 issue 已写成可直接粘贴的完整草稿（含最小复现、版本、工具链版本、逐条期望与实际、原始错误文本）：

- [`docs/upstream-issues/mbtexcel-eval-boundaries.md`](upstream-issues/mbtexcel-eval-boundaries.md)：`Workbook::calc_cell_value` 的跨表/`INDEX`/`MATCH` 求值边界（单行 `INDEX(range, n)` 给 `#REF!`、`INDEX(...,0,col)` 给 `#VALUE!`、精确 `MATCH` 区分大小写给 `#N/A`；跨表标量/范围/`SUM`/`INDEX`/`MATCH` 正常）；
- [`docs/upstream-issues/mbtexcel-wasm-gc.md`](upstream-issues/mbtexcel-wasm-gc.md)：`mbtexcel@0.4.1` 的 `supported_targets = "native+js+wasm"` 缺 `wasm-gc`，含两条原始编译错误。

**状态：草稿已备好，尚未提交到上游**（等 GitHub issues 恢复或拿到 MoonHub 邀请码后粘贴；本仓库不会把它假装成「已提交」）。
