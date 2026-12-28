// Cell addressing: A1 <-> (column, row). Columns are 0-based, rows are 0-based
// internally and 1-based in the user facing name.

///|
fn letter_value(c : Char) -> Int32 {
  let v = c.to_int() - 'A'.to_int()
  if v >= 0 && v <= 25 {
    v
  } else {
    -1
  }
}

///|
/// "A" -> 0, "Z" -> 25, "AA" -> 26, "AB" -> 27.
pub fn col_of_letters(s : String) -> Int32? {
  if s.length() == 0 {
    return None
  }
  let mut acc = 0
  for c in s {
    let v = letter_value(c)
    if v < 0 {
      return None
    }
    acc = acc * 26 + v + 1
  }
  Some(acc - 1)
}

///|
/// Column index to letters: 0 is `A`, 25 is `Z`, 26 is `AA`; negative indices
/// have no column name and return `None`, mirroring `col_of_letters`.
pub fn letters_of_col(col : Int32) -> String? {
  let upper = "ABCDEFGHIJKLMNOPQRSTUVWXYZ"
  if col < 0 {
    return None
  }
  let digits : Array[Char] = []
  let mut n = col + 1
  while n > 0 {
    let rem = (n - 1) % 26
    digits.push(ch_at(upper, rem))
    n = (n - 1) / 26
  }
  let sb = StringBuilder()
  let mut i = digits.length() - 1
  while i >= 0 {
    sb.write_char(digits[i])
    i = i - 1
  }
  Some(sb.to_string())
}

///|
/// `B12` becomes `(1, 11)`. Returns `None` for anything that is not one cell address.
pub fn parse_cell_name(s : String) -> (Int32, Int32)? {
  let n = s.length()
  let mut i = 0
  while i < n && is_alpha(ch_at(s, i)) {
    i = i + 1
  }
  if i == 0 || i == n {
    return None
  }
  let letters = s[0:i].to_owned()
  match col_of_letters(letters) {
    None => None
    Some(col) => {
      let mut row = 0
      while i < n {
        let c = ch_at(s, i)
        if !is_digit(c) {
          return None
        }
        row = row * 10 + digit_value(c)
        i = i + 1
      }
      if row <= 0 {
        return None
      }
      Some((col, row - 1))
    }
  }
}

///|
/// `(1, 11)` becomes `B12`; the inverse of `parse_cell_name`.
pub fn cell_name(col : Int32, row : Int32) -> String {
  let sb = StringBuilder()
  write_cell_name(sb, col, row)
  sb.to_string()
}

///|
/// Writes `B12` straight into a builder, without the intermediate letters and
/// number strings `cell_name` allocates. Columns are clamped to 65535, so four
/// base-26 digits cover every address the engine can produce.
fn write_cell_name(sb : StringBuilder, col : Int32, row : Int32) -> Unit {
  let upper = "ABCDEFGHIJKLMNOPQRSTUVWXYZ"
  if col < 0 {
    sb.write_char('#')
  } else {
    let mut n = col + 1
    let mut d0 = 0
    let mut d1 = 0
    let mut d2 = 0
    let mut d3 = 0
    let mut len = 0
    while n > 0 {
      let r = (n - 1) % 26
      if len == 0 {
        d0 = r
      } else if len == 1 {
        d1 = r
      } else if len == 2 {
        d2 = r
      } else {
        d3 = r
      }
      n = (n - 1) / 26
      len = len + 1
    }
    if len >= 4 {
      sb.write_char(ch_at(upper, d3))
    }
    if len >= 3 {
      sb.write_char(ch_at(upper, d2))
    }
    if len >= 2 {
      sb.write_char(ch_at(upper, d1))
    }
    sb.write_char(ch_at(upper, d0))
  }
  sb.write_object(row + 1)
}

///|
/// Moves every cell reference in a formula by `(dcol, drow)`: what a fill handle
/// does when it drags `=A1*2` one row down into `=A2*2`.
///
/// Literals are returned untouched, and so is any text that does not start with
/// `=`. Inside a formula the scan copies string literals verbatim — `"A1"` is
/// data, not a reference — and then treats exactly the lexer's idea of a name
/// (`letters`, digits, `_`, `.`) as a candidate, so a token only shifts when
/// `parse_cell_name` accepts it. That is why `A1.5` survives: the lexer reads it
/// as one name and the parser rejects it as an address too. `1E5` is the other
/// side of the same rule — the lexer sees the number `1` and then the name `E5`,
/// so it shifts, which is consistent with how the engine already reads it.
///
/// A reference that would leave the sheet becomes `#REF!`, which is Excel's own
/// text. Our parser has no error literal, so the engine surfaces it as `#PARSE!`
/// — a known rough edge, written down here instead of being silent.
pub fn shift_formula(text : String, dcol : Int32, drow : Int32) -> String {
  if text.length() == 0 || ch_at(text, 0) != '=' {
    return text
  }
  let n = text.length()
  let sb = StringBuilder()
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
    } else if is_alpha(c) || c == '_' {
      let start = i
      while i < n &&
            (
              is_alnum(ch_at(text, i)) ||
              ch_at(text, i) == '_' ||
              ch_at(text, i) == '.'
            ) {
        i = i + 1
      }
      let token = text[start:i].to_owned()
      match parse_cell_name(token) {
        Some(pos) => {
          let col = pos.0 + dcol
          let row = pos.1 + drow
          if col < 0 || row < 0 {
            sb.write_string("#REF!")
          } else {
            sb.write_string(cell_name(col, row))
          }
        }
        None => sb.write_string(token)
      }
    } else {
      sb.write_char(c)
      i = i + 1
    }
  }
  sb.to_string()
}

///|
test "shift_formula moves refs and leaves data alone" {
  assert_eq(shift_formula("=A1*2", 0, 1), "=A2*2")
  assert_eq(shift_formula("=SUM(A1:B3)", 1, 0), "=SUM(B1:C3)")
  assert_eq(shift_formula("=A1+B1", 0, 2), "=A3+B3")
  // Not a formula: the text stays exactly as typed.
  assert_eq(shift_formula("A1", 0, 1), "A1")
  assert_eq(shift_formula("", 1, 1), "")
  // A reference inside a string literal is data.
  assert_eq(shift_formula("=\"A1\"&A2", 0, 1), "=\"A1\"&A3")
  // Not cell addresses to the parser, so not shifted.
  assert_eq(shift_formula("=A1.5", 0, 1), "=A1.5")
  // A name token is a reference exactly when the parser says so: the lexer reads
  // `1E5` as the number 1 followed by the name E5, and so does this scan.
  assert_eq(shift_formula("=1E5", 0, 1), "=1E6")
  // Leaving the sheet from the top row is Excel's #REF!.
  assert_eq(shift_formula("=A1", 0, -1), "=#REF!")
  assert_eq(shift_formula("=A1", -1, 0), "=#REF!")
  // Growth past Z is still a valid name; the engine bounds-checks at eval.
  assert_eq(shift_formula("=Z1", 1, 0), "=AA1")
}

///|
test "cell addressing" {
  assert_eq(parse_cell_name("A1"), Some((0, 0)))
  assert_eq(parse_cell_name("B3"), Some((1, 2)))
  assert_eq(parse_cell_name("AA10"), Some((26, 9)))
  assert_eq(parse_cell_name("A0"), None)
  assert_eq(parse_cell_name("1A"), None)
  assert_eq(parse_cell_name("A"), None)
  assert_eq(cell_name(0, 0), "A1")
  assert_eq(cell_name(26, 9), "AA10")
  assert_eq(letters_of_col(0), Some("A"))
  assert_eq(letters_of_col(27), Some("AB"))
  assert_eq(letters_of_col(-1), None)
  assert_eq(col_of_letters("ABC"), Some(730))
  assert_eq(letters_of_col(730), Some("ABC"))
}
