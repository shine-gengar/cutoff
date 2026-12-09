// Property tests for the hand-written number codec (ADR-0007). `fmt_num` is a
// display formatter, so the invariant is not always "the same double" — for very
// large and very small magnitudes a round trip may land one ulp away. What must
// hold is that whatever it prints reads back and prints the same text again.

///|
test "three-decimal numbers round trip exactly" {
  let g = new_rng(7)
  for _ in 0..<200 {
    let k = rng_range(g, 2000000) - 1000000
    let x = k.to_double() / 1000.0
    let back = parse_num(fmt_num(x))
    if !(back is Some(v) && v == x) {
      fail("[\{fmt_num(x)}] does not read back as the same value")
    }
  }
}

///|
test "exponent magnitudes keep their text" {
  let g = new_rng(11)
  for _ in 0..<120 {
    let mantissa = (rng_range(g, 900) + 1).to_double()
    let exp = rng_range(g, 60) - 30
    let x = scale10(mantissa, exp)
    if x == 0.0 {
      continue
    }
    let text = fmt_num(x)
    let back = parse_num(text)
    if !(back is Some(v) && fmt_num(v) == text) {
      fail("[\{text}] does not read back as the same text")
    }
  }
}

///|
test "garbage is rejected, exponent forms are not" {
  for
    bad in ["", "-", "+", ".", "1e", "1e+", "1e-", "1.2.3", "1 2", "abc", "--1"] {
    assert_true(parse_num(bad) is None)
  }
  for good in ["1e9", "1E308", "-1e-3", ".5", "2.", "+3", "0e0"] {
    assert_true(parse_num(good) is Some(_))
  }
  // Overflow becomes text rather than an infinity the sheet would have to render.
  assert_true(parse_num("1e400") is None)
}
