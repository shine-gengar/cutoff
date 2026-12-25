// CLI entry point for the xlsx template check tool.

///|
fn parse_cell_arg(text : String) -> (Int32, Int32)? {
  let trimmed = owned_trim(text)
  let normalized = normalize_excel_formula("=\{trimmed}")
  let body = if normalized.has_prefix("=") {
    normalized[1:].to_owned()
  } else {
    normalized
  }
  @cutoff.parse_cell_name(body)
}

///|
fn parse_edit_arg(spec : String) -> Edit raise ToolError {
  match spec.find("=") {
    None =>
      raise Failure(
        "--edit 需要 CELL=TEXT，例如 --edit A1=41 或 --edit B1==A1*2",
      )
    Some(eq) => {
      let cell_text = owned_trim(spec[:eq].to_owned())
      let raw = spec[eq + 1:].to_owned()
      match parse_cell_arg(cell_text) {
        None => raise Failure("--edit 的单元格坐标无效：\{cell_text}")
        Some(pos) => {
          let text = if raw.has_prefix("=") {
            normalize_excel_formula(raw)
          } else {
            raw
          }
          Edit::{ col: pos.0, row: pos.1, raw, text, }
        }
      }
    }
  }
}

///|
fn looks_like_script_arg(arg : String) -> Bool {
  arg.has_suffix(".js") || arg.has_suffix(".mjs") || arg.has_suffix(".exe")
}

///|
fn parse_options(args : ArrayView[String]) -> Options raise ToolError {
  let edits : Array[Edit] = []
  let slices : Array[(Int32, Int32)] = []
  let mut input = ""
  let mut sheet : String? = None
  let mut want_trace = false
  let mut out_dir : String? = None
  let mut soft = false
  let mut help = false
  let mut i = 0
  let mut bad = ""
  while i < args.length() && bad.length() == 0 {
    let arg = args[i]
    if arg == "--help" || arg == "-h" {
      help = true
    } else if arg == "--trace" {
      want_trace = true
    } else if arg == "--soft" {
      soft = true
    } else if arg == "--sheet" {
      if i + 1 >= args.length() {
        bad = "--sheet 需要一个工作表名"
      } else {
        i = i + 1
        sheet = Some(args[i])
      }
    } else if arg.has_prefix("--sheet=") {
      sheet = Some(arg[8:].to_owned())
    } else if arg == "--edit" {
      if i + 1 >= args.length() {
        bad = "--edit 需要 CELL=TEXT"
      } else {
        i = i + 1
        edits.push(parse_edit_arg(args[i]))
      }
    } else if arg.has_prefix("--edit=") {
      edits.push(parse_edit_arg(arg[7:].to_owned()))
    } else if arg == "--slice" {
      if i + 1 >= args.length() {
        bad = "--slice 需要一个单元格坐标"
      } else {
        i = i + 1
        match parse_cell_arg(args[i]) {
          Some(pos) => slices.push(pos)
          None => bad = "--slice 的单元格坐标无效：\{args[i]}"
        }
      }
    } else if arg.has_prefix("--slice=") {
      let spec = arg[8:].to_owned()
      match parse_cell_arg(spec) {
        Some(pos) => slices.push(pos)
        None => bad = "--slice 的单元格坐标无效：\{spec}"
      }
    } else if arg == "--out" {
      if i + 1 >= args.length() {
        bad = "--out 需要一个目录"
      } else {
        i = i + 1
        out_dir = Some(args[i])
      }
    } else if arg.has_prefix("--out=") {
      out_dir = Some(arg[6:].to_owned())
    } else if arg.has_prefix("-") {
      bad = "未知选项：\{arg}"
    } else if input.length() == 0 {
      input = arg
    } else if looks_like_script_arg(arg) {
      // `moon run` may pass the built script path through argv.
    } else {
      bad = "多余的参数：\{arg}"
    }
    i = i + 1
  }
  if bad.length() > 0 {
    raise Failure(bad)
  }
  if !help && input.length() == 0 {
    raise Failure("缺少 xlsx 文件。\n\{usage_text()}")
  }
  Options::{ input, sheet, edits, slices, want_trace, out_dir, soft, help, }
}

///|
fn run() -> Int32 raise ToolError {
  let all = @env.args()
  let start = if all.length() >= 2 && looks_like_script_arg(all[1]) {
    2
  } else {
    1
  }
  let opts = parse_options(all[start:])
  if opts.help {
    println(usage_text())
    return 0
  }
  let analysis = analyze(opts, opts.input)
  let written : Array[String] = match opts.out_dir {
    Some(dir) => write_outputs(analysis, opts, dir)
    None => []
  }
  println(render_report(analysis, opts, written))
  let issues = issue_count(analysis)
  if issues > 0 && !opts.soft {
    1
  } else {
    0
  }
}

///|
fn main {
  let code = run() catch {
    Failure(msg) => {
      println("xlsx-check: \{msg}")
      2
    }
  }
  @env.exit(code)
}
