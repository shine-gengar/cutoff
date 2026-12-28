// A command-line consumer of the engine. No page, no JSON: the same calls the
// console makes, printing the same report.
//
//     moon run cmd/cutoff -- A1=40 B1==A1*2 C1==B1+1
//     moon run cmd/cutoff -- A1=40 B1==A1*2 --edit A1=41
//     moon run cmd/cutoff -- A1=10 B1=20 --name 预算=A1:B1 C1==SUM(预算)
//     moon run cmd/cutoff -- A1=40 B1==A1*2 --edit A1=41 --trace
//
// Every argument is `NAME=TEXT`; the first `=` splits the address from the cell
// text, so `B1==A1*2` means B1 holds the formula `=A1*2`. `--name NAME=A1[:B2]`
// defines a named range before the cells are installed, and `--names` lists what
// was defined. `--trace` prints the sweep's per-cell report after the edit (or
// the full recompute when there is no edit).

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
/// `A1` or `A1:B2` on the right of `--name=`. The left side is a name, not an
/// address, so it cannot go through `parse_cell_name`.
fn parse_rect(text : String) -> (Int32, Int32, Int32, Int32)? {
  match text.find(":") {
    None =>
      match @engine.parse_cell_name(text) {
        Some(p) => Some((p.0, p.1, p.0, p.1))
        None => None
      }
    Some(at) => {
      let a = text[:at].to_owned()
      let b = text[at + 1:].to_owned()
      match (@engine.parse_cell_name(a), @engine.parse_cell_name(b)) {
        (Some(p), Some(q)) => Some((p.0, p.1, q.0, q.1))
        _ => None
      }
    }
  }
}

///|
/// Defines one name from `NAME=A1[:B2]` and says why it did not land. Shared by
/// the two spellings `--name 预算=A1:B2` and `--name=预算=A1:B2`.
fn define_name_arg(sheet : @engine.Sheet, spec : String) -> Bool {
  match spec.find("=") {
    None => {
      println("--name expects NAME=A1[:B2], got \{spec}")
      false
    }
    Some(eq) => {
      let name = spec[:eq].to_owned()
      let rect_text = spec[eq + 1:].to_owned()
      match parse_rect(rect_text) {
        None => {
          println("--name: \{rect_text} is not a cell or a rectangle")
          false
        }
        Some(rect) => {
          let failure = try {
            ignore(
              @engine.set_name(sheet, name, rect.0, rect.1, rect.2, rect.3),
            )
            None
          } catch {
            e => Some(e)
          }
          match failure {
            Some(e) => {
              println("--name refused: \{@engine.name_error_msg(e)}")
              false
            }
            None => true
          }
        }
      }
    }
  }
}

///|
fn push_ignore_rules(spec : String, out : Array[String]) -> Unit {
  for part in spec.split(",") {
    let rule = "\{part.trim()}"
    if rule.length() > 0 {
      out.push(rule)
    }
  }
}

///|
fn known_lint_rule(rule : String) -> Bool {
  rule == "fill-break" ||
  rule == "off-sheet" ||
  rule == "name-shadow" ||
  rule == "name-unused"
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
  let mut want_names = false
  let mut want_trace = false
  let mut want_html = false
  let mut want_name_arg = false
  let mut named = 0
  let mut i = 0
  let mut seen_edit_flag = false
  let mut want_csv = false
  let mut want_full = false
  let mut no_header = false
  let mut lint_mode_text = "block"
  let mut want_lint_mode_arg = false
  let mut want_ignore_arg = false
  let ignored_rules : Array[String] = []
  while i < args.length() {
    let arg = args[i]
    if arg == "--edit" {
      seen_edit_flag = true
    } else if arg == "--name" {
      want_name_arg = true
    } else if arg.has_prefix("--name=") {
      // The joined form: `--name=预算=A1:B2`, which is what a shell history
      // suggests once `--name` and its value have been typed together.
      if define_name_arg(sheet, arg[7:].to_owned()) {
        named = named + 1
      }
    } else if arg == "--names" {
      want_names = true
    } else if want_name_arg {
      // The name is defined before the cells are installed, so `=SUM(预算)` in
      // a later argument resolves on the first parse.
      want_name_arg = false
      if define_name_arg(sheet, arg) {
        named = named + 1
      }
    } else if arg == "--csv" {
      want_csv = true
    } else if arg == "--full" {
      want_full = true
    } else if arg == "--no-header" {
      no_header = true
    } else if arg == "--lint-mode" {
      want_lint_mode_arg = true
    } else if arg.has_prefix("--lint-mode=") {
      lint_mode_text = arg[12:].to_owned()
    } else if want_lint_mode_arg {
      want_lint_mode_arg = false
      lint_mode_text = arg
    } else if arg == "--ignore" {
      want_ignore_arg = true
    } else if arg.has_prefix("--ignore=") {
      push_ignore_rules(arg[9:].to_owned(), ignored_rules)
    } else if want_ignore_arg {
      want_ignore_arg = false
      push_ignore_rules(arg, ignored_rules)
    } else if arg == "--slice" {
      want_slice = true
    } else if arg == "--lint" {
      want_lint = true
    } else if arg == "--trace" {
      want_trace = true
    } else if arg == "--html" {
      want_html = true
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
  let lint_mode = if lint_mode_text == "block" {
    @engine.LintBlock
  } else if lint_mode_text == "pair" {
    @engine.LintPair
  } else {
    println("--lint-mode expects block or pair, got \{lint_mode_text}")
    return
  }
  for rule in ignored_rules {
    if !known_lint_rule(rule) {
      println(
        "--ignore: unknown lint rule \{rule} (expected fill-break, off-sheet, name-shadow, name-unused)",
      )
      return
    }
  }
  if cells.is_empty() && named == 0 {
    println(
      "usage: moon run cmd/cutoff -- A1=40 B1==A1*2 [--edit A1=41] [--trace] [--html] [--slice B1] [--csv] [--full] [--no-header] [--lint] [--lint-mode=block|pair] [--ignore=RULE] [--name 预算=A1:B2] [--names]",
    )
    return
  }
  let loaded = @engine.load_cells(sheet, cells)
  let full = @engine.recompute_all(sheet)
  let mut shown = full
  println("loaded \{cells.length()} cells (\{loaded} parse error(s))")
  dump(sheet, 12)
  println(report_line("full recompute", full))
  match edit {
    Some(e) => {
      let report = @engine.set_cell(sheet, e.0, e.1, e.2)
      shown = report
      println("")
      println("after \{@engine.cell_name(e.0, e.1)} = \{e.2}")
      dump(sheet, 12)
      println(report_line("incremental", report))
    }
    None => ()
  }
  let csv_opts = @engine.CsvOptions::default().with_header(!no_header)
  if want_trace {
    println("")
    println("trace (cell,why,value,text,changed,stopped_by):")
    println(@engine.trace_csv_with(sheet, shown, csv_opts))
    if @engine.trace_truncated(shown) {
      // The cap is part of the answer: 512 rows out of a larger sweep is a prefix,
      // and a reader who is not told so will count them as the whole thing.
      println(
        "(trace kept \{@engine.trace_rows(shown)} of \{shown.visited} visited cells: TRACE_CAP)",
      )
    }
  }
  if want_html {
    println("")
    println(@engine.trace_html(sheet, shown))
  }
  match slice_at {
    Some(p) => {
      println("")
      println("slice of \{@engine.cell_name(p.0, p.1)} (cell,text):")
      println(@engine.slice_csv_with(sheet, p.0, p.1, csv_opts))
    }
    None => ()
  }
  if want_csv {
    println("")
    println(@engine.csv_from_sheet_with(sheet, csv_opts.with_full(want_full)))
  }
  if want_names {
    let names = @engine.names_of(sheet)
    println("")
    println("names: \{names.length()}")
    for n in names {
      println("  " + n.label())
    }
  }
  if want_lint {
    let findings = @engine.lint_sheet_with_mode(sheet, lint_mode)
    let kept : Array[@engine.LintFinding] = []
    for f in findings {
      if !ignored_rules.contains(f.rule) {
        kept.push(f)
      }
    }
    println("")
    println("lint: \{kept.length()} finding(s)")
    for f in kept {
      println("  \{@engine.cell_name(f.col, f.row)}  [\{f.rule}]  \{f.msg}")
    }
  }
}
