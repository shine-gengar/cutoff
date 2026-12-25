# Fixtures

- `clean.xlsx`: a small clean template (`模板` sheet, `SUM($A$1:$A$2)` plus one dependent)
  that the tool reports as **pass** (exit 0).
- `budget-template.xlsx`: a realistic style budget template (`预算表` + `说明` sheets):
  merged title, dates rendered through xlsx number formats, a `预算总额` defined name,
  shared formulas filled down/across (`E3:E7`, `F3:F7`, `B7:D7`), `$` anchors, `IFERROR`,
  `MAX`, `IF` with string literals, and a named-range formula. It passes the check (exit 0)
  and exercises `--slice E7`.
- `sample.xlsx`: a deliberately unhealthy template used for CLI smoke tests and CI:
  - `Budget` defined name (`Sheet1!$A$1:$A$2`) and `D1 =SUM(Budget)`
  - lowercase / `$` formulas (`C1 =sum($a$1:$a$2)`)
  - correct absolute fill (`E1`/`E2`) and a broken fill (`E3`)
  - `#DIV/0!` (`F1`), a 2-cell cycle (`G1`/`G2`), `#NAME?` (`H1`), `#PARSE!` (`I1`)
  - text `"123"` (`K1`) and boolean `TRUE` (`L1`)
  - a second sheet (`Sheet2`) that is not checked by default

The fixtures are generated with `moonbitlang/mbtexcel`; the tool's white-box tests build
equivalent workbooks in memory (and read `budget-template.xlsx` as the realistic fixture).
Shared formulas, array-formula detection, cross-sheet diagnostics and Windows-style output
paths are covered by `xlsx_check_wbtest.mbt`.
