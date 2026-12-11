// Static audit of formulas: the problems that never turn into an error.
//
// Everything the engine refuses shows up as a red cell the moment it is entered,
// so a "check" that repeats those findings would be noise. What a reviewer
// actually misses is the formula that *works* and is still wrong:
//
//   * the copy that did not get filled: row 40 still reads `=B2*C2` while rows
//     2..39 read `=Bn*Cn`, so the cell quietly repeats row 2 forever;
//   * the reference that points outside the sheet, which the engine answers with
//     #REF! but which is easier to fix when it is named than when it is a colour.
//
// Both are static properties of the text and the coordinates: no values are read,
// so the report does not change when the numbers do.

///|
/// One finding: where, and what.
pub struct LintFinding {
  col : Int32
  row : Int32
  msg : String
}

///|
/// How many findings one pass reports. A sheet built entirely from literals has no
/// findings; a sheet with a broken fill pattern has one per row, and a thousand
/// lines of the same sentence help nobody.
const LINT_CAP : Int32 = 200

///|
/// Every reference and range in the AST, as written. Out-of-sheet references are
/// kept: that is one of the things being looked for.
fn lint_refs(ast : Ast, out : Array[(Int32, Int32)]) -> Unit {
  match ast {
    ALit(_) | AOmitted => ()
    ARef(c, r) => out.push((c, r))
    ARange(c1, r1, c2, r2) => {
      out.push((c1, r1))
      out.push((c2, r2))
    }
    AUnary(_, a) => lint_refs(a, out)
    ABinary(_, a, b) => {
      lint_refs(a, out)
      lint_refs(b, out)
    }
    ACall(_, args) =>
      for i in 0..<args.length() {
        lint_refs(args[i], out)
      }
  }
}

///|
/// Formulas whose fill pattern broke, plus references that leave the sheet.
///
/// The pattern rule is deliberately narrow: it compares a formula with the one
/// directly above it, shifted down by one row (`shift_formula`, the same function
/// the fill handle uses). Two neighbours that are not a shifted copy are reported,
/// and that is exactly the row where a fill stopped early. A column of unrelated
/// formulas reports every row, which is honest — it is the shape of the rule, not
/// a guess about intent.
fn lint_one(
  sheet : Sheet,
  c : Int32,
  r : Int32,
  out : Array[LintFinding],
) -> Unit {
  let text = text_at(sheet, c, r)
  if text.length() == 0 || ch_at(text, 0) != '=' {
    return
  }
  // Same reason as explain: parse what the evaluator parsed. A formula that
  // uses a name would otherwise fail to parse and be skipped silently.
  match parse_formula(expand_names(sheet, text)) {
    Err(_) => ()
    Ok(ast) => {
      // 1. A reference outside the sheet: the engine answers #REF!, but the
      //    address is what has to be fixed.
      let refs : Array[(Int32, Int32)] = []
      lint_refs(ast, refs)
      let mut reported_oob = false
      for p in refs {
        if (p.0 < 0 || p.0 >= sheet.cols || p.1 < 0 || p.1 >= sheet.rows) &&
          !reported_oob {
          reported_oob = true
          out.push(LintFinding::{
            col: c,
            row: r,
            msg: "引用了表外的 \{cell_name(p.0, p.1)}",
          })
        }
      }
      // 2. The fill pattern: this formula against the one above it, shifted
      //    down one row. Only when both rows hold formulas.
      if r > 0 {
        let above = text_at(sheet, c, r - 1)
        if above.length() > 0 && ch_at(above, 0) == '=' {
          let expected = shift_formula(above, 0, 1)
          if expected != text {
            out.push(LintFinding::{
              col: c,
              row: r,
              msg: "与上一行不再成模式：把 \{cell_name(c, r - 1)} 往下拖应得 \{expected}",
            })
          }
        }
      }
    }
  }
}

///|
pub fn lint_sheet(sheet : Sheet) -> Array[LintFinding] {
  let out : Array[LintFinding] = []
  for r in 0..<sheet.rows {
    for c in 0..<sheet.cols {
      if out.length() >= LINT_CAP.to_int() {
        return out
      }
      lint_one(sheet, c, r, out)
    }
  }
  out
}

///|
/// The findings for one cell. The console asks this every render, so it has to be
/// O(1) in the sheet — `lint_sheet` on the 100k-cell demo would parse every
/// formula on every paint.
pub fn lint_cell(sheet : Sheet, col : Int32, row : Int32) -> Array[LintFinding] {
  let out : Array[LintFinding] = []
  if col < 0 || row < 0 || col >= sheet.cols || row >= sheet.rows {
    return out
  }
  lint_one(sheet, col, row, out)
  out
}

///|
test "lint_cell agrees with the sheet-wide pass, for the cells it is asked about" {
  let sheet = new_sheet(3, 4)
  ignore(set_cell(sheet, 0, 0, "1"))
  ignore(set_cell(sheet, 0, 1, "2"))
  ignore(set_cell(sheet, 1, 0, "=A1*2"))
  ignore(set_cell(sheet, 1, 1, "=A2*2"))
  ignore(set_cell(sheet, 1, 2, "=A2*2"))
  ignore(set_cell(sheet, 2, 0, "=ZZZ1"))
  let all = lint_sheet(sheet)
  assert_eq(all.length(), 2)
  for f in all {
    let one = lint_cell(sheet, f.col, f.row)
    assert_eq(one.length(), 1)
    assert_eq(one[0].msg, f.msg)
  }
  // A clean cell reports nothing, and a cell outside the sheet is not an error.
  assert_eq(lint_cell(sheet, 0, 0).length(), 0)
  assert_eq(lint_cell(sheet, 9, 9).length(), 0)
}

///|
test "a broken fill pattern is named with what the row above would have produced" {
  let sheet = new_sheet(3, 4)
  ignore(set_cell(sheet, 0, 0, "1"))
  ignore(set_cell(sheet, 0, 1, "2"))
  ignore(set_cell(sheet, 1, 0, "=A1*2"))
  ignore(set_cell(sheet, 1, 1, "=A2*2"))
  let clean = lint_sheet(sheet)
  assert_eq(clean.length(), 0)
  // Row 3 stops following the pattern: it repeats row 2's formula instead of
  // shifting, which is the copy that did not get filled.
  ignore(set_cell(sheet, 1, 2, "=A2*2"))
  let findings = lint_sheet(sheet)
  assert_eq(findings.length(), 1)
  assert_eq(findings[0].col, 1)
  assert_eq(findings[0].row, 2)
  assert_true(findings[0].msg.contains("=A3*2"))
}

///|
test "a reference outside the sheet is reported once per cell" {
  let sheet = new_sheet(3, 3)
  ignore(set_cell(sheet, 0, 0, "=ZZZ1+A5"))
  let findings = lint_sheet(sheet)
  assert_eq(findings.length(), 1)
  assert_true(findings[0].msg.contains("表外"))
}

///|
test "literals and unparseable formulas are not pattern findings" {
  let sheet = new_sheet(3, 3)
  ignore(set_cell(sheet, 0, 0, "hello"))
  ignore(set_cell(sheet, 0, 1, "=1+"))
  ignore(set_cell(sheet, 0, 2, "3"))
  assert_eq(lint_sheet(sheet).length(), 0)
}
