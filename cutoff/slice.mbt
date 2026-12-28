// Dependency slices: the sub-workbook behind one answer.
//
// The neighbours in this space split the same problem differently — `sheetsentry`
// extracts a *static* slice of an .xlsx to audit it, this project recomputes at
// runtime — and the idea worth borrowing is the artefact: a small, reviewable set
// of cells that explains one number, exportable and diffable.
//
// The edges are the ones the sweep already uses (`precedent_list`), so the slice
// cannot disagree with the engine about what feeds what: there is no second graph
// here, and no second notion of a rectangle.

///|
/// How many cells a slice may contain. A slice of a 6000-cell chain is the sheet,
/// not a slice; the number is a promise that the file stays reviewable.
const SLICE_CAP : Int32 = 512

///|
/// The cells `(col, row)` is computed from, transitively, target first,
/// breadth-first. Literal cells are leaves; a range formula contributes every
/// cell of its rectangle, because that is exactly what the engine reads.
pub fn slice_cells(
  sheet : Sheet,
  col : Int32,
  row : Int32,
) -> Array[(Int32, Int32)] {
  let out : Array[(Int32, Int32)] = []
  let start = match idx_of(sheet, col, row) {
    Some(i) => i
    None => return out
  }
  // A slice is capped at 512 cells, so a visited set of that size is far
  // cheaper than a fresh n-cell Bool array on a 100k-cell sheet.
  let seen : Map[Int32, Bool] = Map([])
  let queue : Array[Int32] = [start]
  seen[start] = true
  let mut head = 0
  while head < queue.length() && out.length() < SLICE_CAP.to_int() {
    let node = queue[head]
    head = head + 1
    out.push((node % sheet.cols, node / sheet.cols))
    for p in precedent_list(sheet, node) {
      if p >= 0 && p < sheet.n && !seen.get_or_default(p, false) {
        seen[p] = true
        queue.push(p)
      }
    }
  }
  out
}

///|
/// The slice as CSV, sorted by address so two runs — and two reviewers — see the
/// same file. Default format is the unified `cell,text` header followed by one
/// row per cell; the text is the cell's source (a formula keeps its `=`), which
/// is what makes the export re-loadable. Use `slice_csv_with` for `--no-header`.
pub fn slice_csv(sheet : Sheet, col : Int32, row : Int32) -> String {
  slice_csv_with(sheet, col, row, CsvOptions::default())
}

///|
/// The slice as CSV with explicit header options.
pub fn slice_csv_with(
  sheet : Sheet,
  col : Int32,
  row : Int32,
  opts : CsvOptions,
) -> String {
  let cells = slice_cells(sheet, col, row)
  let ordered : Array[Int32] = []
  for p in cells {
    ordered.push(p.1 * sheet.cols + p.0)
  }
  ordered.sort()
  let sb = StringBuilder(capacity=32 + ordered.length() * 32)
  if opts.header {
    sb.write_string("cell,text\n")
  }
  for node in ordered {
    let c = node % sheet.cols
    let r = node / sheet.cols
    sb.write_string(csv_field(cell_name(c, r)))
    sb.write_char(',')
    sb.write_string(csv_field(text_at(sheet, c, r)))
    sb.write_char('\n')
  }
  sb.to_string()
}

///|
test "a slice walks the precedents the engine walks" {
  let sheet = new_sheet(4, 4)
  ignore(set_cell(sheet, 0, 0, "1"))
  ignore(set_cell(sheet, 1, 0, "=A1+1"))
  ignore(set_cell(sheet, 2, 0, "=B1+1"))
  ignore(set_cell(sheet, 2, 2, "99"))
  let cells = slice_cells(sheet, 2, 0)
  assert_eq(cells.length(), 3)
  // Target first, then what it reads.
  assert_eq(cells[0], (2, 0))
  assert_eq(cells[1], (1, 0))
  assert_eq(cells[2], (0, 0))
  // An unrelated cell is not in it.
  let mut has_other = false
  for p in cells {
    if p == (2, 2) {
      has_other = true
    }
  }
  assert_true(!has_other)
}

///|
test "a range formula contributes its whole rectangle" {
  let sheet = new_sheet(4, 4)
  for r in 0..<3 {
    ignore(set_cell(sheet, 0, r, "\{r + 1}"))
  }
  ignore(set_cell(sheet, 1, 0, "=SUM(A1:A3)"))
  let cells = slice_cells(sheet, 1, 0)
  assert_eq(cells.length(), 4)
}

///|
test "the CSV is sorted, quoted and re-loadable" {
  let sheet = new_sheet(4, 4)
  ignore(set_cell(sheet, 0, 0, "\"a,b\""))
  ignore(set_cell(sheet, 1, 0, "=CONCAT(A1,\"x\")"))
  let csv = slice_csv(sheet, 1, 0)
  // Sorted by address: A1 before B1 even though the walk started at B1.
  assert_true(csv.has_prefix("cell,text\nA1,\"\"\"a,b\"\"\""))
  // A formula with quotes in it is quoted and doubled, so the file reloads.
  assert_true(csv.contains("B1,\"=CONCAT(A1,\"\"x\"\")\""))
  let no_header = slice_csv_with(
    sheet,
    1,
    0,
    CsvOptions::default().with_header(false),
  )
  assert_true(no_header.has_prefix("A1,\"\"\"a,b\"\"\""))
}
