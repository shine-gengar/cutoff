// A command-line consumer of the engine. No page, no JSON: the same calls the
// console makes, printing the same report.
//
//     moon run cmd/cutoff -- A1=40 B1==A1*2 C1==B1+1
//     moon run cmd/cutoff -- A1=40 B1==A1*2 --edit A1=41
//
// Every argument is `NAME=TEXT`; the first `=` splits the address from the cell
// text, so `B1==A1*2` means B1 holds the formula `=A1*2`.

///|
fn pad(s : String, width : Int32) -> String {
  let sb = StringBuilder()
  sb.write_string(s)
  let mut i = s.length()
  while i < width {
    sb.write_char(' ')
    i = i + 1
  }
  sb.to_string()
}

///|
fn dump(sheet : @engine.Sheet, cols : Int32) -> Unit {
  for r in 0..<sheet.rows {
    let line = StringBuilder()
    for c in 0..<cols {
      line.write_string(pad(@engine.to_text(@engine.value_at(sheet, c, r)), 12))
    }
    let text = line.to_string().trim().to_owned()
    if !text.is_empty() {
      println(text)
    }
  }
}

///|
fn report_line(label : String, report : @engine.RecalcReport) -> String {
  "\{pad(label, 16)}visited=\{report.visited}  recomputed=\{report.recomputed}  skipped=\{report.skipped}  changed=\{report.changed}"
}

///|
fn main {
  let args = @env.args()[1:]
  let sheet = @engine.new_sheet(12, 14)
  let cells : Array[(Int32, Int32, String)] = []
  let mut edit : (Int32, Int32, String)? = None
  let mut slice_at : (Int32, Int32)? = None
  let mut want_slice = false
  let mut want_lint = false
  let mut i = 0
  let mut seen_edit_flag = false
  while i < args.length() {
    let arg = args[i]
    if arg == "--edit" {
      seen_edit_flag = true
    } else if arg == "--slice" {
      want_slice = true
    } else if arg == "--lint" {
      want_lint = true
    } else if arg.contains("=") {
      let eq = arg.find("=").unwrap_or(0)
      let name = arg[:eq].to_owned()
      let text = arg[eq + 1:].to_owned()
      match @engine.parse_cell_name(name) {
        Some(pos) =>
          if seen_edit_flag {
            edit = Some((pos.0, pos.1, text))
          } else {
            cells.push((pos.0, pos.1, text))
          }
        None => ()
      }
      // `--slice A1` takes the address as the next argument; anything else here
      // is the script path `moon run` passes through, which is ignored.
    } else if want_slice {
      match @engine.parse_cell_name(arg) {
        Some(pos) => slice_at = Some(pos)
        None => ()
      }
      want_slice = false
    }
    i = i + 1
  }
  if cells.is_empty() {
    println(
      "usage: moon run cmd/cutoff -- A1=40 B1==A1*2 [--edit A1=41] [--slice B1] [--lint]",
    )
    return
  }
  let loaded = @engine.load_cells(sheet, cells)
  let full = @engine.recompute_all(sheet)
  println("loaded \{cells.length()} cells (\{loaded} parse error(s))")
  dump(sheet, 12)
  println(report_line("full recompute", full))
  match edit {
    Some(e) => {
      let report = @engine.set_cell(sheet, e.0, e.1, e.2)
      println("")
      println("after \{@engine.cell_name(e.0, e.1)} = \{e.2}")
      dump(sheet, 12)
      println(report_line("incremental", report))
    }
    None => ()
  }
  match slice_at {
    Some(p) => {
      println("")
      println("slice of \{@engine.cell_name(p.0, p.1)} (cell,text):")
      println(@engine.slice_csv(sheet, p.0, p.1))
    }
    None => ()
  }
  if want_lint {
    let findings = @engine.lint_sheet(sheet)
    println("")
    println("lint: \{findings.length()} finding(s)")
    for f in findings {
      println("  \{@engine.cell_name(f.col, f.row)}  \{f.msg}")
    }
  }
}
