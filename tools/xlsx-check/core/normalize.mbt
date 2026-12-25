// Excel formula dialect helpers.
//
// Cutoff's formula language is a small Excel-compatible subset. An xlsx file
// written by Excel may still carry two spellings Cutoff does not parse:
// `$A$1` absolute references and lower-case cell coordinates. Both are pure
// spelling for a single evaluation, so this tool normalizes the formula text
// before handing it to Cutoff. The original text is kept for the report.
//
// The fill-pattern lint rule does depend on `$` anchors (they say which axis
// moves when a formula is copied), so the tool also has an Excel-aware
// `shift_formula_excel` used only to correct that one lint message when the
// source formulas contain absolute references.

///|
fn is_ascii_letter(c : Char) -> Bool {
  (c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z')
}

///|
fn is_ascii_digit(c : Char) -> Bool {
  c >= '0' && c <= '9'
}

///|
fn ch_at(s : String, i : Int32) -> Char {
  if i < 0 || i >= s.length() {
    ' '
  } else {
    s.get_char(i).unwrap_or(' ')
  }
}

///|
fn upper_ascii_char(c : Char) -> Char {
  if c >= 'a' && c <= 'z' {
    c.to_ascii_uppercase()
  } else {
    c
  }
}

///|
fn upper_ascii(s : String) -> String {
  let sb = StringBuilder(capacity=s.length())
  for i in 0..<s.length() {
    sb.write_char(upper_ascii_char(ch_at(s, i)))
  }
  sb.to_string()
}

///|
fn lower_ascii(s : String) -> String {
  let sb = StringBuilder(capacity=s.length())
  for i in 0..<s.length() {
    let c = ch_at(s, i)
    sb.write_char(if c >= 'A' && c <= 'Z' { c.to_ascii_lowercase() } else { c })
  }
  sb.to_string()
}

///|
/// A parsed Excel reference token. `normalized` is the Cutoff spelling:
/// upper-case column letters, no `$`.
priv struct RefToken {
  col : Int32
  row : Int32
  col_abs : Bool
  row_abs : Bool
  normalized : String
}

///|
/// Parses a whole token as `[$]LETTERS[$]DIGITS`. Returns `None` for function
/// names such as `LOG10` (the caller also checks for a following `(`), names,
/// and tokens with any other character.
fn parse_excel_ref_token(token : String) -> RefToken? {
  let n = token.length()
  if n == 0 {
    return None
  }
  let mut i = 0
  let mut col_abs = false
  if ch_at(token, i) == '$' {
    col_abs = true
    i = i + 1
  }
  let letters_start = i
  while i < n && is_ascii_letter(ch_at(token, i)) {
    i = i + 1
  }
  let letters_end = i
  if letters_end == letters_start {
    return None
  }
  // Excel columns top out at XFD (16384 columns); longer letter runs are names
  // or function names, not references.
  if letters_end - letters_start > 3 {
    return None
  }
  let mut row_abs = false
  if i < n && ch_at(token, i) == '$' {
    row_abs = true
    i = i + 1
  }
  let digits_start = i
  while i < n && is_ascii_digit(ch_at(token, i)) {
    i = i + 1
  }
  let digits_end = i
  if digits_end == digits_start || digits_end != n {
    return None
  }
  // Compute the column number without calling the engine's parser on a
  // lower-case spelling.
  let mut col = 0
  for k in letters_start..<letters_end {
    let c = upper_ascii_char(ch_at(token, k))
    col = col * 26 + (c.to_int() - 'A'.to_int() + 1)
  }
  col = col - 1
  if col < 0 || col >= 16384 {
    return None
  }
  let mut row = 0
  for k in digits_start..<digits_end {
    row = row * 10 + (ch_at(token, k).to_int() - '0'.to_int())
    if row > 1048576 {
      return None
    }
  }
  if row < 1 {
    return None
  }
  let letters = upper_ascii(token[letters_start:letters_end].to_owned())
  let digits = token[digits_start:digits_end].to_owned()
  Some(RefToken::{
    col,
    row: row - 1,
    col_abs,
    row_abs,
    normalized: letters + digits,
  })
}

///|
/// Normalizes an Excel formula into Cutoff's spelling: strips `$` anchors and
/// upper-cases cell coordinates outside string literals. Everything else is
/// copied verbatim. Non-formulas are returned unchanged.
fn normalize_excel_formula(text : String) -> String {
  if text.length() == 0 || ch_at(text, 0) != '=' {
    return text
  }
  let n = text.length()
  let sb = StringBuilder(capacity=n)
  let mut i = 0
  while i < n {
    let c = ch_at(text, i)
    if c == '"' {
      // Copy the string literal as-is. Doubled quotes are left for Cutoff to
      // accept or reject; we never rewrite text inside a literal.
      sb.write_char(c)
      i = i + 1
      while i < n {
        let ch = ch_at(text, i)
        sb.write_char(ch)
        i = i + 1
        if ch == '"' {
          break
        }
      }
    } else if c == '$' || is_ascii_letter(c) || c == '_' {
      let start = i
      while i < n &&
            (
              ch_at(text, i) == '$' ||
              ch_at(text, i) == '_' ||
              ch_at(text, i) == '.' ||
              is_ascii_digit(ch_at(text, i)) ||
              is_ascii_letter(ch_at(text, i))
            ) {
        i = i + 1
      }
      let token = text[start:i].to_owned()
      let is_call = i < n && ch_at(text, i) == '('
      if !is_call && parse_excel_ref_token(token) is Some(r) {
        sb.write_string(r.normalized)
      } else {
        sb.write_string(token)
      }
    } else {
      sb.write_char(c)
      i = i + 1
    }
  }
  sb.to_string()
}

///|
fn excel_col_name(col : Int32) -> String {
  // 1-based base-26 column letters, uppercased.
  let mut n = col + 1
  let digits : Array[Char] = []
  while n > 0 {
    let rem = (n - 1) % 26
    digits.push(('A'.to_int() + rem).to_char().unwrap_or('A'))
    n = (n - 1) / 26
  }
  let sb = StringBuilder()
  let mut i = digits.length() - 1
  while i >= 0 {
    sb.write_char(digits[i])
    i = i - 1
  }
  sb.to_string()
}

///|
/// Excel-aware counterpart of `@cutoff.shift_formula`, used to audit the fill
/// pattern of formulas that carry `$` anchors. Absolute axes stay put and the
/// anchors are kept in the output; a reference leaving the sheet becomes
/// `#REF!`. Function-call tokens (`LOG10(`) are not references.
fn shift_formula_excel(text : String, dcol : Int32, drow : Int32) -> String {
  if text.length() == 0 || ch_at(text, 0) != '=' {
    return text
  }
  let n = text.length()
  let sb = StringBuilder(capacity=n + 8)
  let mut i = 0
  while i < n {
    let c = ch_at(text, i)
    if c == '"' {
      sb.write_char(c)
      i = i + 1
      while i < n {
        let ch = ch_at(text, i)
        sb.write_char(ch)
        i = i + 1
        if ch == '"' {
          break
        }
      }
    } else if c == '$' || is_ascii_letter(c) || c == '_' {
      let start = i
      while i < n &&
            (
              ch_at(text, i) == '$' ||
              ch_at(text, i) == '_' ||
              ch_at(text, i) == '.' ||
              is_ascii_digit(ch_at(text, i)) ||
              is_ascii_letter(ch_at(text, i))
            ) {
        i = i + 1
      }
      let token = text[start:i].to_owned()
      let is_call = i < n && ch_at(text, i) == '('
      if is_call || parse_excel_ref_token(token) is None {
        sb.write_string(token)
      } else {
        // Same token, now known to be a reference.
        match parse_excel_ref_token(token) {
          Some(r) => {
            let nc = if r.col_abs { r.col } else { r.col + dcol }
            let nr = if r.row_abs { r.row } else { r.row + drow }
            if nc < 0 || nr < 0 || nc >= 16384 || nr >= 1048576 {
              sb.write_string("#REF!")
            } else {
              if r.col_abs {
                sb.write_char('$')
              }
              sb.write_string(excel_col_name(nc))
              if r.row_abs {
                sb.write_char('$')
              }
              sb.write_object(nr + 1)
            }
          }
          None => sb.write_string(token)
        }
      }
    } else {
      sb.write_char(c)
      i = i + 1
    }
  }
  sb.to_string()
}

///|
/// True when a formula contains a sheet-qualified or external reference
/// (`Sheet2!A1`, `'My Sheet'!B2`, `[Book.xlsx]Sheet1!A1`) outside string
/// literals. `#REF!` error literals are not cross-sheet references.
fn has_cross_sheet_ref(text : String) -> Bool {
  let n = text.length()
  let mut i = 0
  while i < n {
    let c = ch_at(text, i)
    if c == '"' {
      i = i + 1
      while i < n {
        let ch = ch_at(text, i)
        i = i + 1
        if ch == '"' {
          break
        }
      }
    } else if c == '!' {
      let mut j = i - 1
      while j >= 0 && ch_at(text, j) == ' ' {
        j = j - 1
      }
      let mut error_literal = false
      if j >= 0 {
        let mut k = j
        while k >= 0 &&
              (is_ascii_letter(ch_at(text, k)) || ch_at(text, k) == '.') {
          k = k - 1
        }
        if k >= 0 && ch_at(text, k) == '#' {
          error_literal = true
        }
      }
      if !error_literal {
        return true
      }
      i = i + 1
    } else {
      i = i + 1
    }
  }
  false
}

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
  let sb = StringBuilder(capacity=s.length() + 4)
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
fn md_cell(s : String) -> String {
  let sb = StringBuilder(capacity=s.length() + 4)
  for c in s {
    if c == '|' {
      sb.write_string("\\|")
    } else if c == '\n' || c == '\r' {
      sb.write_char(' ')
    } else {
      sb.write_char(c)
    }
  }
  sb.to_string()
}

///|
fn json_escape(s : String) -> String {
  let sb = StringBuilder(capacity=s.length() + 4)
  for c in s {
    if c == '"' {
      sb.write_string("\\\"")
    } else if c == '\\' {
      sb.write_string("\\\\")
    } else if c == '\n' {
      sb.write_string("\\n")
    } else if c == '\r' {
      sb.write_string("\\r")
    } else if c == '\t' {
      sb.write_string("\\t")
    } else {
      sb.write_char(c)
    }
  }
  sb.to_string()
}
