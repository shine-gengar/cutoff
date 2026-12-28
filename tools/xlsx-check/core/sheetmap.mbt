// Workbook-level coordinate mapping and Excel formula flattening.
//
// Cutoff evaluates one sheet. A workbook with several sheets is therefore
// laid out as one virtual sheet: sheets sit left to right with one blank
// column between neighbours, all starting at row 0. Local `A1` becomes
// `A1` (first sheet), `B1` (after a one-column sheet), and so on; a cross-sheet
// reference `Sheet2!A1` becomes the column of Sheet2's A1. Formula text is
// rewritten once at load time, then Cutoff's dependency graph, cycles, slice
// and trace all work across the whole workbook.

///|
/// Case-insensitive sheet name lookup.
fn sheet_lookup(sheet_names : Array[String], name : String) -> Int32? {
  let needle = lower_ascii(owned_trim(name))
  for i in 0..<sheet_names.length() {
    if lower_ascii(sheet_names[i]) == needle {
      return Some(i)
    }
  }
  None
}

///|
fn ref_token_char(c : Char) -> Bool {
  is_ascii_letter(c) ||
  is_ascii_digit(c) ||
  c == '$' ||
  c == '_' ||
  c == '.' ||
  c > '\u{7F}'
}

///|
fn ref_token_start(c : Char) -> Bool {
  is_ascii_letter(c) || c == '_' || c == '$' || c > '\u{7F}'
}

///|
/// Parses one `[$]A[$]1` token starting at `pos` (outside string literals).
fn parse_ref_at(text : String, pos : Int32) -> (Int32, RefToken)? {
  let n = text.length()
  let mut j = pos
  while j < n && ref_token_char(ch_at(text, j)) {
    j = j + 1
  }
  if j == pos {
    return None
  }
  let token = text[pos:j].to_owned()
  match parse_excel_ref_token(token) {
    Some(r) => Some((j, r))
    None => None
  }
}

///|
/// Parses `'Sheet name'` starting at the opening quote (doubled quotes are one
/// quote), returning the index after the closing quote and the unescaped name.
fn parse_quoted_sheet_at(text : String, i : Int32) -> (Int32, String)? {
  let n = text.length()
  if i >= n || ch_at(text, i) != '\'' {
    return None
  }
  let sb = StringBuilder()
  let mut j = i + 1
  while j < n {
    let c = ch_at(text, j)
    if c == '\'' {
      if j + 1 < n && ch_at(text, j + 1) == '\'' {
        sb.write_char('\'')
        j = j + 2
      } else {
        return Some((j + 1, sb.to_string()))
      }
    } else {
      sb.write_char(c)
      j = j + 1
    }
  }
  None
}

///|
fn note_ref_bounds(
  target : Int32,
  c1 : Int32,
  r1 : Int32,
  c2 : Int32,
  r2 : Int32,
  max_cols : Array[Int32],
  max_rows : Array[Int32],
) -> Unit {
  let mc = if c1 > c2 { c1 } else { c2 }
  let mr = if r1 > r2 { r1 } else { r2 }
  if mc > max_cols[target] {
    max_cols[target] = mc
  }
  if mr > max_rows[target] {
    max_rows[target] = mr
  }
}

///|
/// The defined name visible in one sheet: a sheet-scoped name overrides a
/// workbook-level one with the same key. Only names that loaded cleanly count.
fn visible_name(
  all_names : Array[LoadedName],
  sheet_idx : Int32,
  key : String,
) -> LoadedName? {
  let mut found : LoadedName? = None
  for nm in all_names {
    if nm.status == "已载入" && upper_ascii(nm.name) == key {
      match (nm.scope_sheet, nm.target_sheet, nm.rect) {
        (Some(s), Some(_), Some(_)) => if s == sheet_idx { found = Some(nm) }
        (None, Some(_), Some(_)) => if found is None { found = Some(nm) }
        _ => ()
      }
    }
  }
  found
}

///|
fn flat_cell_text(
  col_bases : Array[Int32],
  target : Int32,
  col : Int32,
  row : Int32,
) -> String {
  @cutoff.cell_name(col + col_bases[target], row)
}

///|
fn flat_rect_text(
  col_bases : Array[Int32],
  target : Int32,
  rect : (Int32, Int32, Int32, Int32),
) -> String {
  let (c1, r1, c2, r2) = rect
  if c1 == c2 && r1 == r2 {
    flat_cell_text(col_bases, target, c1, r1)
  } else {
    flat_cell_text(col_bases, target, c1, r1) +
    ":" +
    flat_cell_text(col_bases, target, c2, r2)
  }
}

///|
/// Writes one parsed ref (optionally a range) after `pos` and returns the new
/// index. `build=false` only records the referenced bounds in `max_cols`/`max_rows`.
fn process_ref(
  text : String,
  pos : Int32,
  target : Int32,
  sheet_names : Array[String],
  col_bases : Array[Int32],
  max_cols : Array[Int32],
  max_rows : Array[Int32],
  build : Bool,
  sb : StringBuilder,
) -> (Int32, Bool) {
  match parse_ref_at(text, pos) {
    None => (pos, false)
    Some((j1, r1)) => {
      let n = text.length()
      if j1 < n && ch_at(text, j1) == ':' {
        let mut k = j1 + 1
        let mut target2 = target
        let mut second_ok = true
        if k < n && ch_at(text, k) == '\'' {
          match parse_quoted_sheet_at(text, k) {
            Some((after, name)) =>
              if after < n && ch_at(text, after) == '!' {
                match sheet_lookup(sheet_names, name) {
                  Some(t2) => {
                    target2 = t2
                    k = after + 1
                  }
                  None => second_ok = false
                }
              } else {
                second_ok = false
              }
            None => second_ok = false
          }
        } else if k < n && ref_token_start(ch_at(text, k)) {
          let save = k
          let mut q = k
          while q < n && ref_token_char(ch_at(text, q)) {
            q = q + 1
          }
          if q < n && ch_at(text, q) == '!' {
            match sheet_lookup(sheet_names, text[save:q].to_owned()) {
              Some(t2) => {
                target2 = t2
                k = q + 1
              }
              None => second_ok = false
            }
          }
        }
        if second_ok {
          match parse_ref_at(text, k) {
            Some((j2, r2)) => {
              if !build {
                note_ref_bounds(
                  target,
                  r1.col,
                  r1.row,
                  r1.col,
                  r1.row,
                  max_cols,
                  max_rows,
                )
                note_ref_bounds(
                  target2,
                  r2.col,
                  r2.row,
                  r2.col,
                  r2.row,
                  max_cols,
                  max_rows,
                )
              }
              if build {
                sb.write_string(
                  flat_cell_text(col_bases, target, r1.col, r1.row),
                )
                sb.write_char(':')
                sb.write_string(
                  flat_cell_text(col_bases, target2, r2.col, r2.row),
                )
              }
              return (j2, true)
            }
            None => ()
          }
        }
      }
      if !build {
        note_ref_bounds(
          target,
          r1.col,
          r1.row,
          r1.col,
          r1.row,
          max_cols,
          max_rows,
        )
      }
      if build {
        sb.write_string(flat_cell_text(col_bases, target, r1.col, r1.row))
      }
      (j1, true)
    }
  }
}

///|
/// Rewrites an Excel formula into the flattened Cutoff coordinate space
/// (removing `$` anchors, upper-casing coordinates, expanding defined names to
/// their flattened rectangle, and adding the target sheet's column offset).
/// With `build=false` it only updates the per-sheet required bounds.
fn process_formula(
  text : String,
  current_idx : Int32,
  sheet_names : Array[String],
  col_bases : Array[Int32],
  all_names : Array[LoadedName],
  max_cols : Array[Int32],
  max_rows : Array[Int32],
  build : Bool,
) -> String {
  let n = text.length()
  if n == 0 || ch_at(text, 0) != '=' {
    return text
  }
  let sb = StringBuilder(capacity=n + 24)
  let mut i = 0
  while i < n {
    let c = ch_at(text, i)
    if c == '"' {
      if build {
        sb.write_char(c)
      }
      let mut j = i + 1
      while j < n {
        let d = ch_at(text, j)
        if build {
          sb.write_char(d)
        }
        j = j + 1
        if d == '"' {
          break
        }
      }
      i = j
    } else if c == '\'' {
      match parse_quoted_sheet_at(text, i) {
        Some(pair) => {
          let (after, name) = pair
          if after < n && ch_at(text, after) == '!' {
            match sheet_lookup(sheet_names, name) {
              Some(target) => {
                let (new_i, ok) = process_ref(
                  text,
                  after + 1,
                  target,
                  sheet_names,
                  col_bases,
                  max_cols,
                  max_rows,
                  build,
                  sb,
                )
                if ok {
                  i = new_i
                } else {
                  if build {
                    sb.write_string(text[i:after + 1].to_owned())
                  }
                  i = after + 1
                }
              }
              None => {
                if build {
                  sb.write_char(c)
                }
                i = i + 1
              }
            }
          } else {
            if build {
              sb.write_char(c)
            }
            i = i + 1
          }
        }
        None => {
          if build {
            sb.write_char(c)
          }
          i = i + 1
        }
      }
    } else if ref_token_start(c) {
      let start = i
      let mut j = i
      while j < n && ref_token_char(ch_at(text, j)) {
        j = j + 1
      }
      let token = text[start:j].to_owned()
      let key = upper_ascii(token)
      if j < n && ch_at(text, j) == '!' {
        match sheet_lookup(sheet_names, token) {
          Some(target) => {
            let (new_i, ok) = process_ref(
              text,
              j + 1,
              target,
              sheet_names,
              col_bases,
              max_cols,
              max_rows,
              build,
              sb,
            )
            if ok {
              i = new_i
            } else {
              // Sheet-qualified defined name, e.g. Sheet1!LocalName.
              let mut k = j + 1
              while k < n && ref_token_char(ch_at(text, k)) {
                k = k + 1
              }
              let ntok = text[j + 1:k].to_owned()
              match visible_name(all_names, target, upper_ascii(ntok)) {
                Some(nm) =>
                  match (nm.target_sheet, nm.rect) {
                    (Some(t2), Some(rect)) => {
                      if build {
                        sb.write_string(flat_rect_text(col_bases, t2, rect))
                      }
                      i = k
                    }
                    _ => {
                      if build {
                        sb.write_string(text[start:k].to_owned())
                      }
                      i = k
                    }
                  }
                None => {
                  if build {
                    sb.write_string(text[start:k].to_owned())
                  }
                  i = k
                }
              }
            }
          }
          None => {
            if build {
              sb.write_string(text[start:j + 1].to_owned())
            }
            i = j + 1
          }
        }
      } else if j < n && ch_at(text, j) == '(' {
        if build {
          sb.write_string(token)
        }
        i = j
      } else {
        match parse_excel_ref_token(token) {
          Some(_) => {
            let (new_i, ok) = process_ref(
              text, start, current_idx, sheet_names, col_bases, max_cols, max_rows,
              build, sb,
            )
            if ok && new_i > start {
              i = new_i
            } else {
              if build {
                sb.write_string(token)
              }
              i = j
            }
          }
          None =>
            match visible_name(all_names, current_idx, key) {
              Some(nm) =>
                match (nm.target_sheet, nm.rect) {
                  (Some(t2), Some(rect)) => {
                    if build {
                      sb.write_string(flat_rect_text(col_bases, t2, rect))
                    }
                    i = j
                  }
                  _ => {
                    if build {
                      sb.write_string(token)
                    }
                    i = j
                  }
                }
              None => {
                if build {
                  sb.write_string(token)
                }
                i = j
              }
            }
        }
      }
    } else if is_ascii_digit(c) || c == '.' {
      let start = i
      let mut j = i
      while j < n && (is_ascii_digit(ch_at(text, j)) || ch_at(text, j) == '.') {
        j = j + 1
      }
      if build {
        sb.write_string(text[start:j].to_owned())
      }
      i = j
    } else {
      if build {
        sb.write_char(c)
      }
      i = i + 1
    }
  }
  if build {
    sb.to_string()
  } else {
    ""
  }
}

///|
/// Rewrites a formula for the flattened workbook. Cross-sheet references are
/// resolved only for sheets that exist in this workbook; external workbook
/// references are left as-is (they fail to parse and get a clear diagnostic).
fn flatten_formula(
  text : String,
  current_idx : Int32,
  sheet_names : Array[String],
  col_bases : Array[Int32],
  all_names : Array[LoadedName],
) -> String {
  let dummy : Array[Int32] = []
  if cross_sheet_problem(text, sheet_names) is Some(_) {
    return normalize_excel_formula(text)
  }
  process_formula(
    text, current_idx, sheet_names, col_bases, all_names, dummy, dummy, true,
  )
}

///|
/// Scans a formula and grows the referenced sheets' bounds (used before the
/// flat offsets are assigned).
fn scan_formula_bounds(
  text : String,
  current_idx : Int32,
  sheet_names : Array[String],
  all_names : Array[LoadedName],
  max_cols : Array[Int32],
  max_rows : Array[Int32],
) -> Unit {
  let dummy : Array[Int32] = []
  if cross_sheet_problem(text, sheet_names) is Some(_) {
    return
  }
  ignore(
    process_formula(
      text, current_idx, sheet_names, dummy, all_names, max_cols, max_rows, false,
    ),
  )
}

///|
/// Why a formula uses a sheet this workbook cannot resolve, or `None` when all
/// `Sheet!A1` references point at worksheets that exist here. External workbook
/// references (`[Book.xlsx]Sheet1!A1`) are always reported.
fn cross_sheet_problem(text : String, sheet_names : Array[String]) -> String? {
  let n = text.length()
  let mut i = 0
  while i < n {
    let c = ch_at(text, i)
    if c == '"' {
      let mut j = i + 1
      while j < n {
        let d = ch_at(text, j)
        j = j + 1
        if d == '"' {
          break
        }
      }
      i = j
    } else if c == '[' {
      return Some(
        "包含外部工作簿引用（[Book.xlsx]Sheet!A1），本工具只检查当前工作簿",
      )
    } else if c == '\'' {
      match parse_quoted_sheet_at(text, i) {
        Some(pair) => {
          let (after, name) = pair
          if after < n && ch_at(text, after) == '!' {
            if name.contains("[") {
              return Some(
                "包含外部工作簿引用（\{name}!...），本工具只检查当前工作簿",
              )
            }
            if sheet_lookup(sheet_names, name) is None {
              return Some("引用了不存在的工作表：\{name}")
            }
            i = after + 1
          } else {
            i = i + 1
          }
        }
        None => i = i + 1
      }
    } else if ref_token_start(c) {
      let start = i
      let mut j = i
      while j < n && ref_token_char(ch_at(text, j)) {
        j = j + 1
      }
      if j < n && ch_at(text, j) == '!' {
        let before_ok = !(start > 0 && ch_at(text, start - 1) == '#')
        if before_ok {
          let name = text[start:j].to_owned()
          if name.contains("[") {
            return Some(
              "包含外部工作簿引用（\{name}!...），本工具只检查当前工作簿",
            )
          }
          if sheet_lookup(sheet_names, name) is None {
            return Some("引用了不存在的工作表：\{name}")
          }
        }
        i = j + 1
      } else {
        i = j
      }
    } else {
      i = i + 1
    }
  }
  None
}

///|
/// Finds the sheet block containing a flat coordinate, or `None` for a gap
/// column / row outside every sheet.
fn block_of_flat(
  blocks : Array[SheetBlock],
  col : Int32,
  row : Int32,
) -> Int32? {
  for i in 0..<blocks.length() {
    let b = blocks[i]
    if col >= b.col_base &&
      col < b.col_base + b.info.cols &&
      row >= 0 &&
      row < b.info.rows {
      return Some(i)
    }
  }
  None
}

///|
/// Displays a flat coordinate the way a reviewer expects: `A1` when it is on
/// the selected sheet, `Sheet2!A1` otherwise.
fn flat_label(prepared : Prepared, col : Int32, row : Int32) -> String {
  match block_of_flat(prepared.blocks, col, row) {
    Some(bi) => {
      let b = prepared.blocks[bi]
      let local_addr = @cutoff.cell_name(col - b.col_base, row)
      if bi == prepared.selected {
        local_addr
      } else if is_simple_sheet_name(b.info.sheet) {
        b.info.sheet + "!" + local_addr
      } else {
        "'" + sheet_quote(b.info.sheet) + "'!" + local_addr
      }
    }
    None => @cutoff.cell_name(col, row)
  }
}

///|
fn is_simple_sheet_name(name : String) -> Bool {
  if name.length() == 0 {
    return false
  }
  let mut i = 0
  while i < name.length() {
    let c = ch_at(name, i)
    if !(is_ascii_letter(c) || is_ascii_digit(c) || c == '_' || c > '\u{7F}') {
      return false
    }
    i = i + 1
  }
  true
}

///|
fn sheet_quote(name : String) -> String {
  let sb = StringBuilder(capacity=name.length() + 4)
  for i in 0..<name.length() {
    let c = ch_at(name, i)
    if c == '\'' {
      sb.write_string("''")
    } else {
      sb.write_char(c)
    }
  }
  sb.to_string()
}

///|
/// Local normalised text of the cell at a flat coordinate, or `None` when the
/// coordinate is outside every sheet (gap/empty). Used by trace/slice exports
/// to keep showing the workbook's own spelling instead of flat column offsets.
fn local_text_at(prepared : Prepared, col : Int32, row : Int32) -> String? {
  match block_of_flat(prepared.blocks, col, row) {
    Some(bi) => {
      let b = prepared.blocks[bi]
      b.local_texts.get(row * b.info.cols + (col - b.col_base))
    }
    None => None
  }
}

///|
/// Rewrites a trace CSV produced on the flattened sheet back to sheet-aware
/// labels (`Sheet2!A1`) and local formula spelling (columns stay
/// `cell,why,value,text,changed,stopped_by`).
fn remap_trace_csv(prepared : Prepared, csv : String) -> String {
  let rows = @cutoff.parse_csv(csv)
  if rows.length() == 0 {
    return csv
  }
  let sb = StringBuilder(capacity=csv.length() + 32)
  for ri in 0..<rows.length() {
    let row = rows[ri]
    if ri == 0 {
      sb.write_string(row.join(","))
      sb.write_char('\n')
      continue
    }
    for ci in 0..<row.length() {
      if ci > 0 {
        sb.write_char(',')
      }
      let cell = row[ci]
      if ci == 0 || (ci == 5 && cell.length() > 0) {
        match @cutoff.parse_cell_name(cell) {
          Some(pos) =>
            sb.write_string(csv_field(flat_label(prepared, pos.0, pos.1)))
          None => sb.write_string(csv_field(cell))
        }
      } else if ci == 3 && cell.length() > 0 {
        // Prefer the workbook's original (local) spelling when this address
        // belongs to a sheet; an edited cell that is not in the map keeps the
        // flat text as-is.
        let mapped = match @cutoff.parse_cell_name(row[0]) {
          Some(pos) => local_text_at(prepared, pos.0, pos.1)
          None => None
        }
        match mapped {
          Some(text) => sb.write_string(csv_field(text))
          None => sb.write_string(csv_field(cell))
        }
      } else {
        sb.write_string(csv_field(cell))
      }
    }
    sb.write_char('\n')
  }
  sb.to_string()
}

///|
/// Builds a slice CSV with sheet-aware labels and local source text.
fn slice_csv_mapped(
  prepared : Prepared,
  col : Int32,
  row : Int32,
) -> (Int32, String) {
  let block_idx = prepared.selected
  let block = prepared.blocks[block_idx]
  let flat_col = block.col_base + col
  let cells = @cutoff.slice_cells(prepared.sheet, flat_col, row)
  let ordered : Array[Int32] = []
  let fcols = prepared.flat_cols
  for p in cells {
    ordered.push(p.1 * fcols + p.0)
  }
  ordered.sort()
  let sb = StringBuilder(capacity=32 + ordered.length() * 32)
  sb.write_string("cell,text\n")
  for node in ordered {
    let c = node % fcols
    let r = node / fcols
    sb.write_string(csv_field(flat_label(prepared, c, r)))
    sb.write_char(',')
    let text = match local_text_at(prepared, c, r) {
      Some(t) => t
      None => @cutoff.text_at(prepared.sheet, c, r)
    }
    sb.write_string(csv_field(text))
    sb.write_char('\n')
  }
  (cells.length(), sb.to_string())
}
