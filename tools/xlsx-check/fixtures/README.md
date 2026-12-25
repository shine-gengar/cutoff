# Fixtures

- `clean.xlsx`: a small clean template (`模板` sheet, `SUM($A$1:$A$2)` plus one dependent)
  that the tool reports as **pass** (exit 0).
- `sample.xlsx`: a deliberately unhealthy template used for CLI smoke tests and CI:
  - `Budget` defined name (`Sheet1!$A$1:$A$2`) and `D1 =SUM(Budget)`
  - lowercase / `$` formulas (`C1 =sum($a$1:$a$2)`)
  - correct absolute fill (`E1`/`E2`) and a broken fill (`E3`)
  - `#DIV/0!` (`F1`), a 2-cell cycle (`G1`/`G2`), `#NAME?` (`H1`), `#PARSE!` (`I1`)
  - text `"123"` (`K1`) and boolean `TRUE` (`L1`)
  - a second sheet (`Sheet2`) that is not checked by default

Both files are generated with `moonbitlang/mbtexcel`; the tool's white-box tests build the
same workbook in memory from the same cell layout.
