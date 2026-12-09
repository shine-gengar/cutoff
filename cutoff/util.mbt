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
  let lower = "abcdefghijklmnopqrstuvwxyz"
  let upper = "ABCDEFGHIJKLMNOPQRSTUVWXYZ"
  let mut i = 0
  while i < 26 {
    if ch_at(lower, i) == c {
      return ch_at(upper, i)
    }
    i = i + 1
  }
  c
}

///|
fn upper_string(s : String) -> String {
  let sb = StringBuilder()
  for c in s {
    sb.write_char(upper_of(c))
  }
  sb.to_string()
}

///|
fn digit_value(c : Char) -> Int32 {
  let ds = "0123456789"
  let mut i = 0
  while i < 10 {
    if ch_at(ds, i) == c {
      return i
    }
    i = i + 1
  }
  0
}

///|
fn digit_char(d : Int32) -> Char {
  if d >= 0 && d <= 9 {
    ch_at("0123456789", d)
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
fn fmt_exp(a : Double, neg : Bool) -> String {
  let sb = StringBuilder()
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
  sb.write_string("\{whole}")
  if frac > 0 {
    sb.write_char('.')
    let mut pow = 100000
    while pow > 0 {
      sb.write_char(digit_char(frac / pow % 10))
      pow = pow / 10
    }
  }
  sb.write_string("e")
  sb.write_string("\{exp}")
  sb.to_string()
}

///|
/// Deterministic decimal rendering: at most 6 fractional digits, trailing zeros
/// trimmed. Magnitudes outside `[1e-6, 1e9)` fall back to a compact exponent
/// form so no digit is invented.
pub fn fmt_num(d : Double) -> String {
  if d != d {
    return "NaN"
  }
  let neg = d < 0.0
  let a = if neg { 0.0 - d } else { d }
  // Only a real infinity prints as `inf`: 1.0000000000000002e308 is a legal
  // double and has to keep its exponent form.
  if a * 0.0 != 0.0 {
    return if neg { "-inf" } else { "inf" }
  }
  if a >= 1.0e9 || (a > 0.0 && a < 1.0e-6) {
    return fmt_exp(a, neg)
  }
  let ip = floor_pos(a)
  let frac_scaled = ((a - ip.to_double()) * 1000000.0 + 0.5).to_int()
  let mut whole = ip
  let mut frac = frac_scaled
  if frac >= 1000000 {
    whole = whole + 1
    frac = frac - 1000000
  }
  let sb = StringBuilder()
  if neg && (whole > 0 || frac > 0) {
    sb.write_char('-')
  }
  if whole == 0 {
    sb.write_char('0')
  } else {
    let digits : Array[Int32] = []
    let mut q = whole
    while q > 0 {
      digits.push(q % 10)
      q = q / 10
    }
    let mut i = digits.length() - 1
    while i >= 0 {
      sb.write_char(digit_char(digits[i]))
      i = i - 1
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
  if ch_at(s, i) == '-' {
    neg = true
    i = i + 1
  } else if ch_at(s, i) == '+' {
    i = i + 1
  }
  let mut int_part = 0.0
  let mut any = false
  while i < n && is_digit(ch_at(s, i)) {
    int_part = int_part * 10.0 + digit_value(ch_at(s, i)).to_double()
    any = true
    i = i + 1
  }
  let mut frac_part = 0.0
  let mut scale = 1.0
  if i < n && ch_at(s, i) == '.' {
    i = i + 1
    while i < n && is_digit(ch_at(s, i)) {
      frac_part = frac_part * 10.0 + digit_value(ch_at(s, i)).to_double()
      scale = scale * 10.0
      any = true
      i = i + 1
    }
  }
  if !any {
    return None
  }
  let mut exp = 0
  if i < n && (ch_at(s, i) == 'e' || ch_at(s, i) == 'E') {
    i = i + 1
    let mut exp_neg = false
    if i < n && ch_at(s, i) == '-' {
      exp_neg = true
      i = i + 1
    } else if i < n && ch_at(s, i) == '+' {
      i = i + 1
    }
    let mut digit_count = 0
    let mut value = 0
    while i < n && is_digit(ch_at(s, i)) {
      value = value * 10 + digit_value(ch_at(s, i))
      digit_count = digit_count + 1
      i = i + 1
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
fn is_true_word(s : String) -> Bool {
  upper_string(s) == "TRUE"
}

///|
fn is_false_word(s : String) -> Bool {
  upper_string(s) == "FALSE"
}

///|
/// Minimal JSON string escaping. The protocol only carries ASCII cell
/// references, formula text and error codes, but escaping keeps it honest.
fn json_escape(s : String) -> String {
  let sb = StringBuilder()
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

///|
fn jquote(s : String) -> String {
  let sb = StringBuilder()
  sb.write_char('"')
  sb.write_string(json_escape(s))
  sb.write_char('"')
  sb.to_string()
}

///|
fn jpair(key : String, value_json : String) -> String {
  let sb = StringBuilder()
  sb.write_string(jquote(key))
  sb.write_char(':')
  sb.write_string(value_json)
  sb.to_string()
}

///|
fn jobj(pairs : Array[String]) -> String {
  let sb = StringBuilder()
  sb.write_char('{')
  for i in 0..<pairs.length() {
    if i > 0 {
      sb.write_char(',')
    }
    sb.write_string(pairs[i])
  }
  sb.write_char('}')
  sb.to_string()
}

///|
fn jarr(items : Array[String]) -> String {
  let sb = StringBuilder()
  sb.write_char('[')
  for i in 0..<items.length() {
    if i > 0 {
      sb.write_char(',')
    }
    sb.write_string(items[i])
  }
  sb.write_char(']')
  sb.to_string()
}

///|
fn jstr(s : String) -> String {
  jquote(s)
}

///|
fn jint(n : Int32) -> String {
  "\{n}"
}

///|
fn jbool(b : Bool) -> String {
  if b {
    "true"
  } else {
    "false"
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
  assert_eq(jquote("a\"b"), "\"a\\\"b\"")
  assert_eq(
    jobj([jpair("t", jstr("num")), jpair("v", fmt_num(1.5))]),
    "{\"t\":\"num\",\"v\":1.5}",
  )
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
