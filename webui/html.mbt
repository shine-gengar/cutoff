// String building shared by the views: HTML escaping, number grouping, and the
// two text formats the page needs (CSV export and the saved workbook).

///|
fn ch_at(s : String, i : Int32) -> Char {
  match s[i].to_char() {
    Some(c) => c
    None => '?'
  }
}

///|
pub fn html_escape(s : String) -> String {
  let sb = StringBuilder()
  for c in s {
    if c == '&' {
      sb.write_string("&amp;")
    } else if c == '<' {
      sb.write_string("&lt;")
    } else if c == '>' {
      sb.write_string("&gt;")
    } else if c == '"' {
      sb.write_string("&quot;")
    } else if c == '\'' {
      sb.write_string("&#39;")
    } else {
      sb.write_char(c)
    }
  }
  sb.to_string()
}

///|
/// Thousands separators for the "1200 x 900 = 1,080,000" line. Kept local: the
/// engine has no use for display formatting.
pub fn grouped(n : Int32) -> String {
  if n < 0 {
    return "-\{grouped(0 - n)}"
  }
  let digits = "\{n}"
  let sb = StringBuilder()
  let len = digits.length()
  for i in 0..<len {
    if i > 0 && (len - i) % 3 == 0 {
      sb.write_char(',')
    }
    sb.write_char(ch_at(digits, i))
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

// ---------------------------------------------------------------- csv

///|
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
fn used_box(sheet : @engine.Sheet) -> (Int32, Int32) {
  let mut max_c = 11
  let mut max_r = 13
  for r in 0..<sheet.rows {
    for c in 0..<sheet.cols {
      if @engine.text_at(sheet, c, r).length() > 0 {
        if c > max_c {
          max_c = c
        }
        if r > max_r {
          max_r = r
        }
      }
    }
  }
  let cols = if max_c + 1 > sheet.cols { sheet.cols } else { max_c + 1 }
  let rows = if max_r + 1 > sheet.rows { sheet.rows } else { max_r + 1 }
  (cols, rows)
}

///|
pub fn csv_from_sheet(sheet : @engine.Sheet) -> String {
  let box = used_box(sheet)
  let sb = StringBuilder()
  for r in 0..<box.1 {
    for c in 0..<box.0 {
      if c > 0 {
        sb.write_char(',')
      }
      sb.write_string(csv_field(@engine.text_at(sheet, c, r)))
    }
    sb.write_string("\r\n")
  }
  sb.to_string()
}

///|
/// Split CSV text into rows of fields: quoted fields, doubled quotes, CRLF or LF.
pub fn parse_csv(text : String) -> Array[Array[String]] {
  let rows : Array[Array[String]] = []
  let mut row : Array[String] = []
  let mut field : Array[Char] = []
  let mut in_quotes = false
  let mut i = 0
  let n = text.length()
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
    } else if c == '\n' {
      row.push(chars_to_string(field))
      rows.push(row)
      row = []
      field = []
      i = i + 1
    } else if c == '\r' {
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

// ---------------------------------------------------------------- saved workbook

///|
/// Saved-workbook format. Tab separated, one cell per line, escaped so a formula
/// survives a round trip:
///
///     v1
///     <cols> <rows>
///     A1<TAB>=B1*2
pub fn encode_store(sheet : @engine.Sheet) -> String {
  let sb = StringBuilder()
  sb.write_string("v1\n")
  sb.write_string("\{sheet.cols} \{sheet.rows}\n")
  for r in 0..<sheet.rows {
    for c in 0..<sheet.cols {
      let text = @engine.text_at(sheet, c, r)
      if text.length() > 0 {
        sb.write_string(@engine.cell_name(c, r))
        sb.write_char('\t')
        for ch in text {
          if ch == '\\' {
            sb.write_string("\\\\")
          } else if ch == '\n' {
            sb.write_string("\\n")
          } else if ch == '\t' {
            sb.write_string("\\t")
          } else {
            sb.write_char(ch)
          }
        }
        sb.write_char('\n')
      }
    }
  }
  sb.to_string()
}

///|
pub struct Stored {
  cols : Int32
  rows : Int32
  cells : Array[(Int32, Int32, String)]
}

///|
fn split_lines(text : String) -> Array[String] {
  let out : Array[String] = []
  let n = text.length()
  let mut start = 0
  let mut i = 0
  while i < n {
    if ch_at(text, i) == '\n' {
      out.push(text[start:i].to_owned())
      start = i + 1
    }
    i = i + 1
  }
  out.push(text[start:n].to_owned())
  out
}

///|
fn index_of(s : String, target : Char) -> Int32 {
  for i in 0..<s.length() {
    if ch_at(s, i) == target {
      return i.to_int()
    }
  }
  -1
}

///|
fn unescape_text(s : String) -> String {
  let sb = StringBuilder()
  let n = s.length()
  let mut i = 0
  while i < n {
    let c = ch_at(s, i)
    if c == '\\' && i + 1 < n {
      let next = ch_at(s, i + 1)
      if next == 'n' {
        sb.write_char('\n')
      } else if next == 't' {
        sb.write_char('\t')
      } else {
        sb.write_char(next)
      }
      i = i + 2
    } else {
      sb.write_char(c)
      i = i + 1
    }
  }
  sb.to_string()
}

///|
pub fn decode_store(text : String) -> Stored? {
  let lines = split_lines(text)
  if lines.length() < 2 {
    return None
  }
  if lines[0] != "v1" {
    return None
  }
  let head = index_of(lines[1], ' ')
  if head < 0 {
    return None
  }
  let cols = match @engine.parse_num(lines[1][0:head.to_int()].to_owned()) {
    Some(v) => v.to_int()
    None => return None
  }
  let rest = lines[1][head.to_int() + 1:].to_owned()
  let rows = match @engine.parse_num(rest) {
    Some(v) => v.to_int()
    None => return None
  }
  if cols <= 0 || rows <= 0 {
    return None
  }
  let cells : Array[(Int32, Int32, String)] = []
  let mut i = 2
  while i < lines.length() {
    let line = lines[i]
    let tab = index_of(line, '\t')
    if tab > 0 {
      let name = line[0:tab.to_int()].to_owned()
      let body = line[tab.to_int() + 1:].to_owned()
      match @engine.parse_cell_name(name) {
        Some(pos) => cells.push((pos.0, pos.1, unescape_text(body)))
        None => ()
      }
    }
    i = i + 1
  }
  Some(Stored::{ cols, rows, cells, })
}
