// Cell parsing and installation: rewrite a cell's AST, dependency edges and
// rectangle slots, then record the parse error (if any) for the sweep report.
// Split out of engine.mbt with package-level visibility unchanged.

///|
/// Parses cell text into an AST. Literals become `ALit` nodes so the engine has
/// exactly one evaluation path: a literal cell is just a formula with no
/// dependencies.
pub fn parse_cell_text(text : String) -> Result[Ast, ParseError] {
  if text.length() == 0 {
    return Ok(ALit(VBlank))
  }
  if text[0] == '=' {
    return parse_formula(text)
  }
  // Numbers are the common literal; parsing first avoids the two word scans.
  match parse_num(text) {
    Some(v) => return Ok(ALit(VNum(v)))
    None => ()
  }
  if is_true_word(text) {
    return Ok(ALit(VBool(true)))
  }
  if is_false_word(text) {
    return Ok(ALit(VBool(false)))
  }
  Ok(ALit(VStr(text)))
}

///|
/// Parses `text` for installation, reusing a previous answer when the text is
/// the same. 64 slots cover the shapes that matter: a paste of a copied column
/// installs `=SUM(B1:B2)` a thousand times, a column fill repeats its formula,
/// and rewriting a formula re-installs the same text. The cached AST is shared,
/// which is safe because nothing in the engine mutates one.
fn parse_for_install(sheet : Sheet, text : String) -> Result[Ast, ParseError] {
  if sheet.parse_last_text == text {
    match sheet.parse_last_ast {
      Some(ast) => return Ok(ast)
      None => ()
    }
  }
  let h = text.hash()
  let slot = if h < 0 {
    (h % PARSE_CACHE_SLOTS + PARSE_CACHE_SLOTS) % PARSE_CACHE_SLOTS
  } else {
    h % PARSE_CACHE_SLOTS
  }
  if sheet.parse_keys[slot] == text {
    match sheet.parse_asts[slot] {
      Some(ast) => {
        sheet.parse_last_text = text
        sheet.parse_last_ast = Some(ast)
        return Ok(ast)
      }
      None => ()
    }
  }
  let parsed = parse_cell_text(text)
  sheet.parse_keys[slot] = text
  match parsed {
    Ok(ast) => {
      sheet.parse_asts[slot] = Some(ast)
      sheet.parse_last_text = text
      sheet.parse_last_ast = Some(ast)
      Ok(ast)
    }
    Err(e) => {
      sheet.parse_asts[slot] = None
      sheet.parse_last_text = text
      sheet.parse_last_ast = None
      Err(e)
    }
  }
}

///|
/// Installs a cell without recalculating. Returns the parse error message, or
/// "" when the text was accepted. Uses the parse memo: a single-cell edit may
/// re-install the same formula text (a column fill, a rewrite, a repeated
/// keystroke), and the memo hit is cheaper than lexing and parsing it again.
fn install_cell(
  sheet : Sheet,
  col : Int32,
  row : Int32,
  text : String,
) -> String {
  install_cell_with(sheet, col, row, text, true)
}

///|
/// Installs a cell, reusing the previous parse when the text repeats. Bulk paths
/// (paste, restore, re-installing a name's users) use this one.
fn install_cell_cached(
  sheet : Sheet,
  col : Int32,
  row : Int32,
  text : String,
) -> String {
  install_cell(sheet, col, row, text)
}

///|
fn install_cell_with(
  sheet : Sheet,
  col : Int32,
  row : Int32,
  text : String,
  cache : Bool,
) -> String {
  let idx = match idx_of(sheet, col, row) {
    Some(i) => i
    None => return ""
  }
  install_cell_idx(sheet, idx, text, cache, true)
}

///|
fn install_cell_idx(
  sheet : Sheet,
  idx : Int32,
  text : String,
  cache : Bool,
  force : Bool,
) -> String {
  // Re-typing the same text keeps the previous AST and dependency edges: nothing
  // in the graph changes, so tearing down and re-adding the edges is pure work.
  // Parse errors are re-parsed so the caller still gets the error message;
  // name edits pass `force = true` (reinstall_name_users).
  if idx < sheet.texts.length() && !force && sheet.texts[idx] == text {
    match sheet.formulas[idx] {
      Some(ALit(VErr(EParse))) => ()
      Some(_) => return ""
      None => ()
    }
  }
  if idx >= sheet.values.length() {
    ensure_hw_row(sheet, idx / sheet.cols)
  }
  clear_deps(sheet, idx)
  if sheet.formulas[idx] is None {
    sheet.installed_cells.push(idx)
  }
  sheet.texts[idx] = text
  if text.length() == 0 {
    // Clearing a cell needs the dependency teardown above but not name
    // expansion or the parse memo: the empty text always parses to VBlank.
    sheet.formulas[idx] = Some(ALit(VBlank))
    return ""
  }
  let expanded = expand_names(sheet, text)
  let parsed = if cache {
    parse_for_install(sheet, expanded)
  } else {
    parse_cell_text(expanded)
  }
  match parsed {
    Err(e) => {
      sheet.formulas[idx] = Some(ALit(VErr(EParse)))
      parse_error_msg(e)
    }
    Ok(ast) => {
      match ast {
        ALit(_) | AOmitted => ()
        _ => {
          let cells = sheet.install_cells_scratch
          let rects = sheet.install_rects_scratch
          cells.clear()
          rects.clear()
          collect_refs(ast, cells, rects)
          let max_row = refs_max_row(sheet, cells, rects)
          if max_row >= 0 {
            ensure_hw_row(sheet, max_row)
          }
          for k in 0..<cells.length() {
            let target = match idx_of(sheet, cells[k].0, cells[k].1) {
              Some(i) => i
              None => -1
            }
            if target >= 0 {
              add_fwd(sheet, target, idx)
              add_bwd(sheet, idx, target)
            }
          }
          for k in 0..<rects.length() {
            // Rectangles are normalised here, once, so every consumer
            // (precedent walk, affected-set expansion, provenance) can assume
            // lo <= hi.
            let raw = rects[k]
            let c1 = if raw.0 < raw.2 { raw.0 } else { raw.2 }
            let c2 = if raw.0 < raw.2 { raw.2 } else { raw.0 }
            let r1 = if raw.1 < raw.3 { raw.1 } else { raw.3 }
            let r2 = if raw.1 < raw.3 { raw.3 } else { raw.1 }
            let rd = RangeDep::{ target: idx, c1, r1, c2, r2, }
            let ri = alloc_range_slot(sheet)
            sheet.ranges[ri] = rd
            sheet.live_ranges = sheet.live_ranges + 1
            range_index_add(sheet, rd, ri)
            let head = sheet.ranges_head[idx]
            if head < 0 {
              sheet.ranges_head[idx] = ri
              sheet.ranges_tail[idx] = ri
            } else {
              let tail = sheet.ranges_tail[idx]
              sheet.slot_next_owned[tail] = ri
              sheet.ranges_tail[idx] = ri
            }
          }
        }
      }
      sheet.formulas[idx] = Some(ast)
      ""
    }
  }
}
