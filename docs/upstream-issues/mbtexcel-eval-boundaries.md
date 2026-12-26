# [mbtexcel] `calc_cell_value`: INDEX / MATCH evaluation boundaries (and cross-sheet status)

> Draft issue for `moonbitlang/mbtexcel` (v0.4.1). GitHub issues are currently
> disabled on the mirrored repository and MoonHub needs an invitation code, so
> this file is kept in the repository until it can be posted upstream.
>
> Component: `moonbitlang/mbtexcel/xlsx` (`Workbook::calc_cell_value`)
> Version: `moonbitlang/mbtexcel@0.4.1`
> Toolchain at the time of testing: `moon 0.1.20261126 (ccd306a)` · `moonc v1.0.0-rc1+3c0520448`

## Summary

While building an xlsx template checker on top of `mbtexcel`, I checked how
`Workbook::calc_cell_value` evaluates cross-sheet references and `INDEX` /
`MATCH`. Basic cross-sheet scalar references and ranges work, but a few
`INDEX` / `MATCH` boundaries diverge from Excel. None of these are crashes;
they return `#REF!`, `#VALUE!` or `#N/A` where Excel returns a value (or an
array, for the zero-index form).

## Minimal reproduction

```moonbit
let wb = @mbtexcel.new_workbook()
let s1 = wb.add_sheet("Sheet1")
let s2 = wb.add_sheet("Sheet2")
s2.set_cell_value("A1", @xlsx.CellValue::Numeric(10.0))
s2.set_cell_value("B1", @xlsx.CellValue::Numeric(20.0))
s2.set_cell_value("A2", @xlsx.CellValue::String("b"))
s2.set_cell_value("B2", @xlsx.CellValue::Numeric(30.0))
let formulas = [
  ("B1", "Sheet2!A1+Sheet2!B1"),
  ("B2", "SUM(Sheet2!A1:B1)"),
  ("B3", "INDEX(Sheet2!A1:B1,2)"),
  ("B4", "MATCH(20,Sheet2!A1:B1,0)"),
  ("B5", "INDEX(Sheet2!A1:B2,1,2)"),
  ("B6", "MATCH(\"B\",Sheet2!A1:A2,0)"),
  ("B7", "INDEX(Sheet2!A1:B2,0,2)"),
  ("B8", "INDEX(Sheet2!A1:B1,1,2)"),
]
for item in formulas {
  s1.set_cell_formula(item.0, item.1, value="0")
}
let wb2 = @mbtexcel.read(@mbtexcel.write(wb))
for item in formulas {
  println(item.1 + " => " + wb2.calc_cell_value("Sheet1", item.0, raw=true))
}
```

## Observed vs expected

| Formula | `mbtexcel@0.4.1` | Excel | Notes |
| --- | --- | --- | --- |
| `Sheet2!A1+Sheet2!B1` | `30` | `30` | cross-sheet scalar ref works |
| `SUM(Sheet2!A1:B1)` | `30` | `30` | cross-sheet range works |
| `MATCH(20,Sheet2!A1:B1,0)` | `2` | `2` | cross-sheet exact MATCH works |
| `INDEX(Sheet2!A1:B2,1,2)` | `20` | `20` | 2-D INDEX works |
| `INDEX(Sheet2!A1:B1,1,2)` | `20` | `20` | explicit row+column works |
| `INDEX(Sheet2!A1:B1,2)` | `#REF!` | `20` | single-row range with one index: Excel treats the scalar as the column index |
| `INDEX(Sheet2!A1:B2,0,2)` | `#VALUE!` | whole column 2 (array/spill) | zero row/column selects the whole column/row |
| `MATCH("B",Sheet2!A1:A2,0)` (`A2 = "b"`) | `#N/A` | `2` | exact MATCH is case-insensitive in Excel |

The first failure comes from `eval_index` reading the first numeric argument as
`row_num` and rejecting `row_num > range.rows` even when the range has only one
row; `row_num <= 0 || col_num <= 0` is rejected outright. The `MATCH` failure
comes from the exact-match comparison being case-sensitive.

## What would help

1. Fix the single-row `INDEX(range, n)` form (Excel's vector shorthand) — it is
   common in generated formulas such as `INDEX(A1:C1, 2)`.
2. Decide and document the zero row/col behaviour of `INDEX` (whole-row/column
   array result or a documented `#VALUE!`/unsupported boundary if spilling is out
   of scope for `calc_cell_value`).
3. Make exact `MATCH` case-insensitive like Excel (and document whether `*`/`?`
   wildcards are supported).
4. Optional: a short README note listing which cross-sheet forms are evaluated
   (`Sheet2!A1`, `Sheet2!A1:B1`, quoted sheet names) and which are out of scope
   (3-D `Sheet1:Sheet3!A1`, external `[Book.xlsx]` links).

I ended up flattening all worksheets and evaluating them with
`shine-gengar/cutoff` for the template checker, so this is not blocking my
project, but fixing or documenting these boundaries would make
`calc_cell_value` easier to recommend for CI checks.
