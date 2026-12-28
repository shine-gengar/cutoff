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
  let csv = csv_from_sheet(sheet)
  let back = parse_csv(csv)
  // Default export carries the column-letter header and trims to 4x2 + header.
  assert_eq(back.length(), 3)
  assert_eq(back[0].length(), 4)
  assert_eq(back[0][0], "A")
  assert_eq(back[0][3], "D")
  for c in cases {
    assert_eq(back[(c.1 + 1).to_int()][c.0.to_int()], c.2)
  }
  // Explicit no-header + full preserves the old reloadable 12x14 grid.
  let old = parse_csv(
    csv_from_sheet_with(
      sheet,
      CsvOptions::default().with_header(false).with_full(true),
    ),
  )
  assert_eq(old.length(), 14)
  assert_eq(old[0].length(), 12)
  for c in cases {
    assert_eq(old[c.1.to_int()][c.0.to_int()], c.2)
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
test "csv accepts a byte order mark and bare CR line endings" {
  // Excel writes the BOM; a file saved on an old Mac separates rows with CR.
  let rows = parse_csv("\u{FEFF}a,b\rc,d\r")
  assert_eq(rows.length(), 2)
  assert_eq(rows[0][0], "a")
  assert_eq(rows[0][1], "b")
  assert_eq(rows[1][0], "c")
  assert_eq(rows[1][1], "d")
}

///|
test "csv keeps what is inside quotes and survives what is not" {
  // CRLF inside a quoted field is data, not a row break.
  let inner = parse_csv("\"line1\r\nline2\",x\r\n")
  assert_eq(inner.length(), 1)
  assert_eq(inner[0][0], "line1\r\nline2")
  assert_eq(inner[0][1], "x")
  // A quote that is never closed still yields its content instead of panicking.
  let open = parse_csv("\"unfinished")
  assert_eq(open.length(), 1)
  assert_eq(open[0][0], "unfinished")
  // A quote in the middle of an unquoted field opens a quoted section, which is
  // what Excel does with `ab"cd` too: the quote itself is dropped.
  let odd = parse_csv("ab\"cd")
  assert_eq(odd.length(), 1)
  assert_eq(odd[0][0], "abcd")
  // A trailing newline is not a row, but two of them are: the blank line in
  // between is a record with one empty field.
  assert_eq(parse_csv("a\r\n").length(), 1)
  let blank = parse_csv("a\r\n\r\n")
  assert_eq(blank.length(), 2)
  assert_eq(blank[1].length(), 1)
  assert_eq(blank[1][0], "")
}

///|
test "csv export trims to the active rectangle and carries a column header" {
  let sheet = new_sheet(12, 14)
  ignore(set_cell(sheet, 0, 0, "only"))
  let rows = parse_csv(csv_from_sheet(sheet))
  assert_eq(rows.length(), 2)
  assert_eq(rows[0].length(), 1)
  assert_eq(rows[0][0], "A")
  assert_eq(rows[1][0], "only")
  let no_header = parse_csv(
    csv_from_sheet_with(sheet, CsvOptions::default().with_header(false)),
  )
  assert_eq(no_header.length(), 1)
  assert_eq(no_header[0][0], "only")
  let full = parse_csv(
    csv_from_sheet_with(sheet, CsvOptions::default().with_full(true)),
  )
  assert_eq(full.length(), 15)
  assert_eq(full[0].length(), 12)
  let empty = new_sheet(12, 14)
  assert_eq(csv_from_sheet(empty), "")
  assert_eq(
    csv_from_sheet_with(empty, CsvOptions::default().with_header(false)),
    "",
  )
}
