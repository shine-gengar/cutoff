// String building shared by the views: HTML escaping, number grouping, and the
// saved workbook. CSV moved to the engine package (`cutoff/csv.mbt`).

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
  // Names ride along as `#name<TAB>name<TAB>A1[:B2]` lines. A cell name can never
  // start with `#`, so an older reader skips them (it only keeps lines whose first
  // field parses as a cell) and this one can tell them apart.
  for r in @engine.names_of(sheet) {
    sb.write_string("#name\t")
    sb.write_string(r.name)
    sb.write_char('\t')
    sb.write_string(@engine.cell_name(r.c1, r.r1))
    if r.c1 != r.c2 || r.r1 != r.r2 {
      sb.write_char(':')
      sb.write_string(@engine.cell_name(r.c2, r.r2))
    }
    sb.write_char('\n')
  }
  sb.to_string()
}

///|
pub struct Stored {
  cols : Int32
  rows : Int32
  cells : Array[(Int32, Int32, String)]
  names : Array[(String, Int32, Int32, Int32, Int32)]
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
  if cols <= 0 ||
    rows <= 0 ||
    cols > 65535 ||
    rows > 65535 ||
    cols.to_double() * rows.to_double() > 262144.0 {
    return None
  }
  // localStorage is still untrusted input: reject absurd line counts before
  // allocating arrays for them.
  if lines.length() > 400000 {
    return None
  }
  let cells : Array[(Int32, Int32, String)] = []
  let names : Array[(String, Int32, Int32, Int32, Int32)] = []
  let mut i = 2
  while i < lines.length() {
    let line = lines[i]
    if line.has_prefix("#name\t") {
      let rest = line[6:].to_owned()
      let tab = index_of(rest, '\t')
      if tab > 0 {
        let name = rest[0:tab.to_int()].to_owned()
        match parse_rect_text(rest[tab.to_int() + 1:].to_owned()) {
          Some(rect) => names.push((name, rect.0, rect.1, rect.2, rect.3))
          None => ()
        }
      }
      i = i + 1
      continue
    }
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
  Some(Stored::{ cols, rows, cells, names, })
}

///|
/// `A1` or `A1:B2` back to corners. The store writes a name's rectangle as text
/// so the saved file stays readable and an older reader can ignore the line.
fn parse_rect_text(text : String) -> (Int32, Int32, Int32, Int32)? {
  let n = text.length()
  let mut colon = -1
  let mut i = 0
  while i < n {
    if ch_at(text, i) == ':' {
      colon = i
      i = n
    } else {
      i = i + 1
    }
  }
  if colon < 0 {
    match @engine.parse_cell_name(text) {
      Some(c) => Some((c.0, c.1, c.0, c.1))
      None => None
    }
  } else {
    let from = text[0:colon].to_owned()
    let to = text[colon + 1:n].to_owned()
    match (@engine.parse_cell_name(from), @engine.parse_cell_name(to)) {
      (Some(p), Some(q)) => Some((p.0, p.1, q.0, q.1))
      _ => None
    }
  }
}
