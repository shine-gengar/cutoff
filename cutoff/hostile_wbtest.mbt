// Hostile input: coordinates outside the sheet, text that is not a formula, text
// that is a broken formula, numbers that overflow. None of it may panic, and the
// sheet still has to agree with the naive implementation cell for cell — the same
// contract the random corpus test checks, with the knobs turned toward garbage.

///|
fn hostile_text(g : Rng) -> String {
  match rng_range(g, 10) {
    0 => ""
    1 => "="
    2 => "=A1"
    3 => "=SUM(A1:A8)"
    4 => "=1/0"
    5 => "=1e400"
    6 => "9999999999999999999999"
    7 => "=-A1"
    8 => "多字节文本\t制表符\n换行"
    _ => {
      // A short run of junk drawn from the characters a formula is made of.
      let sb = StringBuilder()
      for _ in 0..<8 {
        let k = rng_range(g, 6)
        sb.write_char(
          match k {
            0 => '('
            1 => ')'
            2 => '='
            3 => ':'
            4 => 'A'
            _ => '1'
          },
        )
      }
      sb.to_string()
    }
  }
}

///|
test "hostile edits never panic and stay oracle-equal" {
  let g = new_rng(23)
  let cols = 8
  let rows = 8
  let sheet = new_sheet(cols, rows)
  // Two extra rows and columns of slack on each side: negative and out-of-range
  // coordinates are part of the input space a caller can produce.
  for _ in 0..<300 {
    let c = rng_range(g, cols + 4) - 2
    let r = rng_range(g, rows + 4) - 2
    ignore(set_cell(sheet, c, r, hostile_text(g)))
  }
  ignore(recompute_all(sheet))
  let texts : Array[String] = []
  for r in 0..<rows {
    for c in 0..<cols {
      texts.push(text_at(sheet, c, r))
    }
  }
  let expected = oracle_of_texts(cols, rows, texts)
  for i in 0..<texts.length() {
    if !value_eq(value_at_index(sheet, i), expected[i]) {
      let c = i % cols
      let r = i / cols
      fail(
        "cell \{cell_name(c, r)} disagrees with the oracle after hostile edits",
      )
    }
  }
}

///|
test "out-of-range writes are ignored, not silently wrapped" {
  let sheet = new_sheet(4, 4)
  ignore(set_cell(sheet, -1, 0, "7"))
  ignore(set_cell(sheet, 0, -1, "7"))
  ignore(set_cell(sheet, 4, 0, "7"))
  ignore(set_cell(sheet, 0, 4, "7"))
  for r in 0..<4 {
    for c in 0..<4 {
      if text_at(sheet, c, r) != "" {
        fail("cell \{cell_name(c, r)} was written by an out-of-range edit")
      }
    }
  }
}
