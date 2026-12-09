// CSV codec tests. These run on every backend because the codec lives in the
// engine package: `moon test` exercises it on wasm-gc, `moon test --target js`
// on the backend the page ships.

///|
test "csv round trip keeps commas, quotes and newlines" {
  let sheet = new_sheet(12, 14)
  let cases : Array[(Int32, Int32, String)] = [
    (0, 0, "a,b"),
    (1, 0, "he said \"hi\""),
    (2, 0, "line1\nline2"),
    (3, 0, "plain"),
    (0, 1, "=B1*2"),
  ]
  for c in cases {
    ignore(set_cell(sheet, c.0, c.1, c.2))
  }
  let back = parse_csv(csv_from_sheet(sheet))
  assert_eq(back.length(), 14)
  for c in cases {
    assert_eq(back[c.1.to_int()][c.0.to_int()], c.2)
  }
}

///|
test "csv parses quoted fields, doubled quotes and CRLF" {
  let rows = parse_csv("\"a,b\",c\r\n\"say \"\"hi\"\"\",d\r\n")
  assert_eq(rows.length(), 2)
  assert_eq(rows[0][0], "a,b")
  assert_eq(rows[0][1], "c")
  assert_eq(rows[1][0], "say \"hi\"")
  assert_eq(rows[1][1], "d")
}

///|
test "csv export keeps the 12 x 14 floor" {
  let sheet = new_sheet(12, 14)
  ignore(set_cell(sheet, 0, 0, "only"))
  let rows = parse_csv(csv_from_sheet(sheet))
  assert_eq(rows.length(), 14)
  assert_eq(rows[0].length(), 12)
  assert_eq(rows[0][0], "only")
  assert_eq(rows[1][0], "")
}
