// CLI entry point for the xlsx template check tool.

///|
priv struct CliOptions {
  input : String
  sheet : String?
  all_sheets : Bool
  edits : Array[String]
  slices : Array[String]
  want_trace : Bool
  out_dir : String?
  soft : Bool
  help : Bool
}

///|
fn looks_like_script_arg(arg : String) -> Bool {
  arg.has_suffix(".js") || arg.has_suffix(".mjs") || arg.has_suffix(".exe")
}

///|
fn parse_options(args : ArrayView[String]) -> CliOptions raise @core.ToolError {
  let edits : Array[String] = []
  let slices : Array[String] = []
  let mut input = ""
  let mut sheet : String? = None
  let mut all_sheets = false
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
    } else if arg == "--all-sheets" {
      all_sheets = true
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
        edits.push(args[i])
      }
    } else if arg.has_prefix("--edit=") {
      edits.push(arg[7:].to_owned())
    } else if arg == "--slice" {
      if i + 1 >= args.length() {
        bad = "--slice 需要一个单元格坐标"
      } else {
        i = i + 1
        slices.push(args[i])
      }
    } else if arg.has_prefix("--slice=") {
      slices.push(arg[8:].to_owned())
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
    raise @core.ToolError::Failure(bad)
  }
  if !help && input.length() == 0 {
    raise @core.ToolError::Failure(
      "缺少 xlsx 文件。\n" + @core.usage_text(),
    )
  }
  CliOptions::{
    input,
    sheet,
    all_sheets,
    edits,
    slices,
    want_trace,
    out_dir,
    soft,
    help,
  }
}

///|
fn run() -> Int32 {
  let all = @env.args()
  let start = if all.length() >= 2 && looks_like_script_arg(all[1]) {
    2
  } else {
    1
  }
  let opts = parse_options(all[start:]) catch {
    @core.ToolError::Failure(msg) => {
      println("xlsx-check: \{msg}")
      return 2
    }
  }
  if opts.help {
    println(@core.usage_text())
    return 0
  }
  let bytes = @xfs.read_file(opts.input) catch {
    e => {
      println(
        "xlsx-check: 读取文件失败：\{opts.input}（\{@debug.to_string(e)}）",
      )
      return 2
    }
  }
  let mut core_opts = @core.CheckOptions::default()
  if opts.sheet is Some(name) {
    core_opts = core_opts.with_sheet(name)
  }
  if opts.all_sheets {
    core_opts = core_opts.with_all_sheets()
  }
  core_opts = core_opts.with_edits(opts.edits).with_slices(opts.slices)
  if opts.want_trace {
    core_opts = core_opts.with_trace()
  }
  if opts.out_dir is Some(_) {
    core_opts = core_opts.with_out()
  }
  if opts.soft {
    core_opts = core_opts.with_soft()
  }
  let result = @core.check_bytes(bytes, opts.input, core_opts) catch {
    @core.ToolError::Failure(msg) => {
      println("xlsx-check: \{msg}")
      return 2
    }
  }
  match opts.out_dir {
    Some(dir) =>
      match write_result_files(dir, result.files) {
        Some(err) => {
          println("xlsx-check: \{err}")
          return 2
        }
        None => ()
      }
    None => ()
  }
  println(result.report)
  if result.issues > 0 && !opts.soft {
    1
  } else {
    0
  }
}

///|
fn main {
  @env.exit(run())
}
