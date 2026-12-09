// Cell addressing: A1 <-> (column, row). Columns are 0-based, rows are 0-based
// internally and 1-based in the user facing name.

///|
fn letter_value(c : Char) -> Int32 {
  let upper = "ABCDEFGHIJKLMNOPQRSTUVWXYZ"
  let mut i = 0
  while i < 26 {
    if ch_at(upper, i) == c {
      return i
    }
    i = i + 1
  }
  -1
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
/// Column index to letters: 0 is `A`, 25 is `Z`, 26 is `AA`.
pub fn letters_of_col(col : Int32) -> String {
  let upper = "ABCDEFGHIJKLMNOPQRSTUVWXYZ"
  if col < 0 {
    return "#"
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
  sb.to_string()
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
  let letters = letters_of_col(col)
  let num = row + 1
  let sb = StringBuilder()
  sb.write_string(letters)
  sb.write_string("\{num}")
  sb.to_string()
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
  assert_eq(letters_of_col(27), "AB")
}
