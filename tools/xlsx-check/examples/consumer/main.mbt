///|
fn main {
  // On the js backend @env.args() starts with the script path
  // (moonrun .../consumer.js); skip it like tools/xlsx-check's CLI does.
  let all = @env.args()
  let start = if all.length() >= 2 &&
    (
      all[1].has_suffix(".js") ||
      all[1].has_suffix(".mjs") ||
      all[1].has_suffix(".exe")
    ) {
    2
  } else {
    1
  }
  let args = all[start:]
  let path = if args.length() > 0 {
    args[0]
  } else {
    println("用法：moon run --target js . -- <模板.xlsx>")
    @env.exit(2)
  }
  let bytes = @xfs.read_file(path) catch {
    _ => {
      println("xlsx-check example: cannot read \{path}")
      @env.exit(2)
    }
  }
  let opts = @xlsxcheck.CheckOptions::{
    sheet: None,
    all_sheets: false,
    edits: ["A1=150"],
    slices: ["D1"],
    want_trace: true,
    has_out: false,
    soft: false,
  }
  let result = @xlsxcheck.check_bytes(bytes, path, opts) catch {
    @xlsxcheck.Failure(msg) => {
      println("xlsx-check example failed: \{msg}")
      @env.exit(2)
    }
  }
  println(result.report)
  if result.issues > 0 && !opts.soft {
    @env.exit(1)
  }
}
