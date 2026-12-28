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
/// CSV export options shared by the engine's workbook, slice and trace exports.
/// Defaults are uniform: a header row, and the grid export is trimmed to the
/// active (non-empty) rectangle instead of preserving a synthetic floor.
pub struct CsvOptions {
  header : Bool
  full : Bool
}

///|
/// Default CSV options: header included, grid trimmed to its active rectangle.
pub fn CsvOptions::default() -> CsvOptions {
  CsvOptions::{ header: true, full: false, }
}

///|
/// Toggle the header row.
pub fn CsvOptions::with_header(self : CsvOptions, header : Bool) -> CsvOptions {
  CsvOptions::{ header, full: self.full, }
}

///|
/// Toggle full-sheet export (for `csv_from_sheet`); slices and traces are already
/// bounded by their own cell set.
pub fn CsvOptions::with_full(self : CsvOptions, full : Bool) -> CsvOptions {
  CsvOptions::{ header: self.header, full, }
}

///|
/// Right/bottom edge of the active (non-empty) rectangle, or `(0, 0)` when the
/// sheet has no non-empty cells.
fn used_box(sheet : Sheet) -> (Int32, Int32) {
  let mut max_c = -1
  let mut max_r = -1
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
  (max_c + 1, max_r + 1)
}

///|
/// Exports the sheet as CSV. By default the first row is the column letters
/// (`A,B,C,...`), and the body is trimmed to the active rectangle. Use
/// `csv_from_sheet_with` for the old headerless/full-sheet forms.
pub fn csv_from_sheet(sheet : Sheet) -> String {
  csv_from_sheet_with(sheet, CsvOptions::default())
}

///|
/// Exports the sheet as CSV with explicit header/full-sheet options. Fields are
/// quoted, embedded quotes doubled, and rows separated by `\n`.
pub fn csv_from_sheet_with(sheet : Sheet, opts : CsvOptions) -> String {
  let box = if opts.full { (sheet.cols, sheet.rows) } else { used_box(sheet) }
  let out_cols = box.0
  let out_rows = box.1
  if out_cols <= 0 || out_rows <= 0 {
    return ""
  }
  let texts = sheet.texts
  let cols = sheet.cols
  let sb = StringBuilder(capacity=64 + out_cols * out_rows * 8)
  if opts.header {
    for c in 0..<out_cols {
      if c > 0 {
        sb.write_char(',')
      }
      match letters_of_col(c) {
        Some(name) => sb.write_string(csv_field(name))
        None => sb.write_string("?")
      }
    }
    sb.write_char('\n')
  }
  for r in 0..<out_rows {
    let base = r * cols
    for c in 0..<out_cols {
      if c > 0 {
        sb.write_char(',')
      }
      let idx = base + c
      if idx < texts.length() {
        sb.write_string(csv_field(texts[idx]))
      }
    }
    sb.write_char('\n')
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
