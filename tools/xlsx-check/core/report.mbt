// Markdown report, CSV exports, JSON summary, and output directory writing.

///|
/// Wraps `content` in a fenced code block whose fence is longer than any
/// backtick run inside it, so cell text or CSV fields cannot close the fence
/// early and turn the rest of the report into Markdown.
fn write_code_block(
  sb : StringBuilder,
  lang : String,
  content : String,
) -> Unit {
  let mut run = 0
  let mut longest = 0
  for c in content {
    if c == '`' {
      run = run + 1
      if run > longest {
        longest = run
      }
    } else {
      run = 0
    }
  }
  let n = if longest < 3 { 3 } else { longest + 1 }
  sb.write_char('\n')
  for _ in 0..<n {
    sb.write_char('`')
  }
  sb.write_string(lang)
  sb.write_char('\n')
  sb.write_string(content)
  if !content.has_suffix("\n") {
    sb.write_char('\n')
  }
  for _ in 0..<n {
    sb.write_char('`')
  }
  sb.write_char('\n')
}

///|
fn issue_count(a : Analysis) -> Int32 {
  let mut n = a.lint.length() + a.errors.length() + a.load.unsupported.length()
  match a.edit {
    Some(e) => if e.parse_msg.length() > 0 { n = n + 1 }
    None => ()
  }
  n
}

///|
fn dialect_changed_count(a : Analysis) -> Int32 {
  let mut n = 0
  for c in a.cells {
    if c.kind != "literal" && c.original != c.text {
      n = n + 1
    }
  }
  n
}

///|
fn write_report_lines(
  sb : StringBuilder,
  a : Analysis,
  opts : Options,
  written : Array[String],
) -> Unit {
  let info = a.load
  let issues = issue_count(a)
  sb.write_string("# xlsx 模板体检报告\n\n")
  sb.write_string("- 文件：`\{md_cell(a.file)}`\n")
  let sheet_mode = if info.used_default {
    "默认活动工作表"
  } else {
    "--sheet 指定"
  }
  sb.write_string(
    "- 工作表：`\{md_cell(info.sheet)}`（\{sheet_mode}）；工作簿共 \{info.sheet_names.length()} 个工作表",
  )
  if info.sheet_names.length() > 1 {
    let others : Array[String] = []
    for name in info.sheet_names {
      if name != info.sheet {
        others.push(md_cell(name))
      }
    }
    sb.write_string(
      "，其它工作表：\{others.join("、")}（作为跨表依赖载入）",
    )
  }
  sb.write_string("\n")
  sb.write_string(
    "- 规模：工作表尺寸 \{info.cols}×\{info.rows}，已载入 \{info.cells.length()} 个单元格（\{info.formulas} 个公式、\{info.literals} 个字面量）；工作簿存储 \{info.stored_cells} 格，合并单元格 \{info.merged_cells} 处\n",
  )
  let mut names_loaded = 0
  let mut names_skipped = 0
  for n in info.names {
    if n.status == "已载入" {
      names_loaded = names_loaded + 1
    } else {
      names_skipped = names_skipped + 1
    }
  }
  sb.write_string(
    "- 命名区间：已载入 \{names_loaded} 个，跳过 \{names_skipped} 个\n",
  )
  sb.write_string("- 引擎：Cutoff \{a.cutoff_version}\n")
  let changed_dialect = dialect_changed_count(a)
  if changed_dialect > 0 {
    sb.write_string(
      "- Excel 方言：\{changed_dialect} 条公式的 `$` 绝对引用/大小写坐标已归一化为 Cutoff 写法（原文保留在报告与 cells.csv；lint 的填充模式按原始公式校正）\n",
    )
  }
  let edit_parse_bad = match a.edit {
    Some(e) => e.parse_msg.length() > 0
    None => false
  }
  let edit_note = if edit_parse_bad { "，编辑解析 1" } else { "" }
  let unsupported_note = if info.unsupported.length() > 0 {
    "，不支持特性 \{info.unsupported.length()}"
  } else {
    ""
  }
  let verdict = if issues == 0 {
    "**通过**（未发现 lint / 公式错误 / 不支持特性）"
  } else {
    "**发现问题**（\{issues} 项：lint \{a.lint.length()}，错误/解析 \{a.errors.length()}\{edit_note}\{unsupported_note}）"
  }
  sb.write_string("- 结论：\{verdict}")
  if issues > 0 && opts.soft {
    sb.write_string("（已指定 `--soft`，仍以 0 退出）")
  }
  sb.write_string("\n")
  sb.write_string(
    "- 退出码：用法/读取失败为 2；体检有问题为 1（可用 `--soft` 改为 0）；否则 0\n",
  )

  if info.warnings.length() > 0 {
    sb.write_string("\n## 读入警告\n\n")
    let cap = if info.warnings.length() > 60 {
      60
    } else {
      info.warnings.length()
    }
    for i in 0..<cap {
      sb.write_string("- \{md_cell(info.warnings[i])}\n")
    }
    if info.warnings.length() > cap {
      sb.write_string("- ……还有 \{info.warnings.length() - cap} 条\n")
    }
  }

  // ---- template health ----------------------------------------------------
  sb.write_string("\n## 1. 体检结果\n\n")
  sb.write_string("### Lint（静态体检）\n\n")
  if a.lint.length() == 0 {
    sb.write_string("未发现 lint 问题。\n")
  } else {
    sb.write_string("| 单元格 | 规则 | 发现 |\n| --- | --- | --- |\n")
    for f in a.lint {
      sb.write_string(
        "| \{@cutoff.cell_name(f.col, f.row)} | \{f.rule} | \{md_cell(f.msg)} |\n",
      )
    }
  }

  sb.write_string("\n### 不支持的特性\n\n")
  if info.unsupported.length() == 0 {
    sb.write_string(
      "未发现工具无法展开的 Excel 特性（数组公式/数据表）。\n",
    )
  } else {
    for item in info.unsupported {
      sb.write_string("- \{md_cell(item)}\n")
    }
  }

  sb.write_string("\n### 公式解析错误\n\n")
  let parse_rows : Array[IssueError] = []
  for e in a.errors {
    if e.kind == "parse" {
      parse_rows.push(e)
    }
  }
  if parse_rows.length() == 0 {
    sb.write_string("没有公式解析错误。\n")
  } else {
    sb.write_string("| 单元格 | 公式 | 详情 |\n| --- | --- | --- |\n")
    for e in parse_rows {
      sb.write_string(
        "| \{@cutoff.cell_name(e.col, e.row)} | `\{md_cell(e.formula)}` | \{md_cell(e.detail)} |\n",
      )
    }
  }

  sb.write_string("\n### 错误值\n\n")
  let value_errors : Array[IssueError] = []
  for e in a.errors {
    if e.kind != "parse" {
      value_errors.push(e)
    }
  }
  if value_errors.length() == 0 {
    sb.write_string("没有计算错误值。\n")
  } else {
    sb.write_string(
      "| 单元格 | 值 | 公式 | 来源 | 说明 |\n| --- | --- | --- | --- | --- |\n",
    )
    let cap = if value_errors.length() > 200 {
      200
    } else {
      value_errors.length()
    }
    for i in 0..<cap {
      let e = value_errors[i]
      sb.write_string(
        "| \{@cutoff.cell_name(e.col, e.row)} | `\{md_cell(e.value)}` | `\{md_cell(e.formula)}` | \{md_cell(e.source)} | \{md_cell(e.detail)} |\n",
      )
    }
    if value_errors.length() > cap {
      sb.write_string(
        "\n（只列前 \{cap} 个；全部 \{value_errors.length()} 个见 `errors.csv`）\n",
      )
    }
  }

  sb.write_string("\n### 命名区间\n\n")
  if info.names.length() == 0 {
    sb.write_string("工作簿没有定义名称。\n")
  } else {
    sb.write_string("| 名称 | 引用 | 状态 |\n| --- | --- | --- |\n")
    let cap = if info.names.length() > 100 { 100 } else { info.names.length() }
    for i in 0..<cap {
      let n = info.names[i]
      sb.write_string(
        "| \{md_cell(n.name)} | `\{md_cell(n.refers_to)}` | \{md_cell(n.status)} |\n",
      )
    }
    if info.names.length() > cap {
      sb.write_string("\n（只列前 \{cap} 个）\n")
    }
  }

  // ---- full recompute -----------------------------------------------------
  sb.write_string("\n## 2. 全量重算\n\n")
  if info.sheet_names.length() > 1 {
    sb.write_string(
      "（计数是整个工作簿 \{info.sheet_names.length()} 个工作表合并重算的结果）\n\n",
    )
  }
  sb.write_string(
    "| visited | recomputed | skipped | changed | cycles |\n| ---: | ---: | ---: | ---: | ---: |\n",
  )
  sb.write_string(
    "| \{a.full.visited} | \{a.full.recomputed} | \{a.full.skipped} | \{a.full.changed} | \{a.full.cycles} |\n",
  )

  // ---- what-if edit / trace ------------------------------------------------
  sb.write_string("\n## 3. 可解释重算\n\n")
  match a.edit {
    Some(edit) => {
      sb.write_string("本次指定了 \{edit.count} 处编辑：\n\n")
      for e in opts.edits {
        sb.write_string(
          "- `\{@cutoff.cell_name(e.col, e.row)}` ← `\{md_cell(e.raw)}`\n",
        )
      }
      sb.write_string("\n")
      if edit.parse_msg.length() > 0 {
        sb.write_string(
          "- **编辑解析失败**：\{md_cell(edit.parse_msg)}\n",
        )
      }
      sb.write_string(
        "- 增量重算：visited=\{edit.visited}，recomputed=\{edit.recomputed}，skipped=\{edit.skipped}，changed=\{edit.changed}，cycles=\{edit.cycles}\n",
      )
      sb.write_string("- trace：保留 \{edit.trace.rows} 行")
      if edit.trace.truncated {
        sb.write_string(
          "（触发 512 行上限，完整 sweep 访问了 \{edit.visited} 格）",
        )
      }
      sb.write_string("\n")
      if opts.want_trace {
        write_code_block(sb, "csv", edit.trace.csv)
      } else if opts.out_dir is Some(_) {
        sb.write_string(
          "- 逐格 trace 已写入 `trace.csv`（加 `--trace` 也会在本报告展开）\n",
        )
      } else {
        sb.write_string(
          "- 加 `--trace` 可在报告中展开逐格 trace，或用 `--out DIR` 写出 trace.csv\n",
        )
      }
    }
    None =>
      match a.full_trace {
        Some(t) => {
          sb.write_string(
            "- 未指定 `--edit`，按 `--trace` 导出整表重算的 trace：保留 \{t.rows} 行",
          )
          if t.truncated {
            sb.write_string("（触发 512 行上限）")
          }
          write_code_block(sb, "csv", t.csv)
        }
        None =>
          sb.write_string(
            "未指定 `--edit`。用 `--edit A1=41 --trace` 观察一次编辑的增量重算与传播停点。\n",
          )
      }
  }

  // ---- slices --------------------------------------------------------------
  if a.slices.length() > 0 {
    sb.write_string("\n## 4. 依赖切片\n\n")
    for s in a.slices {
      let name = @cutoff.cell_name(s.col, s.row)
      sb.write_string("- `\{name}`：\{s.count} 个单元格")
      if s.count >= 512 {
        sb.write_string(
          "（达到 512 格上限，若闭包更大则只保留前 512 格）",
        )
      }
      if opts.out_dir is Some(_) {
        sb.write_string("；CSV 见 `slice_\{name}.csv`")
      }
      sb.write_string("\n")
      if opts.out_dir is None {
        write_code_block(sb, "csv", s.csv)
      }
    }
  }

  if written.length() > 0 {
    sb.write_string("\n## 5. 写出文件\n\n")
    for f in written {
      sb.write_string("- `\{f}`\n")
    }
  }
}

///|
fn render_report(
  a : Analysis,
  opts : Options,
  written : Array[String],
) -> String {
  let sb = StringBuilder(capacity=4096)
  write_report_lines(sb, a, opts, written)
  sb.to_string()
}

///|
fn render_cells_csv(a : Analysis) -> String {
  let sb = StringBuilder(capacity=256 + a.cells.length() * 48)
  sb.write_string(
    "cell,kind,original,cutoff_text,value,error_kind,error_source,xlsx_display\n",
  )
  for c in a.cells {
    sb.write_string(csv_field(@cutoff.cell_name(c.col, c.row)))
    sb.write_char(',')
    sb.write_string(csv_field(c.kind))
    sb.write_char(',')
    sb.write_string(csv_field(c.original))
    sb.write_char(',')
    sb.write_string(csv_field(c.text))
    sb.write_char(',')
    sb.write_string(csv_field(c.value))
    sb.write_char(',')
    sb.write_string(csv_field(c.error_kind))
    sb.write_char(',')
    sb.write_string(csv_field(c.error_source))
    sb.write_char(',')
    sb.write_string(csv_field(c.display))
    sb.write_char('\n')
  }
  sb.to_string()
}

///|
fn render_lint_csv(a : Analysis) -> String {
  let sb = StringBuilder(capacity=64 + a.lint.length() * 60)
  sb.write_string("cell,message,rule\n")
  for f in a.lint {
    sb.write_string(csv_field(@cutoff.cell_name(f.col, f.row)))
    sb.write_char(',')
    sb.write_string(csv_field(f.msg))
    sb.write_char(',')
    sb.write_string(csv_field(f.rule))
    sb.write_char('\n')
  }
  sb.to_string()
}

///|
fn render_errors_csv(a : Analysis) -> String {
  let sb = StringBuilder(capacity=64 + a.errors.length() * 64)
  sb.write_string("cell,value,kind,formula,source,detail\n")
  for e in a.errors {
    sb.write_string(csv_field(@cutoff.cell_name(e.col, e.row)))
    sb.write_char(',')
    sb.write_string(csv_field(e.value))
    sb.write_char(',')
    sb.write_string(csv_field(e.kind))
    sb.write_char(',')
    sb.write_string(csv_field(e.formula))
    sb.write_char(',')
    sb.write_string(csv_field(e.source))
    sb.write_char(',')
    sb.write_string(csv_field(e.detail))
    sb.write_char('\n')
  }
  sb.to_string()
}

///|
fn render_summary_json(a : Analysis) -> String {
  let info = a.load
  let issues = issue_count(a)
  let sb = StringBuilder(capacity=768)
  sb.write_string("{\n")
  sb.write_string("  \"tool\": \"shine-gengar/xlsx-check\",\n")
  sb.write_string(
    "  \"cutoff_version\": \"\{json_escape(a.cutoff_version)}\",\n",
  )
  sb.write_string("  \"file\": \"\{json_escape(a.file)}\",\n")
  sb.write_string("  \"sheet\": \"\{json_escape(info.sheet)}\",\n")
  sb.write_string("  \"sheet_count\": \{info.sheet_names.length()},\n")
  sb.write_string("  \"cols\": \{info.cols},\n")
  sb.write_string("  \"rows\": \{info.rows},\n")
  sb.write_string("  \"cells_loaded\": \{info.cells.length()},\n")
  sb.write_string("  \"formulas\": \{info.formulas},\n")
  sb.write_string("  \"literals\": \{info.literals},\n")
  let mut names_loaded = 0
  let mut names_skipped = 0
  for n in info.names {
    if n.status == "已载入" {
      names_loaded = names_loaded + 1
    } else {
      names_skipped = names_skipped + 1
    }
  }
  sb.write_string("  \"names_loaded\": \{names_loaded},\n")
  sb.write_string("  \"names_skipped\": \{names_skipped},\n")
  sb.write_string(
    "  \"full\": {\"visited\": \{a.full.visited}, \"recomputed\": \{a.full.recomputed}, \"skipped\": \{a.full.skipped}, \"changed\": \{a.full.changed}, \"cycles\": \{a.full.cycles}},\n",
  )
  sb.write_string("  \"lint_findings\": \{a.lint.length()},\n")
  sb.write_string("  \"parse_errors\": \{a.parse_errors},\n")
  sb.write_string("  \"error_cells\": \{a.errors.length()},\n")
  sb.write_string("  \"unsupported_count\": \{info.unsupported.length()},\n")
  sb.write_string("  \"unsupported\": [")
  for i in 0..<info.unsupported.length() {
    if i > 0 {
      sb.write_string(", ")
    }
    sb.write_string("\"\{json_escape(info.unsupported[i])}\"")
  }
  sb.write_string("],\n")
  sb.write_string("  \"edit\": ")
  match a.edit {
    Some(e) =>
      sb.write_string(
        "{\"count\": \{e.count}, \"visited\": \{e.visited}, \"recomputed\": \{e.recomputed}, \"skipped\": \{e.skipped}, \"changed\": \{e.changed}, \"cycles\": \{e.cycles}, \"parse_error\": \"\{json_escape(e.parse_msg)}\", \"trace_rows\": \{e.trace.rows}, \"trace_truncated\": \{e.trace.truncated}}",
      )
    None => sb.write_string("null")
  }
  sb.write_string(",\n")
  sb.write_string("  \"trace\": ")
  let trace_opt : TraceInfo? = match a.edit {
    Some(e) => Some(e.trace)
    None => a.full_trace
  }
  match trace_opt {
    Some(t) =>
      sb.write_string("{\"rows\": \{t.rows}, \"truncated\": \{t.truncated}}")
    None => sb.write_string("null")
  }
  sb.write_string(",\n")
  sb.write_string("  \"slices\": [")
  for i in 0..<a.slices.length() {
    if i > 0 {
      sb.write_string(", ")
    }
    let s = a.slices[i]
    sb.write_string(
      "{\"cell\": \"\{json_escape(@cutoff.cell_name(s.col, s.row))}\", \"cells\": \{s.count}}",
    )
  }
  sb.write_string("],\n")
  sb.write_string("  \"issues\": \{issues},\n")
  let status = if issues == 0 { "pass" } else { "fail" }
  sb.write_string("  \"status\": \"\{status}\"\n")
  sb.write_string("}\n")
  sb.to_string()
}

///|
pub fn usage_text() -> String {
  let text =
    #|用法：moon run --target js . -- <模板.xlsx> [选项]
    #|
    #|选项：
    #|  --sheet <名称>     选择要报告的工作表（不指定时用活动工作表；跨表引用始终会求值）
    #|  --all-sheets       检查整个工作簿的所有工作表（合并报告；不能与 --edit/--slice/--trace 同用）
    #|  --edit A1=41       改当前表一格做一次增量重算，可写公式：--edit B1==A1*2（可多次）
    #|  --slice D1         导出当前表 D1 的依赖闭包（cell,text CSV，可多次；可跨表）
    #|  --trace            在报告中展开逐格 trace（有 --edit 时总会在 --out 写 trace.csv）
    #|  --out <目录>       写出 report.md、cells.csv、lint.csv、errors.csv、summary.json、
    #|                     trace.csv（有编辑/trace 时）与 slice_<CELL>.csv
    #|  --lint-mode MODE   lint 填充模式：block（默认，要求上方有 >=2 行同形）或 pair（旧相邻行严格模式）
    #|  --ignore RULE      忽略某条 lint 规则（fill-break / off-sheet / name-shadow / name-unused，可重复/逗号分隔）
    #|  --soft             体检发现问题时也以 0 退出（默认：有问题 1，用法/读取失败 2）
    #|  -h, --help         显示本帮助
    #|
    #|说明：
    #|  - 通过 mbtexcel 读取 xlsx，再交给 Cutoff 重算；所有工作表放在一张虚拟表上，
    #|    Sheet2!A1、'My Sheet'!B2:C3 与跨表命名区间会真正求值；公式中的 $ 绝对引用与
    #|    大小写坐标会归一化为 Cutoff 写法，原始公式保留在报告与 cells.csv 中；lint 的
    #|    填充模式按原始公式校正。
    #|  - 不加 --all-sheets 时只报告一个工作表（默认活动工作表），其它表作为跨表依赖载入；
    #|    --all-sheets 汇总所有工作表，CSV 多一列 sheet，不支持 --edit/--slice/--trace。
    #|  - 数组公式/数据表仍不展开；未实现函数按 #NAME?；跨表环与跨表溯源会标出 Sheet!A1。
    #|  - lint（静态体检）与公式错误值都算问题；默认退出码 1。
  text
}

///|
/// Workbook-level summary of every worksheet (used by `--all-sheets`).
fn write_sheet_summary_object(sb : StringBuilder, a : Analysis) -> Unit {
  let info = a.load
  let issues = issue_count(a)
  sb.write_string("{\"sheet\": \"\{json_escape(info.sheet)}\", \"status\": \"")
  sb.write_string(if issues == 0 { "pass" } else { "fail" })
  sb.write_string("\", \"issues\": \{issues}, ")
  sb.write_string("\"cols\": \{info.cols}, \"rows\": \{info.rows}, ")
  sb.write_string("\"cells_loaded\": \{info.cells.length()}, ")
  sb.write_string(
    "\"formulas\": \{info.formulas}, \"literals\": \{info.literals}, ",
  )
  sb.write_string("\"lint_findings\": \{a.lint.length()}, ")
  sb.write_string("\"parse_errors\": \{a.parse_errors}, ")
  sb.write_string("\"error_cells\": \{a.errors.length()}, ")
  sb.write_string("\"unsupported_count\": \{info.unsupported.length()}}")
}

///|
fn render_workbook_report(
  analyses : Array[Analysis],
  written : Array[String],
  opts : Options,
) -> String {
  let sb = StringBuilder(capacity=8192)
  let n = analyses.length()
  sb.write_string("# xlsx 模板体检报告（全部 \{n} 个工作表）\n\n")
  let mut total_issues = 0
  let mut total_lint = 0
  let mut total_errors = 0
  let mut total_parse = 0
  let mut total_unsupported = 0
  let mut file = ""
  let mut version = ""
  for a in analyses {
    let issues = issue_count(a)
    total_issues = total_issues + issues
    total_lint = total_lint + a.lint.length()
    total_errors = total_errors + a.errors.length()
    total_parse = total_parse + a.parse_errors
    total_unsupported = total_unsupported + a.load.unsupported.length()
    file = a.file
    version = a.cutoff_version
  }
  sb.write_string("- 文件：`\{md_cell(file)}`\n")
  sb.write_string(
    "- 模式：全部工作表（--all-sheets）；工作簿共 \{n} 个工作表\n",
  )
  sb.write_string("- 引擎：Cutoff \{version}\n")
  sb.write_string("- 结论：")
  if total_issues == 0 {
    sb.write_string(
      "**通过**（所有工作表未发现 lint / 公式错误 / 不支持特性）\n",
    )
  } else {
    sb.write_string(
      "**发现问题**（\{total_issues} 项：lint \{total_lint}，错误/解析 \{total_errors}，解析错误 \{total_parse}，不支持特性 \{total_unsupported}）\n",
    )
  }
  if total_issues > 0 && opts.soft {
    sb.write_string("（已指定 `--soft`，仍以 0 退出）\n")
  }
  sb.write_string(
    "- 退出码：用法/读取失败为 2；体检有问题为 1（可用 `--soft` 改为 0）；否则 0\n",
  )
  sb.write_string("\n## 工作表汇总\n\n")
  sb.write_string(
    "| 工作表 | 状态 | 问题 | lint | 错误 | 解析错误 | 不支持 | 尺寸 | 已载入 |\n| --- | --- | ---: | ---: | ---: | ---: | ---: | --- | ---: |\n",
  )
  for a in analyses {
    let info = a.load
    let issues = issue_count(a)
    sb.write_string("| \{md_cell(info.sheet)} | ")
    sb.write_string(if issues == 0 { "通过" } else { "发现问题" })
    sb.write_string(
      " | \{issues} | \{a.lint.length()} | \{a.errors.length()} | \{a.parse_errors} | \{info.unsupported.length()} | \{info.cols}×\{info.rows} | \{info.cells.length()} |\n",
    )
  }
  if written.length() > 0 {
    sb.write_string("\n## 写出文件\n\n")
    for f in written {
      sb.write_string("- `\{f}`\n")
    }
  }
  let sheet_opts = Options::{
    edits: [],
    slices: [],
    want_trace: false,
    out_dir: None,
    soft: opts.soft,
  }
  for a in analyses {
    sb.write_string("\n\n---\n\n## 工作表：\{md_cell(a.load.sheet)}\n\n")
    let body = render_report(a, sheet_opts, [])
    match body.find("\n\n") {
      Some(pos) => sb.write_string(body[pos + 2:].to_owned())
      None => sb.write_string(body)
    }
  }
  sb.to_string()
}

///|
fn render_workbook_cells_csv(analyses : Array[Analysis]) -> String {
  let sb = StringBuilder(capacity=512)
  sb.write_string(
    "sheet,cell,kind,original,cutoff_text,value,error_kind,error_source,xlsx_display\n",
  )
  for a in analyses {
    let sheet = csv_field(a.load.sheet)
    for c in a.cells {
      sb.write_string(sheet)
      sb.write_char(',')
      sb.write_string(csv_field(@cutoff.cell_name(c.col, c.row)))
      sb.write_char(',')
      sb.write_string(csv_field(c.kind))
      sb.write_char(',')
      sb.write_string(csv_field(c.original))
      sb.write_char(',')
      sb.write_string(csv_field(c.text))
      sb.write_char(',')
      sb.write_string(csv_field(c.value))
      sb.write_char(',')
      sb.write_string(csv_field(c.error_kind))
      sb.write_char(',')
      sb.write_string(csv_field(c.error_source))
      sb.write_char(',')
      sb.write_string(csv_field(c.display))
      sb.write_char('\n')
    }
  }
  sb.to_string()
}

///|
fn render_workbook_lint_csv(analyses : Array[Analysis]) -> String {
  let sb = StringBuilder(capacity=256)
  sb.write_string("sheet,cell,message,rule\n")
  for a in analyses {
    let sheet = csv_field(a.load.sheet)
    for f in a.lint {
      sb.write_string(sheet)
      sb.write_char(',')
      sb.write_string(csv_field(@cutoff.cell_name(f.col, f.row)))
      sb.write_char(',')
      sb.write_string(csv_field(f.msg))
      sb.write_char(',')
      sb.write_string(csv_field(f.rule))
      sb.write_char('\n')
    }
  }
  sb.to_string()
}

///|
fn render_workbook_errors_csv(analyses : Array[Analysis]) -> String {
  let sb = StringBuilder(capacity=256)
  sb.write_string("sheet,cell,value,kind,formula,source,detail\n")
  for a in analyses {
    let sheet = csv_field(a.load.sheet)
    for e in a.errors {
      sb.write_string(sheet)
      sb.write_char(',')
      sb.write_string(csv_field(@cutoff.cell_name(e.col, e.row)))
      sb.write_char(',')
      sb.write_string(csv_field(e.value))
      sb.write_char(',')
      sb.write_string(csv_field(e.kind))
      sb.write_char(',')
      sb.write_string(csv_field(e.formula))
      sb.write_char(',')
      sb.write_string(csv_field(e.source))
      sb.write_char(',')
      sb.write_string(csv_field(e.detail))
      sb.write_char('\n')
    }
  }
  sb.to_string()
}

///|
fn render_workbook_summary_json(
  analyses : Array[Analysis],
  all_names : Array[LoadedName],
  file : String,
) -> String {
  let sb = StringBuilder(capacity=2048)
  let n = analyses.length()
  let mut total_issues = 0
  let mut total_lint = 0
  let mut total_parse = 0
  let mut total_errors = 0
  let mut total_unsupported = 0
  let mut total_cells = 0
  let mut total_formulas = 0
  let mut total_literals = 0
  let mut max_cols = 0
  let mut max_rows = 0
  let mut version = ""
  for a in analyses {
    total_issues = total_issues + issue_count(a)
    total_lint = total_lint + a.lint.length()
    total_parse = total_parse + a.parse_errors
    total_errors = total_errors + a.errors.length()
    total_unsupported = total_unsupported + a.load.unsupported.length()
    total_cells = total_cells + a.load.cells.length()
    total_formulas = total_formulas + a.load.formulas
    total_literals = total_literals + a.load.literals
    if a.load.cols > max_cols {
      max_cols = a.load.cols
    }
    if a.load.rows > max_rows {
      max_rows = a.load.rows
    }
    version = a.cutoff_version
  }
  let mut names_loaded = 0
  let mut names_skipped = 0
  for nm in all_names {
    if nm.status == "已载入" {
      names_loaded = names_loaded + 1
    } else {
      names_skipped = names_skipped + 1
    }
  }
  sb.write_string("{\n")
  sb.write_string("  \"tool\": \"shine-gengar/xlsx-check\",\n")
  sb.write_string("  \"mode\": \"all-sheets\",\n")
  sb.write_string("  \"cutoff_version\": \"\{json_escape(version)}\",\n")
  sb.write_string("  \"file\": \"\{json_escape(file)}\",\n")
  sb.write_string("  \"sheet\": \"全部 \{n} 个工作表\",\n")
  sb.write_string("  \"sheet_count\": \{n},\n")
  sb.write_string("  \"cols\": \{max_cols},\n")
  sb.write_string("  \"rows\": \{max_rows},\n")
  sb.write_string("  \"cells_loaded\": \{total_cells},\n")
  sb.write_string("  \"formulas\": \{total_formulas},\n")
  sb.write_string("  \"literals\": \{total_literals},\n")
  sb.write_string("  \"names_loaded\": \{names_loaded},\n")
  sb.write_string("  \"names_skipped\": \{names_skipped},\n")
  if n > 0 {
    let full = analyses[0].full
    sb.write_string(
      "  \"full\": {\"visited\": \{full.visited}, \"recomputed\": \{full.recomputed}, \"skipped\": \{full.skipped}, \"changed\": \{full.changed}, \"cycles\": \{full.cycles}},\n",
    )
  } else {
    sb.write_string(
      "  \"full\": {\"visited\": 0, \"recomputed\": 0, \"skipped\": 0, \"changed\": 0, \"cycles\": 0},\n",
    )
  }
  sb.write_string("  \"lint_findings\": \{total_lint},\n")
  sb.write_string("  \"parse_errors\": \{total_parse},\n")
  sb.write_string("  \"error_cells\": \{total_errors},\n")
  sb.write_string("  \"unsupported_count\": \{total_unsupported},\n")
  sb.write_string("  \"unsupported\": [],\n")
  sb.write_string("  \"edit\": null,\n")
  sb.write_string("  \"trace\": null,\n")
  sb.write_string("  \"slices\": [],\n")
  sb.write_string("  \"issues\": \{total_issues},\n")
  let status_text = if total_issues == 0 { "pass" } else { "fail" }
  sb.write_string("  \"status\": \"" + status_text + "\",\n")
  sb.write_string("  \"sheets\": [")
  for i in 0..<analyses.length() {
    if i > 0 {
      sb.write_string(", ")
    }
    write_sheet_summary_object(sb, analyses[i])
  }
  sb.write_string("]\n}\n")
  sb.to_string()
}
