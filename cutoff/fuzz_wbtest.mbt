// Deterministic fuzz tests.
//
// The parser is the only part of the engine that takes arbitrary text from a
// user, so it must never panic: every string either parses or comes back as a
// ParseError carrying a position. The input generator is a fixed-seed xorshift,
// so a failure is reproducible from the seed (each assertion message says which
// iteration and which string produced it).
//
// What this covers that the differential test does not: the differential test
// feeds well-formed formulas and compares values; this one feeds garbage and
// checks that nothing crashes.

///|
fn fuzz_next(seed : Int32) -> Int32 {
  let mut x = seed
  x = x ^ (x << 13)
  x = x ^ (x >> 17)
  x = x ^ (x << 5)
  x & 0x7fffffff
}

///|
fn fuzz_alphabet() -> Array[String] {
  [
    "=", "(", ")", "+", "-", "*", "/", ",", ":", "A", "B", "1", "2", "9", "$", "%",
    "\"", " ", "SUM", "IF", "&", "'", ".", "\t", "<", ">",
  ]
}

///|
/// Returns the next seed and a random string built from `chars`.
fn fuzz_string(seed : Int32, chars : Array[String]) -> (Int32, String) {
  let mut s = seed
  s = fuzz_next(s)
  let len = s % 24
  let sb = StringBuilder()
  let mut i = 0
  while i < len {
    s = fuzz_next(s)
    sb.write_string(chars[(s % chars.length()).to_int()])
    i = i + 1
  }
  (s, sb.to_string())
}

///|
test "random strings never panic the parser or the evaluator" {
  let chars = fuzz_alphabet()
  let mut seed = 12345
  for i in 0..<100000 {
    let pair = fuzz_string(seed, chars)
    seed = pair.0
    let text = pair.1
    match parse_formula(text) {
      Ok(ast) => {
        // Anything the parser accepts must be evaluable. The values array is
        // deliberately small so out-of-range references hit the bounds checks.
        let values : Array[Value] = Array::make(12, VBlank)
        ignore(eval_ast(ast, values, 4))
      }
      Err(e) => {
        // A rejection still has to report where it gave up.
        assert_true(
          parse_error_pos(e) >= 0,
          msg="iteration \{i}: negative error position",
        )
        assert_true(
          parse_error_msg(e).length() > 0,
          msg="iteration \{i}: empty error message",
        )
      }
    }
    // Cell names are parsed from the same user text on the bulk path.
    ignore(parse_cell_name(text))
  }
}

///|
test "random formulas survive a full install and recalculation" {
  let sheet = new_sheet(6, 6)
  let chars = fuzz_alphabet()
  let mut seed = 777
  for i in 0..<300 {
    let pair = fuzz_string(seed, chars)
    seed = pair.0
    // Writing arbitrary text must leave the sheet in a consistent state: either
    // a value or a parse error propagated to the cell, never a crash.
    ignore(set_cell(sheet, 1, 1, pair.1))
    let report = recompute_all(sheet)
    assert_true(
      report.changed >= 0 && report.visited >= 0,
      msg="iteration \{i}: negative counters for \{pair.1}",
    )
  }
}

///|
test "deep parenthesis nesting is bounded" {
  // Recursive descent on hostile input is the classic stack overflow. Either the
  // parser rejects the depth or it parses it, but it must not recurse until the
  // stack dies.
  let depth = 2000
  let sb = StringBuilder()
  sb.write_string("=")
  for _ in 0..<depth {
    sb.write_string("(")
  }
  sb.write_string("1")
  for _ in 0..<depth {
    sb.write_string(")")
  }
  let text = sb.to_string()
  match parse_formula(text) {
    Ok(ast) => {
      let values : Array[Value] = Array::make(4, VBlank)
      ignore(eval_ast(ast, values, 2))
    }
    Err(e) => assert_true(parse_error_pos(e) >= 0)
  }
}

///|
test "long reference chains in one formula stay linear" {
  // A single formula referencing many cells should not blow up the parser: this
  // is the shape a pasted SUM would take.
  let sb = StringBuilder()
  sb.write_string("=A1")
  for i in 1..<500 {
    sb.write_string("+A\{i + 1}")
  }
  let text = sb.to_string()
  match parse_formula(text) {
    Ok(ast) => {
      // One column, 500 rows: A1..A500 is the whole sheet, so every reference
      // is in range. (cols=500 would make it 500 columns of a single row.)
      let values : Array[Value] = Array::make(500, VNum(1.0))
      // A1..A500, every one of them 1.0: five hundred terms, not four hundred
      // and ninety-nine.
      let got = eval_ast(ast, values, 1)
      assert_true(value_eq(got, VNum(500.0)), msg="got \{value_json(got)}")
    }
    Err(_) => fail("a 500-term sum should parse")
  }
}
