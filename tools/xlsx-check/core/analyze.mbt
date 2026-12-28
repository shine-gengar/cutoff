// Running Cutoff on the flattened workbook and reporting one worksheet in its
// own local coordinates: full recompute, Excel-aware lint, error attribution
// (including cross-sheet sources and cycles), slices and optional what-if edit
// with trace.

///|
fn pattern_msg(col : Int32, row : Int32, expected : String) -> String {
  "与上一行不再成模式：把 \{@cutoff.cell_name(col, row - 1)} 往下拖应得 \{expected}"
}

///|
fn col_bases_of(prepared : Prepared) -> Array[Int32] {
  let out : Array[Int32] = Array::make(prepared.blocks.length(), 0)
  for i in 0..<prepared.blocks.length() {
    out[i] = prepared.blocks[i].col_base
  }
  out
}

///|
fn error_source_text(
  prepared : Prepared,
  flat_col : Int32,
  row : Int32,
) -> String {
  match @cutoff.error_source(prepared.sheet, flat_col, row) {
    Some(src) =>
      if src.col == flat_col && src.row == row {
        "本格"
      } else {
        "来自 \{flat_label(prepared, src.col, src.row)}（\{src.steps} 跳）"
      }
    None => ""
  }
}

///|
fn cycle_chain(prepared : Prepared, flat_col : Int32, row : Int32) -> String {
  let ring = @cutoff.cycle_path(prepared.sheet, flat_col, row)
  if ring.length() == 0 {
    return ""
  }
  let sb = StringBuilder()
  for i in 0..<ring.length() {
    if i > 0 {
      sb.write_string(" → ")
    }
    sb.write_string(flat_label(prepared, ring[i].0, ring[i].1))
  }
  sb.to_string()
}

///|
fn make_trace(prepared : Prepared, report : @cutoff.RecalcReport) -> TraceInfo {
  TraceInfo::{
    rows: @cutoff.trace_rows(report),
    truncated: @cutoff.trace_truncated(report),
    csv: remap_trace_csv(prepared, @cutoff.trace_csv(prepared.sheet, report)),
  }
}

///|
fn prepare_parse_probe(load : LoadInfo) -> @cutoff.Sheet {
  let probe = @cutoff.new_sheet(1, 1)
  for n in load.names {
    if n.status == "已载入" {
      ignore(
        try {
          ignore(@cutoff.set_name(probe, n.name, 0, 0, 0, 0))
          None
        } catch {
          e => Some(e)
        },
      )
    }
  }
  probe
}

///|
fn is_name_start_char(c : Char) -> Bool {
  (c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') || c == '_' || c > '\u{7F}'
}

///|
fn is_name_char2(c : Char) -> Bool {
  is_name_start_char(c) || is_ascii_digit(c)
}

///|
/// The same whole-word, outside-strings name scan the engine uses for lint.
fn formula_mentions_name(text : String, key : String) -> Bool {
  let n = text.length()
  let mut i = 0
  while i < n {
    let c = ch_at(text, i)
    if c == '"' {
      i = i + 1
      while i < n {
        let d = ch_at(text, i)
        i = i + 1
        if d == '"' {
          break
        }
      }
    } else if is_name_start_char(c) {
      let start = i
      while i < n && is_name_char2(ch_at(text, i)) {
        i = i + 1
      }
      if upper_ascii(text[start:i].to_owned()) == key {
        return true
      }
    } else {
      i = i + 1
    }
  }
  false
}

///|
/// Defined names visible in one worksheet: workbook-level names, with
/// sheet-scoped names of the same key taking precedence.
fn visible_names_map(
  all_names : Array[LoadedName],
  block_idx : Int32,
) -> Map[String, LoadedName] {
  let map : Map[String, LoadedName] = Map([])
  for nm in all_names {
    if nm.status == "已载入" {
      match (nm.scope_sheet, nm.target_sheet, nm.rect) {
        (Some(s), Some(_), Some(_)) =>
          if s == block_idx {
            map[upper_ascii(nm.name)] = nm
          }
        (None, Some(_), Some(_)) => {
          let key = upper_ascii(nm.name)
          if !map.contains(key) {
            map[key] = nm
          }
        }
        _ => ()
      }
    }
  }
  map
}

///|
fn rect_numbers(
  prepared : Prepared,
  target_idx : Int32,
  rect : (Int32, Int32, Int32, Int32),
) -> Int32 {
  let (c1, r1, c2, r2) = rect
  let base = prepared.blocks[target_idx].col_base
  let mut n = 0
  let mut r = r1
  while r <= r2 {
    let mut c = c1
    while c <= c2 {
      match @cutoff.value_at(prepared.sheet, base + c, r) {
        @cutoff.VNum(_) => n = n + 1
        _ => ()
      }
      c = c + 1
    }
    r = r + 1
  }
  n
}

///|
fn local_rect_label(rect : (Int32, Int32, Int32, Int32)) -> String {
  let (c1, r1, c2, r2) = rect
  if c1 == c2 && r1 == r2 {
    @cutoff.cell_name(c1, r1)
  } else {
    @cutoff.cell_name(c1, r1) + ":" + @cutoff.cell_name(c2, r2)
  }
}

///|
fn name_used_in_workbook(
  prepared : Prepared,
  key : String,
  scope_sheet : Int32?,
) -> Bool {
  let _ = scope_sheet
  for bi in 0..<prepared.blocks.length() {
    for c in prepared.blocks[bi].info.cells {
      if c.kind != "literal" && formula_mentions_name(c.text, key) {
        return true
      }
    }
  }
  false
}

///|
/// Token-level out-of-sheet check for refs the normalizer cannot grow bounds
/// for (for example `ZZZ1`, past Excel's XFD column). Mirrors the engine lint
/// rule's wording; normal in-bounds refs were already folded into dimensions.
fn oob_ref_message(
  prepared : Prepared,
  block_idx : Int32,
  original : String,
) -> String? {
  let sheet_names = prepared.blocks[block_idx].info.sheet_names
  let n = original.length()
  let mut i = 0
  let mut pending_target : Int32? = None
  while i < n {
    let c = ch_at(original, i)
    if c == '"' {
      i = i + 1
      while i < n {
        let d = ch_at(original, i)
        i = i + 1
        if d == '"' {
          break
        }
      }
    } else if c == '\'' {
      match parse_quoted_sheet_at(original, i) {
        Some(pair) => {
          let (after, name) = pair
          if after < n && ch_at(original, after) == '!' {
            pending_target = sheet_lookup(sheet_names, name)
            i = after + 1
          } else {
            i = i + 1
          }
        }
        None => i = i + 1
      }
    } else if is_ascii_letter(c) || c == '_' || c == '$' {
      let start = i
      let mut j = i
      while j < n && ref_token_char(ch_at(original, j)) {
        j = j + 1
      }
      let token = original[start:j].to_owned()
      if j < n && ch_at(original, j) == '!' {
        pending_target = sheet_lookup(sheet_names, token)
        i = j + 1
      } else if j < n && ch_at(original, j) == '(' {
        pending_target = None
        i = j
      } else {
        let is_error = start > 0 && ch_at(original, start - 1) == '#'
        if !is_error {
          let target = match pending_target {
            Some(t) => t
            None => block_idx
          }
          if !(original[start - 1] == ':' && pending_target is None) {
            match parse_excel_ref_token(token) {
              Some(r) => {
                let b = prepared.blocks[target]
                if r.col >= b.info.cols || r.row >= b.info.rows {
                  return Some("引用了表外的 \{token}")
                }
              }
              None =>
                match @cutoff.parse_cell_name(upper_ascii(token)) {
                  Some(pos) => {
                    let b = prepared.blocks[target]
                    if pos.0 >= b.info.cols || pos.1 >= b.info.rows {
                      return Some("引用了表外的 \{token}")
                    }
                  }
                  None => ()
                }
            }
          }
          pending_target = None
        }
        i = j
      }
    } else {
      i = i + 1
    }
  }
  None
}

///|
fn lint_rule_ignored(lint : LintOptions, rule : String) -> Bool {
  for r in lint.ignored_rules {
    if r == rule {
      return true
    }
  }
  false
}

///|
fn push_lint_row(
  out : Array[LintRow],
  lint : LintOptions,
  col : Int32,
  row : Int32,
  rule : String,
  msg : String,
) -> Unit {
  if out.length() < 200 && !lint_rule_ignored(lint, rule) {
    out.push(LintRow::{ col, row, rule, msg, })
  }
}

///|
/// Excel-aware lint for one worksheet: fill pattern with `$` anchors honoured,
/// out-of-sheet refs, empty named ranges and unused names. Cutoff's built-in
/// lint runs on the flattened sheet, where sheet boundaries and offsets do not
/// exist, so the checker evaluates the same rules in local coordinates.
fn compute_lint(
  prepared : Prepared,
  block_idx : Int32,
  lint : LintOptions,
) -> Array[LintRow] {
  let block = prepared.blocks[block_idx]
  let info = block.info
  let sheet_names = info.sheet_names
  let cols = info.cols
  let col_bases = col_bases_of(prepared)
  let originals : Map[Int32, String] = Map([])
  for c in info.cells {
    if c.kind != "literal" {
      originals[c.row * cols + c.col] = c.original
    }
  }
  let visible = visible_names_map(prepared.all_names, block_idx)
  let block_mode = lint.mode != "pair"
  let out : Array[LintRow] = []
  for c in info.cells {
    if out.length() >= 200 {
      break
    }
    if c.kind == "literal" {
      continue
    }
    let flat_text = flatten_formula(
      c.original,
      block_idx,
      sheet_names,
      col_bases,
      prepared.all_names,
    )
    match @cutoff.parse_formula(flat_text) {
      Err(_) => continue
      Ok(_) => ()
    }
    match oob_ref_message(prepared, block_idx, c.original) {
      Some(msg) => push_lint_row(out, lint, c.col, c.row, "off-sheet", msg)
      None => ()
    }
    if c.row > 0 && out.length() < 200 {
      match originals.get((c.row - 1) * cols + c.col) {
        Some(above) => {
          let expected = shift_formula_excel(above, 0, 1)
          if normalize_excel_formula(expected) !=
            normalize_excel_formula(c.original) {
            let block_above = if !block_mode {
              true
            } else if c.row >= 2 {
              match originals.get((c.row - 2) * cols + c.col) {
                Some(above2) =>
                  normalize_excel_formula(shift_formula_excel(above2, 0, 1)) ==
                  normalize_excel_formula(above)
                None => false
              }
            } else {
              false
            }
            if block_above {
              push_lint_row(
                out,
                lint,
                c.col,
                c.row,
                "fill-break",
                pattern_msg(c.col, c.row, expected),
              )
            }
          }
        }
        None => ()
      }
    }
    for key, nm in visible {
      if out.length() >= 200 {
        break
      }
      if formula_mentions_name(c.text, key) {
        match (nm.target_sheet, nm.rect) {
          (Some(t), Some(rect)) =>
            if rect_numbers(prepared, t, rect) == 0 {
              push_lint_row(
                out,
                lint,
                c.col,
                c.row,
                "name-shadow",
                "名称 \{key}（\{local_rect_label(rect)}）里没有一个数字，用到它只会得到 0",
              )
            }
          _ => ()
        }
      }
    }
  }
  // A name nothing mentions is dead; report it once at its rectangle's top-left
  // on the sheet that rectangle lives on.
  for nm in prepared.all_names {
    if out.length() >= 200 {
      break
    }
    if nm.status == "已载入" {
      match (nm.scope_sheet, nm.target_sheet, nm.rect) {
        (scope, Some(t), Some(rect)) =>
          if t == block_idx && (scope is None || scope == Some(block_idx)) {
            let key = upper_ascii(nm.name)
            if !name_used_in_workbook(prepared, key, scope) {
              push_lint_row(
                out,
                lint,
                rect.0,
                rect.1,
                "name-unused",
                "名称 \{key}（\{local_rect_label(rect)}）没有任何公式用到",
              )
            }
          }
        _ => ()
      }
    }
  }
  out
}

///|
/// Analyses one worksheet block. `full` is the workbook-wide full recompute
/// report; `opts.edits` / `opts.slices` use the local coordinates of the
/// analysed worksheet (the selected sheet in single-sheet mode).
fn analyze_block(
  opts : Options,
  input_path : String,
  prepared : Prepared,
  block_idx : Int32,
  full : @cutoff.RecalcReport,
  lint_opts : LintOptions,
) -> Analysis raise ToolError {
  let block = prepared.blocks[block_idx]
  let info = block.info
  let sheet = prepared.sheet
  let view = Prepared::{
    sheet: prepared.sheet,
    blocks: prepared.blocks,
    selected: block_idx,
    flat_cols: prepared.flat_cols,
    all_names: prepared.all_names,
  }
  let lint = compute_lint(prepared, block_idx, lint_opts)
  let probe = prepare_parse_probe(info)
  let errors : Array[IssueError] = []
  let cells : Array[CellResult] = []
  let mut parse_errors = 0
  for c in info.cells {
    let flat_col = block.col_base + c.col
    let value = @cutoff.value_at(sheet, flat_col, c.row)
    let value_text = @cutoff.to_text(value)
    let err_kind = match @cutoff.error_of(value) {
      Some(k) => @cutoff.err_name(k)
      None => ""
    }
    let source = if err_kind.length() > 0 {
      error_source_text(view, flat_col, c.row)
    } else {
      ""
    }
    cells.push(CellResult::{
      col: c.col,
      row: c.row,
      kind: c.kind,
      original: c.original,
      text: c.text,
      value: value_text,
      error_kind: err_kind,
      error_source: source,
      display: c.display,
    })
    if err_kind.length() > 0 {
      let is_formula = c.kind != "literal"
      let formula = if is_formula { c.original } else { "" }
      let mut detail = ""
      if err_kind == "parse" {
        parse_errors = parse_errors + 1
        match cross_sheet_problem(c.original, info.sheet_names) {
          Some(msg) => detail = msg
          None => {
            let probe_rep = @cutoff.set_cell(probe, 0, 0, c.text)
            detail = if probe_rep.parse_msg.length() > 0 {
              probe_rep.parse_msg
            } else {
              "解析失败（Cutoff 不支持该语法或函数）"
            }
          }
        }
      } else if err_kind == "cycle" {
        detail = cycle_chain(view, flat_col, c.row)
      }
      errors.push(IssueError::{
        col: c.col,
        row: c.row,
        value: value_text,
        kind: err_kind,
        formula,
        source,
        detail,
      })
    }
  }
  // Slices describe the template as loaded, before any what-if edit.
  let slices : Array[SliceResult] = []
  for pos in opts.slices {
    if pos.0 < 0 || pos.0 >= info.cols || pos.1 < 0 || pos.1 >= info.rows {
      raise Failure(
        "切片坐标 \{@cutoff.cell_name(pos.0, pos.1)} 超出工作表尺寸 \{info.cols}×\{info.rows}",
      )
    }
    if block_idx != prepared.selected {
      raise Failure(
        "--slice 只支持单工作表模式（--sheet 或 --all-sheets 不配 --slice）",
      )
    }
    let (count, csv) = slice_csv_mapped(view, pos.0, pos.1)
    slices.push(SliceResult::{ col: pos.0, row: pos.1, count, csv, })
  }
  // ---- optional what-if edit ----------------------------------------------
  let mut edit_result : EditResult? = None
  let mut full_trace : TraceInfo? = None
  if opts.edits.length() > 0 {
    let pairs : Array[(Int32, Int32, String)] = []
    let col_bases = col_bases_of(prepared)
    for e in opts.edits {
      if e.col < 0 || e.col >= info.cols || e.row < 0 || e.row >= info.rows {
        raise Failure(
          "编辑坐标 \{@cutoff.cell_name(e.col, e.row)} 超出工作表尺寸 \{info.cols}×\{info.rows}",
        )
      }
      let flat_text = if e.text.has_prefix("=") {
        flatten_formula(
          e.text,
          block_idx,
          info.sheet_names,
          col_bases,
          prepared.all_names,
        )
      } else {
        e.text
      }
      pairs.push((e.col + block.col_base, e.row, flat_text))
      // Keep trace/slice exports showing the edited local spelling.
      prepared.blocks[block_idx].local_texts[e.row * info.cols + e.col] = e.text
    }
    let report = if pairs.length() == 1 {
      @cutoff.set_cell(sheet, pairs[0].0, pairs[0].1, pairs[0].2)
    } else {
      @cutoff.set_cells(sheet, pairs)
    }
    edit_result = Some(EditResult::{
      count: pairs.length(),
      visited: report.visited,
      recomputed: report.recomputed,
      skipped: report.skipped,
      changed: report.changed,
      cycles: report.cycles,
      parse_msg: report.parse_msg,
      trace: make_trace(view, report),
    })
  } else if opts.want_trace {
    full_trace = Some(make_trace(view, full))
  }
  Analysis::{
    file: input_path,
    load: info,
    full,
    lint,
    errors,
    parse_errors,
    cells,
    slices,
    edit: edit_result,
    full_trace,
    cutoff_version: @cutoff.version(),
  }
}

///|
fn analyze_prepared(
  opts : Options,
  input_path : String,
  prepared : Prepared,
  lint~ : LintOptions = LintOptions::default(),
) -> Analysis raise ToolError {
  let full = @cutoff.recompute_all(prepared.sheet)
  let _ = prepared.flat_cols
  analyze_block(opts, input_path, prepared, prepared.selected, full, lint)
}

///|
/// Analyses every worksheet of the workbook against one shared recompute.
fn analyze_all_sheets(
  input_path : String,
  prepared : Prepared,
  lint : LintOptions,
) -> Array[Analysis] raise ToolError {
  let full = @cutoff.recompute_all(prepared.sheet)
  let out : Array[Analysis] = []
  let opts = Options::{
    edits: [],
    slices: [],
    want_trace: false,
    out_dir: None,
    soft: false,
  }
  for bi in 0..<prepared.blocks.length() {
    out.push(analyze_block(opts, input_path, prepared, bi, full, lint))
  }
  out
}
