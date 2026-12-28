// Small, dependency-free helpers shared by the whole engine.
//
// Two deliberate choices live in this file:
//   1. No floating point printing from the standard library. The engine must be
//      able to explain every digit it prints, on every backend, so `fmt_num`
//      is implemented by hand.
//   2. No string concatenation operator. JSON is assembled through tiny builder
//      helpers so that escaping is uniform.

///|
/// Safe character access. MoonBit indexes strings as UTF-16 code units, so the
/// engine funnels every access through this helper and works on `Char`.
fn ch_at(s : String, i : Int32) -> Char {
  if i < 0 || i >= s.length() {
    return ' '
  }
  match s[i].to_char() {
    Some(c) => c
    None => '?'
  }
}

///|
fn is_digit(c : Char) -> Bool {
  c >= '0' && c <= '9'
}

///|
fn is_alpha(c : Char) -> Bool {
  (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z')
}

///|
fn is_alnum(c : Char) -> Bool {
  is_alpha(c) || is_digit(c)
}

///|
fn is_space(c : Char) -> Bool {
  c == ' ' || c == '\t' || c == '\n' || c == '\r'
}

///|
fn upper_of(c : Char) -> Char {
  c.to_ascii_uppercase()
}

///|
fn upper_string(s : String) -> String {
  let n = s.length()
  let mut i = 0
  let mut need = false
  // Already upper-case (the common case for function names and addresses):
  // return the input instead of rebuilding an identical string.
  while i < n {
    let u = s[i]
    if u >= 'a' && u <= 'z' {
      need = true
      i = n
    } else {
      i = i + 1
    }
  }
  if !need {
    return s
  }
  let sb = StringBuilder(capacity=n)
  for c in s {
    sb.write_char(c.to_ascii_uppercase())
  }
  sb.to_string()
}

///|
/// ASCII case-insensitive substring test without building a folded copy of
/// `hay`. `needle` must already be lower-case (as `map_case(needle, false)`).
fn contains_ci(hay : String, needle : String) -> Bool {
  let n = hay.length()
  let m = needle.length()
  if m == 0 {
    return true
  }
  if m > n {
    return false
  }
  let last = n - m
  let mut i = 0
  while i <= last {
    let mut k = 0
    let mut ok = true
    while k < m && ok {
      let c = hay[i + k]
      let folded = if c >= 'A' && c <= 'Z' { c + 32 } else { c }
      if folded != needle[k] {
        ok = false
      }
      k = k + 1
    }
    if ok {
      return true
    }
    i = i + 1
  }
  false
}

///|
fn digit_value(c : Char) -> Int32 {
  let d = c.to_int() - '0'.to_int()
  if d >= 0 && d <= 9 {
    d
  } else {
    0
  }
}

///|
fn digit_char(d : Int32) -> Char {
  if d >= 0 && d <= 9 {
    match "0123456789"[d].to_char() {
      Some(c) => c
      None => '0'
    }
  } else {
    '0'
  }
}

///|
fn floor_pos(x : Double) -> Int32 {
  // Precondition: 0.0 <= x < 1e9, so the cast stays inside Int32 range.
  x.to_int()
}

///|
fn write_fmt_exp(sb : StringBuilder, a : Double, neg : Bool) -> Unit {
  if neg {
    sb.write_char('-')
  }
  let mut mant = a
  let mut exp = 0
  while mant >= 10.0 {
    mant = mant / 10.0
    exp = exp + 1
  }
  while mant < 1.0 && mant > 0.0 {
    mant = mant * 10.0
    exp = exp - 1
  }
  let scaled = (mant * 1000000.0 + 0.5).to_int()
  let whole = scaled / 1000000
  let frac = scaled % 1000000
  sb.write_object(whole)
  if frac > 0 {
    sb.write_char('.')
    let mut pow = 100000
    while pow > 0 {
      sb.write_char(digit_char(frac / pow % 10))
      pow = pow / 10
    }
  }
  sb.write_char('e')
  sb.write_object(exp)
}

///|
/// Writes `d` straight into `sb`: at most 6 fractional digits, trailing zeros
/// trimmed, exponent form outside `[1e-6, 1e9)`. Callers that need the value
/// inside a larger string (CONCAT, trace CSV, JSON) avoid the intermediate
/// String allocation.
fn write_fmt_num(sb : StringBuilder, d : Double) -> Unit {
  if d != d {
    sb.write_string("NaN")
    return
  }
  let neg = d < 0.0
  let a = if neg { 0.0 - d } else { d }
  // Only a real infinity prints as `inf`: 1.0000000000000002e308 is a legal
  // double and has to keep its exponent form.
  if a * 0.0 != 0.0 {
    sb.write_string(if neg { "-inf" } else { "inf" })
    return
  }
  if a >= 1.0e9 || (a > 0.0 && a < 1.0e-6) {
    write_fmt_exp(sb, a, neg)
    return
  }
  let ip = floor_pos(a)
  let ip_d = ip.to_double()
  let mut whole = ip
  let mut frac = 0
  if a != ip_d {
    frac = ((a - ip_d) * 1000000.0 + 0.5).to_int()
    if frac >= 1000000 {
      whole = whole + 1
      frac = frac - 1000000
    }
  }
  if neg && (whole > 0 || frac > 0) {
    sb.write_char('-')
  }
  if whole == 0 {
    sb.write_char('0')
  } else {
    // Descending divisor instead of an Array[Int32] of reversed digits;
    // starting at 1 means small integers (the common cell value) pay no
    // leading-zero search at all.
    let mut div = 1
    while div <= 100000000 && div * 10 <= whole {
      div = div * 10
    }
    let mut q = whole
    while div > 0 {
      let dg = q / div
      sb.write_char(digit_char(dg))
      q = q - dg * div
      div = div / 10
    }
  }
  if frac > 0 {
    sb.write_char('.')
    let mut pow = 100000
    let mut pending = frac
    while pending > 0 {
      let d2 = pending / pow % 10
      sb.write_char(digit_char(d2))
      pending = pending - d2 * pow
      pow = pow / 10
    }
  }
}

///|
/// Deterministic decimal rendering: at most 6 fractional digits, trailing zeros
/// trimmed. Magnitudes outside `[1e-6, 1e9)` fall back to a compact exponent
/// form so no digit is invented.
pub fn fmt_num(d : Double) -> String {
  let sb = StringBuilder(capacity=16)
  write_fmt_num(sb, d)
  sb.to_string()
}

///|
/// Strict decimal parser: `123`, `-1.5`, `.5`, `2.` are accepted, everything
/// else yields `None`. No exponent notation, which keeps scanning trivial.
pub fn parse_num(s : String) -> Double? {
  let n = s.length()
  if n == 0 {
    return None
  }
  let mut i = 0
  let mut neg = false
  let c0 = ch_at(s, 0)
  if c0 == '-' {
    neg = true
    i = 1
  } else if c0 == '+' {
    i = 1
  }
  let mut int_part = 0.0
  let mut any = false
  let mut c = ch_at(s, i)
  while i < n && is_digit(c) {
    int_part = int_part * 10.0 + digit_value(c).to_double()
    any = true
    i = i + 1
    c = ch_at(s, i)
  }
  let mut frac_part = 0.0
  let mut scale = 1.0
  if i < n && c == '.' {
    i = i + 1
    c = ch_at(s, i)
    while i < n && is_digit(c) {
      frac_part = frac_part * 10.0 + digit_value(c).to_double()
      scale = scale * 10.0
      any = true
      i = i + 1
      c = ch_at(s, i)
    }
  }
  if !any {
    return None
  }
  let mut exp = 0
  if i < n && (c == 'e' || c == 'E') {
    i = i + 1
    c = ch_at(s, i)
    let mut exp_neg = false
    if i < n && c == '-' {
      exp_neg = true
      i = i + 1
      c = ch_at(s, i)
    } else if i < n && c == '+' {
      i = i + 1
      c = ch_at(s, i)
    }
    let mut digit_count = 0
    let mut value = 0
    while i < n && is_digit(c) {
      value = value * 10 + digit_value(c)
      digit_count = digit_count + 1
      i = i + 1
      c = ch_at(s, i)
    }
    if digit_count == 0 {
      return None
    }
    exp = if exp_neg { 0 - value } else { value }
  }
  if i != n {
    return None
  }
  let v = scale10(int_part + frac_part / scale, exp)
  // A literal that scales past the double range becomes text rather than an
  // infinity the sheet would then have to render. Infinity times zero is NaN.
  if v * 0.0 != 0.0 {
    return None
  }
  if neg {
    Some(0.0 - v)
  } else {
    Some(v)
  }
}

///|
/// Multiplies by 10^exp in chunks of 1e22 — the largest power of ten a double
/// holds exactly — so `1e308` comes back as `1e308` instead of a value one ulp
/// away from it.
fn scale10(v : Double, exp : Int32) -> Double {
  let mut r = v
  let mut k = exp
  let chunk = 1.0e22
  while k >= 22 {
    r = r * chunk
    k = k - 22
  }
  while k > 0 {
    r = r * 10.0
    k = k - 1
  }
  while k <= -22 {
    r = r / chunk
    k = k + 22
  }
  while k < 0 {
    r = r / 10.0
    k = k + 1
  }
  r
}

///|
fn word_eq_ci(s : String, upper : String) -> Bool {
  let n = s.length()
  if n != upper.length() {
    return false
  }
  let mut i = 0
  while i < n {
    if ch_at(s, i).to_ascii_uppercase() != ch_at(upper, i) {
      return false
    }
    i = i + 1
  }
  true
}

///|
fn is_true_word(s : String) -> Bool {
  word_eq_ci(s, "TRUE")
}

///|
fn is_false_word(s : String) -> Bool {
  word_eq_ci(s, "FALSE")
}

///|
/// Minimal JSON string escaping. The protocol only carries ASCII cell
/// references, formula text and error codes, but escaping keeps it honest.
fn write_json_string(sb : StringBuilder, s : String) -> Unit {
  sb.write_char('"')
  let n = s.length()
  let mut start = 0
  let mut i = 0
  while i < n {
    let u = s[i]
    if u == '"' || u == '\\' || u < ' ' {
      if i > start {
        sb.write_substring(s, start, i - start)
      }
      if u == '"' {
        sb.write_string("\\\"")
      } else if u == '\\' {
        sb.write_string("\\\\")
      } else if u == '\n' {
        sb.write_string("\\n")
      } else if u == '\r' {
        sb.write_string("\\r")
      } else if u == '\t' {
        sb.write_string("\\t")
      } else {
        // JSON requires every other C0 control character to be escaped; a raw
        // 0x01 in a cell's text would otherwise make the whole response invalid.
        let v = u.to_int()
        let hex = "0123456789abcdef"
        sb.write_string("\\u00")
        sb.write_char(nth_char(hex, (v >> 4) & 15))
        sb.write_char(nth_char(hex, v & 15))
      }
      start = i + 1
    }
    i = i + 1
  }
  if start < n {
    sb.write_substring(s, start, n - start)
  }
  sb.write_char('"')
}

///|
/// One lower-case hex digit, bounds-safe for the `write_json_string` escapes.
fn nth_char(s : String, i : Int32) -> Char {
  if i >= 0 && i < s.length() {
    match s.get_char(i) {
      Some(c) => c
      None => '0'
    }
  } else {
    '0'
  }
}

///|
test "fmt_num basics" {
  assert_eq(fmt_num(0.0), "0")
  assert_eq(fmt_num(1.0), "1")
  assert_eq(fmt_num(1.5), "1.5")
  assert_eq(fmt_num(-2.25), "-2.25")
  assert_eq(fmt_num(1234.0), "1234")
  assert_eq(fmt_num(0.1 + 0.2), "0.3")
  assert_eq(fmt_num(1000000000.0), "1e9")
}

///|
test "parse_num basics" {
  assert_eq(parse_num("12"), Some(12.0))
  assert_eq(parse_num("-1.5"), Some(-1.5))
  assert_eq(parse_num(".5"), Some(0.5))
  assert_eq(parse_num("2."), Some(2.0))
  assert_eq(parse_num("1a"), None)
  assert_eq(parse_num(""), None)
}

///|
test "upper and json" {
  assert_eq(upper_string("Sum"), "SUM")
  assert_eq(upper_string("a1"), "A1")
  let sb = StringBuilder()
  write_json_string(sb, "a\"b")
  assert_eq(sb.to_string(), "\"a\\\"b\"")
  let sb2 = StringBuilder()
  write_json_string(sb2, "a\nb")
  assert_eq(sb2.to_string(), "\"a\\nb\"")
  let sb3 = StringBuilder()
  write_json_string(sb3, "a\u{1}b\u{1f}c")
  assert_eq(sb3.to_string(), "\"a\\u0001b\\u001fc\"")
}

///|
/// The formatter is hand-written (see ADR-0007), so the inverse has to be checked:
/// a value that prints and does not parse back is a silent data corruption.
test "fmt_num and parse_num round trip" {
  // Everyday magnitudes come back bit for bit.
  for x in [0.0, 1.0, -1.5, 0.1, 1234.5, 1.0e9] {
    let back = parse_num(fmt_num(x))
    if !(back is Some(v) && v == x) {
      fail("fmt_num = [\{fmt_num(x)}] does not read back as the same value")
    }
  }
  // The extremes go through the exponent form, where the double that comes back
  // can be one ulp off; what has to hold is that it still prints the same.
  for x in [1.0e308, -1.0e308, 1.0e-7, 1.0e-300] {
    let text = fmt_num(x)
    let back = parse_num(text)
    if !(back is Some(v) && fmt_num(v) == text) {
      fail("[\{text}] does not read back as the same text")
    }
  }
}
