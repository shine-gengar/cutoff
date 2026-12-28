// Named ranges: a name is a rectangle with a word for it.
//
// `=SUM(预算)` works because the name is replaced by the rectangle's A1 text
// *before* the parser runs. From that point the cell holds exactly
// `=SUM(B2:D2)`, so the dependency graph, the cycle detector, the incremental
// sweep and `prov` need to know nothing about names at all. The price is that
// defining or removing a name has to re-install the cells that mention it —
// paid once per name edit, not once per cell edit.

///|
/// A name and the rectangle it stands for. Both corners are normalised when the
/// name is defined, so every consumer can assume `c1 <= c2` and `r1 <= r2`.
pub struct NamedRange {
  name : String
  c1 : Int32
  r1 : Int32
  c2 : Int32
  r2 : Int32
}

///|
/// Why a name was refused, as data rather than a sentence: the console points at
/// the rule that failed, and a test can assert the rule instead of the wording.
pub suberror NameError {
  EmptyName
  TooLong
  BadNameChar(String)
  LooksLikeACell(String)
  Reserved(String)
  NameExists(String)
}

///|
const NAME_MAX : Int32 = 32

///|
pub fn name_error_msg(e : NameError) -> String {
  match e {
    EmptyName => "名称不能为空"
    TooLong => "名称太长（最多 \{NAME_MAX} 个字符）"
    BadNameChar(n) =>
      "「\{n}」只能由字母、数字、下划线组成，且不能以数字开头"
    LooksLikeACell(n) => "「\{n}」看起来是单元格引用，换一个"
    Reserved(n) => "「\{n}」是保留字"
    NameExists(n) =>
      "名称「\{n}」已经存在；先删除，或调用 redefine_name 显式覆盖"
  }
}

///|
pub fn NamedRange::label(self : NamedRange) -> String {
  if self.c1 == self.c2 && self.r1 == self.r2 {
    "\{self.name} = \{cell_name(self.c1, self.r1)}"
  } else {
    "\{self.name} = \{cell_name(self.c1, self.r1)}:\{cell_name(self.c2, self.r2)}"
  }
}

///|
fn is_name_start(c : Char) -> Bool {
  (c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') || c == '_' || c > '\u{7F}'
}

///|
fn is_name_char(c : Char) -> Bool {
  is_name_start(c) || (c >= '0' && c <= '9')
}

///|
/// The key a name is stored under: trimmed and upper-cased, so `Sales`, `sales`
/// and `SALES` are one name. Non-ASCII letters are left alone — Excel's names
/// are case-insensitive per script, and only ASCII has case here.
fn name_key(name : String) -> String {
  let trimmed : String = "\{name.trim()}"
  upper_string(trimmed)
}

///|
/// Checks a name without defining it: the console asks first so a bad name never
/// lands, and `set_name` asks again because it is the public entry point.
pub fn check_name(name : String) -> String raise NameError {
  let text : String = "\{name.trim()}"
  if text.length() == 0 {
    raise EmptyName
  }
  if text.length() > NAME_MAX {
    raise TooLong
  }
  let first = text.get_char(0).unwrap_or(' ')
  if !is_name_start(first) {
    raise BadNameChar(text)
  }
  let mut i = 1
  while i < text.length() {
    let c = text.get_char(i).unwrap_or(' ')
    if !is_name_char(c) {
      raise BadNameChar(text)
    }
    i = i + 1
  }
  match parse_cell_name(text) {
    Some(_) => raise LooksLikeACell(text)
    None =>
      if upper_string(text) == "TRUE" || upper_string(text) == "FALSE" {
        raise Reserved(upper_string(text))
      } else {
        upper_string(text)
      }
  }
}

///|
fn rect_text(rect : (Int32, Int32, Int32, Int32)) -> String {
  let (c1, r1, c2, r2) = rect
  if c1 == c2 && r1 == r2 {
    cell_name(c1, r1)
  } else {
    cell_name(c1, r1) + ":" + cell_name(c2, r2)
  }
}

///|
/// The formula text with every defined name replaced by its rectangle.
///
/// The scan is a tiny lexer rather than `String::replace`: a name inside a string
/// literal is text (`="预算"`), a name followed by `(` is a function call, and a
/// name that is only part of a longer word is not a name. Those three are exactly
/// the cases a plain replace gets wrong.
fn expand_names(sheet : Sheet, text : String) -> String {
  if sheet.names.length() == 0 {
    return text
  }
  let n = text.length()
  let sb = StringBuilder()
  let mut i = 0
  while i < n {
    let c = text.get_char(i).unwrap_or(' ')
    if c == '"' {
      // A string literal is copied whole, quotes included. `""` inside a literal
      // ends the run here and starts another one at the next quote, which copies
      // the same characters — the result is identical either way.
      sb.write_char(c)
      i = i + 1
      while i < n {
        let d = text.get_char(i).unwrap_or(' ')
        sb.write_char(d)
        i = i + 1
        if d == '"' {
          break
        }
      }
    } else if is_name_start(c) {
      let start = i
      while i < n && is_name_char(text.get_char(i).unwrap_or(' ')) {
        i = i + 1
      }
      let word : String = "\{text[start:i]}"
      let is_call = i < n && text.get_char(i).unwrap_or(' ') == '('
      let key = upper_string("\{word}")
      match sheet.names.get(key) {
        Some(rect) =>
          if is_call {
            sb.write_string(word)
          } else {
            sb.write_string(rect_text(rect))
          }
        None => sb.write_string(word)
      }
    } else {
      sb.write_char(c)
      i = i + 1
    }
  }
  sb.to_string()
}

///|
/// Whether `text` mentions the name (any case, as a whole word). Used to find the
/// cells that have to be re-installed after a name changes.
fn mentions_name(text : String, key : String) -> Bool {
  let n = text.length()
  let mut i = 0
  while i < n {
    let c = text.get_char(i).unwrap_or(' ')
    if c == '"' {
      i = i + 1
      while i < n {
        let d = text.get_char(i).unwrap_or(' ')
        i = i + 1
        if d == '"' {
          break
        }
      }
    } else if is_name_start(c) {
      let start = i
      while i < n && is_name_char(text.get_char(i).unwrap_or(' ')) {
        i = i + 1
      }
      if upper_string("\{text[start:i]}") == key {
        return true
      }
    } else {
      i = i + 1
    }
  }
  false
}

///|
fn clamp_rect(
  sheet : Sheet,
  c1 : Int32,
  r1 : Int32,
  c2 : Int32,
  r2 : Int32,
) -> (Int32, Int32, Int32, Int32) {
  let lo_c = if c1 < c2 { c1 } else { c2 }
  let hi_c = if c1 < c2 { c2 } else { c1 }
  let lo_r = if r1 < r2 { r1 } else { r2 }
  let hi_r = if r1 < r2 { r2 } else { r1 }
  let cc1 = if lo_c < 0 { 0 } else { lo_c }
  let cc2 = if hi_c >= sheet.cols { sheet.cols - 1 } else { hi_c }
  let rr1 = if lo_r < 0 { 0 } else { lo_r }
  let rr2 = if hi_r >= sheet.rows { sheet.rows - 1 } else { hi_r }
  (cc1, rr1, cc2, rr2)
}

///|
/// Defining a name re-installs every cell whose text mentions it and recalculates
/// from those. A name edit is rare; a cell edit is not, which is why the name
/// lookup stays out of the evaluation path entirely.
fn reinstall_name_users(sheet : Sheet, key : String) -> RecalcReport {
  let roots : Array[Int32] = []
  let limit = sheet.texts.length()
  for i in 0..<limit {
    let text = sheet.texts[i]
    if text.length() > 0 && mentions_name(text, key) {
      let col = i % sheet.cols
      let row = i / sheet.cols
      ignore(install_cell_cached(sheet, col, row, text))
      roots.push(i)
    }
  }
  if roots.length() > 0 {
    sweep(sheet, roots, false, "", 0, true)
  } else {
    empty_report()
  }
}

///|
/// Defines `name` over a rectangle. A name that already exists is refused with
/// `NameExists` instead of silently moving every formula that mentions it; use
/// `redefine_name` when moving an existing name is intentional. The rectangle
/// is clamped to the sheet: a name cannot point outside it, and clamping keeps
/// `=SUM(name)` answering with the cells that exist rather than `#REF!`.
pub fn set_name(
  sheet : Sheet,
  name : String,
  c1 : Int32,
  r1 : Int32,
  c2 : Int32,
  r2 : Int32,
) -> RecalcReport raise NameError {
  install_name(sheet, name, c1, r1, c2, r2, false)
}

///|
/// Explicitly defines or replaces `name` over a rectangle. Unlike `set_name`,
/// overwriting an existing name is allowed and named as an intentional move.
pub fn redefine_name(
  sheet : Sheet,
  name : String,
  c1 : Int32,
  r1 : Int32,
  c2 : Int32,
  r2 : Int32,
) -> RecalcReport raise NameError {
  install_name(sheet, name, c1, r1, c2, r2, true)
}

///|
fn install_name(
  sheet : Sheet,
  name : String,
  c1 : Int32,
  r1 : Int32,
  c2 : Int32,
  r2 : Int32,
  allow_replace : Bool,
) -> RecalcReport raise NameError {
  let key = check_name(name)
  if !allow_replace && sheet.names.contains(key) {
    raise NameExists(key)
  }
  let rect = clamp_rect(sheet, c1, r1, c2, r2)
  sheet.names[key] = rect
  reinstall_name_users(sheet, key)
}

///|
/// The report a name removal produced, if the name existed. `api` needs it so
/// the JSON protocol's `why` / `trace` see the same sweep; the public Bool
/// wrapper below keeps the old signature.
fn remove_name_report(sheet : Sheet, name : String) -> RecalcReport? {
  let key = name_key(name)
  match sheet.names.remove_and_get(key) {
    None => None
    Some(_) => Some(reinstall_name_users(sheet, key))
  }
}

///|
/// Removes a name. Cells that used it keep their text and become `#PARSE!`
/// again — the text now says `=SUM(预算)` and 预算 is not a reference, which is
/// the same answer Excel gives for a name it cannot find.
pub fn remove_name(sheet : Sheet, name : String) -> Bool {
  match remove_name_report(sheet, name) {
    Some(_) => true
    None => false
  }
}

///|
/// Every defined name, sorted by name so the console (and a test) sees a stable
/// order.
pub fn names_of(sheet : Sheet) -> Array[NamedRange] {
  let out : Array[NamedRange] = []
  for key, rect in sheet.names {
    out.push(NamedRange::{
      name: key,
      c1: rect.0,
      r1: rect.1,
      c2: rect.2,
      r2: rect.3,
    })
  }
  out.sort_by((a, b) => a.name.compare(b.name))
  out
}
