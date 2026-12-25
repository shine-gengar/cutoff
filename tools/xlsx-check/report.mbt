// Markdown report, CSV exports, JSON summary, and output directory writing.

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
        others.push(name)
      }
    }
    sb.write_string("，其它未检查：\{others.join("、")}")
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
    sb.write_string("| 单元格 | 发现 |\n| --- | --- |\n")
    for f in a.lint {
      sb.write_string(
        "| \{@cutoff.cell_name(f.col, f.row)} | \{md_cell(f.msg)} |\n",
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
        sb.write_string("\n```csv\n\{edit.trace.csv}```\n")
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
          sb.write_string("\n\n```csv\n\{t.csv}```\n")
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
        sb.write_string("\n```csv\n\{s.csv}```\n")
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
  let sb = StringBuilder(capacity=64 + a.lint.length() * 48)
  sb.write_string("cell,message\n")
  for f in a.lint {
    sb.write_string(csv_field(@cutoff.cell_name(f.col, f.row)))
    sb.write_char(',')
    sb.write_string(csv_field(f.msg))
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
  sb.write_string("  \"tool\": \"cutoff-xlsx-check\",\n")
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
fn slash_path(s : String) -> String {
  let sb = StringBuilder(capacity=s.length())
  for c in s {
    sb.write_char(if c == '\\' { '/' } else { c })
  }
  sb.to_string()
}

///|
/// The directories that must exist for `dir`, in creation order. Pure path
/// arithmetic: backslashes are normalized to `/`, a Windows drive component
/// such as `D:` is kept as a prefix but not emitted as a directory to create,
/// and Unix absolute paths keep their leading `/`.
fn out_path_steps(dir : String) -> Array[String] {
  let norm = slash_path(dir)
  let parts : Array[String] = norm.split("/").collect().map(p => p.to_owned())
  let steps : Array[String] = []
  let mut built = if norm.has_prefix("/") { "/" } else { "" }
  for part in parts {
    if part.length() == 0 || part == "." {
      continue
    }
    if built.length() == 0 {
      built = part
    } else if built == "/" {
      built = built + part
    } else {
      built = built + "/" + part
    }
    if !built.has_suffix(":") {
      steps.push(built)
    }
  }
  steps
}

///|
/// Creates `dir` and any missing parents. Empty, relative and Windows drive
/// paths all work without relying on a shell.
fn mkdir_p(dir : String) -> Unit raise ToolError {
  if dir.length() == 0 {
    raise Failure("--out 目录不能为空")
  }
  for built in out_path_steps(dir) {
    if !@xfs.path_exists(built) {
      @xfs.create_dir(built) catch {
        e =>
          raise Failure(
            "创建输出目录失败：\{built}（\{@debug.to_string(e)}）",
          )
      }
    } else {
      let is_dir = @xfs.is_dir(built) catch { _ => false }
      if !is_dir {
        raise Failure("输出路径已存在但不是目录：\{built}")
      }
    }
  }
}

///|
fn write_text_file(path : String, content : String) -> Unit raise ToolError {
  @xfs.write_string_to_file(path, content) catch {
    e =>
      raise Failure("写入文件失败：\{path}（\{@debug.to_string(e)}）")
  }
}

///|
fn write_outputs(
  a : Analysis,
  opts : Options,
  out_dir : String,
) -> Array[String] raise ToolError {
  mkdir_p(out_dir)
  let files : Array[String] = [
    "report.md", "cells.csv", "lint.csv", "errors.csv", "summary.json",
  ]
  let trace_opt : TraceInfo? = match a.edit {
    Some(e) => Some(e.trace)
    None => a.full_trace
  }
  if trace_opt is Some(_) {
    files.push("trace.csv")
  }
  for s in a.slices {
    files.push("slice_\{@cutoff.cell_name(s.col, s.row)}.csv")
  }
  write_text_file(out_dir + "/cells.csv", render_cells_csv(a))
  write_text_file(out_dir + "/lint.csv", render_lint_csv(a))
  write_text_file(out_dir + "/errors.csv", render_errors_csv(a))
  write_text_file(out_dir + "/summary.json", render_summary_json(a))
  match trace_opt {
    Some(t) => write_text_file(out_dir + "/trace.csv", t.csv)
    None => ()
  }
  for s in a.slices {
    write_text_file(
      out_dir + "/slice_\{@cutoff.cell_name(s.col, s.row)}.csv",
      s.csv,
    )
  }
  write_text_file(out_dir + "/report.md", render_report(a, opts, files))
  files
}

///|
fn usage_text() -> String {
  let text =
    #|用法：moon run --target js . -- <模板.xlsx> [选项]
    #|
    #|选项：
    #|  --sheet <名称>     选择工作表（不指定时用活动工作表）
    #|  --edit A1=41       改一格做一次增量重算，可写公式：--edit B1==A1*2（可多次）
    #|  --slice D1         导出 D1 的依赖闭包（cell,text CSV，可多次）
    #|  --trace            在报告中展开逐格 trace（有 --edit 时总会在 --out 写 trace.csv）
    #|  --out <目录>       写出 report.md、cells.csv、lint.csv、errors.csv、summary.json、
    #|                     trace.csv（有编辑/trace 时）与 slice_<CELL>.csv
    #|  --soft             体检发现问题时也以 0 退出（默认：有问题 1，用法/读取失败 2）
    #|  -h, --help         显示本帮助
    #|
    #|说明：
    #|  - 通过 mbtexcel 读取 xlsx，再交给 Cutoff 重算；公式中的 $ 绝对引用与大小写坐标会
    #|    归一化为 Cutoff 写法，原始公式保留在报告与 cells.csv 中；lint 的填充模式按原始
    #|    公式校正。
    #|  - 一次检查一个工作表；其它工作表、xlsx 公式中的跨表引用、数组公式等不会展开。
    #|  - lint（静态体检）与公式错误值都算问题；默认退出码 1。
  text
}
