# A consumer of the published package

This directory is not part of the library: it is the three files a stranger would
write after reading the README, kept here so CI can run them against the
**published** package on every push.

```bash
mkdir -p /tmp/consumer && cd /tmp/consumer
cp /path/to/cutoff/consumer/main.mbt.in  main.mbt
cp /path/to/cutoff/consumer/moon.pkg.in  moon.pkg
cp /path/to/cutoff/consumer/moon.mod.in  moon.mod
moon add shine-gengar/cutoff
moon run --target wasm-gc .     # consumer ok · cutoff <version>
```

`moon add` 之后这三个模板其实**本地就有了**：发布包里带着 `consumer/`（`.mooncakes/shine-gengar/cutoff/consumer/main.mbt.in` 等四个文件），所以 `cp` 那三行只在你手上没有发布包时才需要。

`main.mbt` only uses API the README shows (its items 1–9), sixteen functions in
all — `new_sheet`, `set_cell`, `set_cells`, `set_name`, `names_of`, `value_at`,
`to_text`, `explain_cell`, `cycle_path`, `slice_csv`, `lint_sheet`, `sheet_stats`,
`find_all`, `trace_csv`, `cutoff_reason`, `version` — each with an assertion, so a
package that drops a symbol fails here.

Four things it pins down that are easy to get wrong when documenting:

- `moon add` writes the **dependency** into `moon.mod`; the **package import**
  in `moon.pkg` (`import { "shine-gengar/cutoff/cutoff" @cutoff }`) is the
  consumer's own line. The README says so; this file would fail if it did not.
- the target is explicit (`--target wasm-gc`) to make the check independent of any
  default: `moon.mod.in` already pins `preferred_target = "wasm-gc"`, so a bare
  `moon run .` works too on a machine without a C compiler, but CI spells the
  target out so a change to that default cannot silently move the job onto the
  native backend.
- the last two output lines are deliberately different: `consumer ok · cutoff …`
  is for a human, `PASS <version>` is for scripts — U+00B7 is mangled by a GBK
  console, and a gate that grepped the pretty line would fail on Windows for a
  reason that has nothing to do with the engine.
- **upgrading** is `moon add --upgrade shine-gengar/cutoff`. `moon update` only
  refreshes the index and re-resolves; it does not touch the version written into
  `moon.mod`, and a second plain `moon add` is refused with `already exists, will
  not update it`. Both look like upgrades and neither is one — a stranger hit all
  three paths on 0.3.15 and only the third moved the version.
