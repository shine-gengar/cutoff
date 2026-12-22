// CSV import and export.
//
// This lives in the engine package rather than in webui because it never touches
// the DOM: keeping it here lets it build on every backend and be tested with the
// rest of the engine, on wasm-gc and on js alike.

///|
/// One CSV field: quote when the text holds a comma, a quote or a newline,
/// and double the quotes inside. Shared by the sheet, slice and trace exports.
fn csv_field(s : String) -> String {
  let mut needs = false
  for c in s {
    if c == ',' || c == '"' || c == '\n' || c == '\r' {
      needs = true
    }
  }
  if !needs {
    return s
  }
  let sb = StringBuilder()
  sb.write_char('"')
  for c in s {
    if c == '"' {
      sb.write_string("\"\"")
    } else {
      sb.write_char(c)
    }
  }
  sb.write_char('"')
  sb.to_string()
}

///|
/// Right/bottom edge of the used area, clamped to at least 12 x 14 so an exported
/// file still opens as a table even when the sheet is mostly empty.
fn used_box(sheet : Sheet) -> (Int32, Int32) {
  let mut max_c = 11
  let mut max_r = 13
  let texts = sheet.texts
  let cols = sheet.cols
  // A single flat scan of the dense text column; coordinates are only
  // computed for cells that are actually non-empty.
  for i in 0..<texts.length() {
    if texts[i].length() > 0 {
      let r = i / cols
      let c = i - r * cols
      if c > max_c {
        max_c = c
      }
      if r > max_r {
        max_r = r
      }
    }
  }
  let out_cols = if max_c + 1 > sheet.cols { sheet.cols } else { max_c + 1 }
  let out_rows = if max_r + 1 > sheet.rows { sheet.rows } else { max_r + 1 }
  (out_cols, out_rows)
}

///|
/// Exports the used area — at least 12 × 14 — as CSV: quoted fields, doubled
/// quotes inside them, CRLF between rows.
pub fn csv_from_sheet(sheet : Sheet) -> String {
  let box = used_box(sheet)
  let texts = sheet.texts
  let cols = sheet.cols
  let sb = StringBuilder()
  for r in 0..<box.1 {
    let base = r * cols
    for c in 0..<box.0 {
      if c > 0 {
        sb.write_char(',')
      }
      let idx = base + c
      if idx < texts.length() {
        sb.write_string(csv_field(texts[idx]))
      }
    }
    sb.write_string("\r\n")
  }
  sb.to_string()
}

///|
fn chars_to_string(chars : Array[Char]) -> String {
  let sb = StringBuilder()
  for i in 0..<chars.length() {
    sb.write_char(chars[i])
  }
  sb.to_string()
}

///|
/// Split CSV text into rows of fields: quoted fields, doubled quotes, CRLF, LF or
/// a bare CR (the old Mac convention), and an optional byte order mark.
pub fn parse_csv(text : String) -> Array[Array[String]] {
  let rows : Array[Array[String]] = []
  let mut row : Array[String] = []
  let mut field : Array[Char] = []
  let mut in_quotes = false
  let n = text.length()
  // Excel writes a UTF-8 byte order mark in front of the first field; it is not
  // part of the first cell's text.
  let mut i = if n > 0 && ch_at(text, 0) == '\u{FEFF}' { 1 } else { 0 }
  while i < n {
    let c = ch_at(text, i)
    if in_quotes {
      if c == '"' {
        if i + 1 < n && ch_at(text, i + 1) == '"' {
          field.push('"')
          i = i + 2
        } else {
          in_quotes = false
          i = i + 1
        }
      } else {
        // Inside quotes a CR is data, not a line break: a cell may hold a
        // window's worth of text.
        field.push(c)
        i = i + 1
      }
    } else if c == '"' {
      in_quotes = true
      i = i + 1
    } else if c == ',' {
      row.push(chars_to_string(field))
      field = []
      i = i + 1
    } else if c == '\r' && i + 1 < n && ch_at(text, i + 1) == '\n' {
      // CRLF: leave the '\n' below to end the row.
      i = i + 1
    } else if c == '\n' || c == '\r' {
      row.push(chars_to_string(field))
      rows.push(row)
      row = []
      field = []
      i = i + 1
    } else {
      field.push(c)
      i = i + 1
    }
  }
  if field.length() > 0 || row.length() > 0 {
    row.push(chars_to_string(field))
    rows.push(row)
  }
  rows
}
