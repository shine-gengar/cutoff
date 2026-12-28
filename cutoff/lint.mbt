// Static audit of formulas: the problems that never turn into an error.
//
// Everything the engine refuses shows up as a red cell the moment it is entered,
// so a "check" that repeats those findings would be noise. What a reviewer
// actually misses is the formula that *works* and is still wrong:
//
//   * the copy that did not get filled: row 40 still reads `=B2*C2` while rows
//     2..39 read `=Bn*Cn`, so the cell quietly repeats row 2 forever;
//   * the reference that points outside the sheet, which the engine answers with
//     #REF! but which is easier to fix when it is named than when it is a colour;
//   * the name over cells that hold no numbers: `=SUM(预算)` answers 0, and a 0
//     that looks like a total is the kind of wrong answer nobody notices.
//
// The first two are static properties of the text and the coordinates: no values
// are read, so the report does not change when the numbers do. The third one does
// read values — it is about the rectangle, not about this formula — and it is the
// only rule that can change as the sheet fills in.

///|
/// One finding: where, which rule, and what. `rule` is the stable tag used by
/// `lint.csv` and the CLI's `--ignore`: `fill-break`, `off-sheet`,
/// `name-shadow` or `name-unused`.
pub struct LintFinding {
  col : Int32
  row : Int32
  rule : String
  msg : String
}

///|
/// How the fill-pattern rule is applied. `LintBlock` only reports a break after
/// an established run of at least two matching rows above it; `LintPair` is the
/// older adjacent-row comparison and is available for callers that want it.
pub(all) enum LintMode {
  LintBlock
  LintPair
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
fn rect_label(rect : (Int32, Int32, Int32, Int32)) -> String {
  let (c1, r1, c2, r2) = rect
  if c1 == c2 && r1 == r2 {
    cell_name(c1, r1)
  } else {
    cell_name(c1, r1) + ":" + cell_name(c2, r2)
  }
}

///|
/// How many cells of the rectangle currently hold a number. Reads values, which
/// the other two rules never do; see the note at the top of the file.
fn rect_numbers(sheet : Sheet, rect : (Int32, Int32, Int32, Int32)) -> Int32 {
  let (c1, r1, c2, r2) = rect
  let mut n = 0
  let values = sheet.values
  let cols = sheet.cols
  let last_row = if values.length() == 0 {
    -1
  } else {
    (values.length() - 1) / cols
  }
  let last = if r2 > last_row { last_row } else { r2 }
  let mut r = r1
  while r <= last {
    let base = r * cols
    let mut c = c1
    while c <= c2 {
      if values[base + c] is VNum(_) {
        n = n + 1
      }
      c = c + 1
    }
    r = r + 1
  }
  n
}

///|
/// True when the two rows immediately above `(c, r)` already form a shifted copy
/// (`shift_formula(above2, 0, 1) == above`). A break is only called a fill break
/// when such a run exists above it.
fn fill_block_above(sheet : Sheet, c : Int32, r : Int32) -> Bool {
  if r < 2 {
    return false
  }
  let cols = sheet.cols
  let above = sheet.texts[(r - 1) * cols + c]
  let above2 = sheet.texts[(r - 2) * cols + c]
  above2.length() > 0 &&
  above2[0] == '=' &&
  above.length() > 0 &&
  above[0] == '=' &&
  shift_formula(above2, 0, 1) == above
}

///|
/// Formulas whose fill pattern broke, plus references that leave the sheet.
///
/// The pattern rule compares a formula with the one directly above it, shifted
/// down by one row (`shift_formula`, the same function the fill handle uses).
/// In the default `LintBlock` mode the mismatch is only reported when the two
/// rows above it already form a shifted run; that is the "copied block broke a
/// row" case. A mixed column with unrelated formulas stays quiet instead of
/// flagging every row. `LintPair` keeps the stricter adjacent-row comparison.
fn lint_one(
  sheet : Sheet,
  c : Int32,
  r : Int32,
  text : String,
  out : Array[LintFinding],
  mode : LintMode,
) -> Unit {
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
            rule: "off-sheet",
            msg: "引用了表外的 \{cell_name(p.0, p.1)}",
          })
        }
      }
      // 2. The fill pattern: this formula against the one above it, shifted
      //    down one row. Only when both rows hold formulas. Comparisons stay on
      //    the raw text: `shift_formula` leaves a name alone (a name does not
      //    move when it is copied down), so repeating `=SUM(总)` is a copy, not
      //    a broken fill.
      if r > 0 {
        let above = sheet.texts[(r - 1) * sheet.cols + c]
        if above.length() > 0 && above[0] == '=' {
          let expected = shift_formula(above, 0, 1)
          if expected != text {
            let report = match mode {
              LintPair => true
              LintBlock => fill_block_above(sheet, c, r)
            }
            if report {
              out.push(LintFinding::{
                col: c,
                row: r,
                rule: "fill-break",
                msg: "与上一行不再成模式：把 \{cell_name(c, r - 1)} 往下拖应得 \{expected}",
              })
            }
          }
        }
      }
      // 3. The names this text mentions whose rectangle holds no numbers at all.
      //    `=SUM(预算)` over empty or textual cells is 0, and a 0 that looks like
      //    a total is exactly the quiet wrong answer this pass is for.
      for key, rect in sheet.names {
        if mentions_name(text, key) && rect_numbers(sheet, rect) == 0 {
          out.push(LintFinding::{
            col: c,
            row: r,
            rule: "name-shadow",
            msg: "名称 \{key}（\{rect_label(rect)}）里没有一个数字，用到它只会得到 0",
          })
        }
      }
    }
  }
}

///|
pub fn lint_sheet(sheet : Sheet) -> Array[LintFinding] {
  lint_sheet_with_mode(sheet, LintBlock)
}

///|
/// `lint_sheet` with an explicit fill-pattern mode (default is `LintBlock`).
pub fn lint_sheet_with_mode(
  sheet : Sheet,
  mode : LintMode,
) -> Array[LintFinding] {
  let out : Array[LintFinding] = []
  let texts = sheet.texts
  let cols = sheet.cols
  for i in 0..<texts.length() {
    let text = texts[i]
    if text.length() > 0 && text[0] == '=' {
      if out.length() >= LINT_CAP.to_int() {
        return out
      }
      let r = i / cols
      lint_one(sheet, i - r * cols, r, text, out, mode)
    }
  }
  // A name nothing mentions is not wrong, but it is dead: it shows in the meta
  // line and in every `--names` listing without doing any work. Reported at the
  // rectangle's top-left, which is the cell to delete or start using.
  if sheet.names.length() > 0 {
    let used : Map[String, Bool] = Map([])
    for i in 0..<texts.length() {
      let text = texts[i]
      if text.length() > 0 && text[0] == '=' {
        for key, _ in sheet.names {
          if mentions_name(text, key) {
            used[key] = true
          }
        }
      }
    }
    for key, rect in sheet.names {
      if !used.get(key).unwrap_or(false) && out.length() < LINT_CAP.to_int() {
        out.push(LintFinding::{
          col: rect.0,
          row: rect.1,
          rule: "name-unused",
          msg: "名称 \{key}（\{rect_label(rect)}）没有任何公式用到",
        })
      }
    }
  }
  out
}

///|
/// The findings for one cell. The console asks this every render, so it has to be
/// O(1) in the sheet — `lint_sheet` on the 100k-cell demo would parse every
/// formula on every paint.
pub fn lint_cell(sheet : Sheet, col : Int32, row : Int32) -> Array[LintFinding] {
  lint_cell_with_mode(sheet, col, row, LintBlock)
}

///|
/// `lint_cell` with an explicit fill-pattern mode.
pub fn lint_cell_with_mode(
  sheet : Sheet,
  col : Int32,
  row : Int32,
  mode : LintMode,
) -> Array[LintFinding] {
  let out : Array[LintFinding] = []
  if col < 0 || row < 0 || col >= sheet.cols || row >= sheet.rows {
    return out
  }
  let text = text_at_index(sheet, row * sheet.cols + col)
  if text.length() > 0 && text[0] == '=' {
    lint_one(sheet, col, row, text, out, mode)
  }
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
  assert_eq(findings[0].rule, "fill-break")
  assert_true(findings[0].msg.contains("=A3*2"))
}

///|
/// Two unrelated formula rows are a mixed column, not a broken copied block.
test "two rows of different formulas are not a fill break" {
  let sheet = new_sheet(3, 4)
  ignore(set_cell(sheet, 0, 0, "1"))
  ignore(set_cell(sheet, 0, 1, "=A1+1"))
  ignore(set_cell(sheet, 0, 2, "=A1+9"))
  assert_eq(lint_sheet(sheet).length(), 0)
  // The legacy pair mode still compares only the previous row.
  let pair = lint_sheet_with_mode(sheet, LintPair)
  assert_eq(pair.length(), 1)
  assert_eq(pair[0].row, 2)
  assert_eq(pair[0].rule, "fill-break")
}

///|
/// A run of three matching rows establishes a block; the fourth row breaks it.
test "three matching rows then a break are reported once" {
  let sheet = new_sheet(3, 5)
  ignore(set_cell(sheet, 1, 0, "=A1*2"))
  ignore(set_cell(sheet, 1, 1, "=A2*2"))
  ignore(set_cell(sheet, 1, 2, "=A3*2"))
  ignore(set_cell(sheet, 1, 3, "=A3*2"))
  let findings = lint_sheet(sheet)
  assert_eq(findings.length(), 1)
  assert_eq(findings[0].col, 1)
  assert_eq(findings[0].row, 3)
  assert_eq(findings[0].rule, "fill-break")
  assert_true(findings[0].msg.contains("=A4*2"))
}

///|
test "a reference outside the sheet is reported once per cell" {
  let sheet = new_sheet(3, 3)
  ignore(set_cell(sheet, 0, 0, "=ZZZ1+A5"))
  let findings = lint_sheet(sheet)
  assert_eq(findings.length(), 1)
  assert_eq(findings[0].rule, "off-sheet")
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

///|
test "a name over cells without numbers is called out" {
  let sheet = new_sheet(3, 3)
  ignore(set_cell(sheet, 0, 0, "a"))
  ignore(set_cell(sheet, 0, 1, "b"))
  ignore(set_name(sheet, "总", 0, 0, 0, 1))
  // `=SUM(总)` over two pieces of text is 0, which looks like a total.
  ignore(set_cell(sheet, 1, 0, "=SUM(总)"))
  let findings = lint_sheet(sheet)
  assert_eq(findings.length(), 1)
  assert_eq(findings[0].rule, "name-shadow")
  assert_true(findings[0].msg.contains("总"), msg=findings[0].msg)
  assert_true(findings[0].msg.contains("A1:A2"), msg=findings[0].msg)
  // Put a number in the rectangle and the finding goes away.
  ignore(set_cell(sheet, 0, 1, "7"))
  assert_eq(lint_sheet(sheet).length(), 0)
}

///|
test "a name nothing uses is reported once, at its rectangle" {
  let sheet = new_sheet(3, 3)
  ignore(set_cell(sheet, 0, 0, "1"))
  ignore(set_name(sheet, "没人用", 0, 0, 0, 0))
  let findings = lint_sheet(sheet)
  assert_eq(findings.length(), 1)
  assert_eq(findings[0].rule, "name-unused")
  assert_true(
    findings[0].msg.contains("没有任何公式用到"),
    msg=findings[0].msg,
  )
  // Using it clears the finding, and the formula itself is fine: A1 is a number.
  ignore(set_cell(sheet, 1, 0, "=没人用+1"))
  assert_eq(lint_sheet(sheet).length(), 0)
}

///|
test "a named formula repeated down a column is a copy, not a broken fill" {
  let sheet = new_sheet(3, 4)
  ignore(set_cell(sheet, 0, 0, "1"))
  ignore(set_cell(sheet, 0, 1, "2"))
  ignore(set_name(sheet, "总", 0, 0, 0, 1))
  ignore(set_cell(sheet, 1, 0, "=SUM(总)"))
  ignore(set_cell(sheet, 1, 1, "=SUM(总)"))
  // A name does not shift when copied, so the pattern rule must stay quiet here.
  assert_eq(lint_sheet(sheet).length(), 0)
}
