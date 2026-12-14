// Formula explanation: one formula broken into its subexpressions, each with the
// value that subexpression produced.
//
// Nothing here is a second evaluator. Every number in the trace comes from
// `eval_ast` — the same function the engine's sweep calls — applied to the
// subexpression on its own. That is sound only because evaluation is pure and
// total: a subtree's value depends on the sheet's values and on nothing else, so
// evaluating it twice (once inside its parent, once for the panel) cannot give
// two answers. The agreement test at the bottom is what keeps that claim honest
// instead of merely plausible.

///|
/// One line of the trace: the subexpression as source text, the value it
/// produced, and how deep it sits. Depth is what turns a list into a tree on
/// screen.
pub struct ExprStep {
  text : String
  value : String
  depth : Int32
}

///|
/// How many steps one formula may yield. A pathological formula has thousands of
/// nodes and the panel is a reading aid, not a debugger; the cap keeps a click
/// from walking a 2000-deep parenthesis chain.
const STEP_CAP : Int32 = 96

///|
/// Value formatting for the trace. Strings keep their quotes — otherwise `"a"`
/// and `a` read the same — and a blank cell says so instead of rendering as
/// nothing.
fn step_value(v : Value) -> String {
  match v {
    VNum(x) => fmt_num(x)
    VStr(s) => "\"" + s + "\""
    VBool(b) => if b { "TRUE" } else { "FALSE" }
    VErr(e) => err_code(e)
    VBlank => "（空）"
  }
}

///|
/// `ast_text` wraps every binary node in parentheses so the text always re-parses
/// to the same tree. On its own line that reads as double parentheses, so the
/// outermost pair is dropped: `((A1*B1)+1)` becomes `(A1*B1)+1`.
fn step_text(ast : Ast) -> String {
  let s = ast_text(ast)
  let n = s.length()
  if n >= 2 && ch_at(s, 0) == '(' && ch_at(s, n - 1) == ')' {
    s[1:n - 1].to_owned()
  } else {
    s
  }
}

///|
/// Whether the walk stopped at the cap. A formula bigger than `STEP_CAP` used to
/// come back looking complete: the panel drew 96 lines and the protocol said
/// `steps: [96]`, with nothing to tell a 96-node formula from a 2000-node one.
/// The flag is set only when a node was actually skipped, so exactly 96 nodes
/// still reports `false`.
priv struct WalkState {
  mut cut : Bool
}

///|
/// Pre-order walk: the whole expression first, then its operands left to right.
/// That is the order a reader wants — the answer, then how it was reached — and
/// it is a list, not recursion in the panel.
fn walk_steps(
  ast : Ast,
  values : Array[Value],
  cols : Int32,
  depth : Int32,
  out : Array[ExprStep],
  state : WalkState,
) -> Unit {
  if out.length() >= STEP_CAP {
    state.cut = true
    return
  }
  // A range is not a value: `eval_ast` reports #TYPE! for one standing alone, and
  // printing that here would invent an error the formula never had. The range is
  // shown, and its consumer above says what it added up to.
  let value = match ast {
    ARange(_, _, _, _) => "（区间）"
    _ => step_value(eval_ast(ast, values, cols))
  }
  out.push(ExprStep::{ text: step_text(ast), value, depth, })
  match ast {
    ALit(_) | ARef(_, _) | ARange(_, _, _, _) | AOmitted => ()
    AUnary(_, a) => walk_steps(a, values, cols, depth + 1, out, state)
    ABinary(_, a, b) => {
      walk_steps(a, values, cols, depth + 1, out, state)
      walk_steps(b, values, cols, depth + 1, out, state)
    }
    ACall(_, args) =>
      for i in 0..<args.length() {
        walk_steps(args[i], values, cols, depth + 1, out, state)
      }
  }
}

///|
/// The cell's formula expanded into steps, along with whether the walk stopped at
/// `STEP_CAP` before the formula ran out.
///
/// Callers that show the steps to a person should show `cut` too: a prefix of a
/// tree, drawn without a note, reads as the whole tree.
pub fn explain_steps(
  sheet : Sheet,
  col : Int32,
  row : Int32,
) -> (Array[ExprStep], Bool) {
  let out : Array[ExprStep] = []
  let text = text_at(sheet, col, row)
  if text.length() == 0 || ch_at(text, 0) != '=' {
    return (out, false)
  }
  // Names are substituted before parsing everywhere else, so the trace has to
  // see the same text the evaluator saw — otherwise a formula that uses a name
  // has no steps at all. The steps show the expansion, which is what was
  // actually computed.
  match parse_formula(expand_names(sheet, text)) {
    Err(_) => (out, false)
    Ok(ast) => {
      let state = WalkState::{ cut: false, }
      walk_steps(ast, sheet.values, sheet.cols, 0, out, state)
      (out, state.cut)
    }
  }
}

///|
/// The cell's formula expanded into steps, outermost first. Empty for a cell that
/// is not a formula and for one whose formula does not parse — the panel tells
/// those two apart by looking at the text, because "not a formula" and "broken
/// formula" are different answers to the user.
///
/// This is the shape the API had before `explain_steps`; it stays so existing
/// callers keep compiling. A caller that shows the list to a person should use
/// `explain_steps` and say when it was cut.
pub fn explain_cell(sheet : Sheet, col : Int32, row : Int32) -> Array[ExprStep] {
  explain_steps(sheet, col, row).0
}

///|
test "explain expands a formula left to right" {
  let sheet = new_sheet(4, 3)
  ignore(set_cell(sheet, 0, 0, "10"))
  ignore(set_cell(sheet, 1, 0, "2"))
  ignore(set_cell(sheet, 0, 1, "=A1*B1+1"))
  let steps = explain_cell(sheet, 0, 1)
  assert_eq(steps.length(), 5)
  // The whole formula, then its operands: `+` is the root, `*` is the left child.
  assert_eq(steps[0].text, "(A1*B1)+1")
  assert_eq(steps[0].value, "21")
  assert_eq(steps[0].depth, 0)
  assert_eq(steps[1].text, "A1*B1")
  assert_eq(steps[1].value, "20")
  assert_eq(steps[1].depth, 1)
  assert_eq(steps[2].text, "A1")
  assert_eq(steps[2].value, "10")
  assert_eq(steps[2].depth, 2)
  assert_eq(steps[3].text, "B1")
  assert_eq(steps[3].value, "2")
  assert_eq(steps[4].text, "1")
  assert_eq(steps[4].value, "1")
  assert_eq(steps[4].depth, 1)
}

///|
test "a range is shown, not given a value it does not have" {
  let sheet = new_sheet(4, 2)
  ignore(set_cell(sheet, 0, 0, "10"))
  ignore(set_cell(sheet, 1, 0, "2"))
  ignore(set_cell(sheet, 2, 1, "=SUM(A1:B1)"))
  let steps = explain_cell(sheet, 2, 1)
  assert_eq(steps.length(), 2)
  assert_eq(steps[0].text, "SUM(A1:B1)")
  assert_eq(steps[0].value, "12")
  assert_eq(steps[1].text, "A1:B1")
  assert_eq(steps[1].value, "（区间）")
}

///|
test "text, literal and broken cells have no steps" {
  let sheet = new_sheet(3, 2)
  ignore(set_cell(sheet, 0, 0, "hello"))
  ignore(set_cell(sheet, 0, 1, "=1+"))
  assert_eq(explain_cell(sheet, 0, 0).length(), 0)
  assert_eq(explain_cell(sheet, 0, 1).length(), 0)
  assert_eq(explain_cell(sheet, 2, 1).length(), 0)
}

///|
/// The claim this file rests on: the outermost step is the cell's own value, for
/// every formula on a sheet the engine actually computed. If a second evaluator
/// ever crept in, these would part ways.
test "the trace agrees with the value the engine stored" {
  let sheet = new_sheet(6, 8)
  for r in 0..<4 {
    ignore(set_cell(sheet, 0, r, "\{r + 1}"))
    ignore(set_cell(sheet, 1, r, "\{r * 2}"))
  }
  let formulas = [
    "=SUM(A1:A4)", "=A1*B4+A2", "=IF(A1>2,\"big\",\"small\")", "=ROUND(A3/B1,2)",
    "=COUNT(A1:B4)+1", "=LEFT(\"abcdef\",A1)", "=NOT(A1>3)", "=A1^2",
  ]
  for r in 0..<formulas.length() {
    ignore(set_cell(sheet, 4, r.to_int(), formulas[r.to_int()]))
    let steps = explain_cell(sheet, 4, r.to_int())
    assert_true(steps.length() > 0)
    assert_eq(steps[0].value, step_value(value_at(sheet, 4, r.to_int())))
  }
}

///|
test "a formula past the cap says it was cut" {
  // 60 refs and 59 additions is 119 nodes: past the 96-step cap.
  let sheet = new_sheet(2, 80)
  let sb = StringBuilder()
  sb.write_string("=")
  for i in 1..<61 {
    if i > 1 {
      sb.write_char('+')
    }
    sb.write_string("A\{i}")
  }
  ignore(set_cell(sheet, 1, 0, sb.to_string()))
  let (steps, cut) = explain_steps(sheet, 1, 0)
  assert_eq(steps.length(), 96)
  assert_true(cut)
  // A small formula is not cut, and the old entry point still agrees.
  let small = new_sheet(2, 2)
  ignore(set_cell(small, 0, 0, "2"))
  ignore(set_cell(small, 1, 0, "=A1*3"))
  let (few, cut2) = explain_steps(small, 1, 0)
  assert_true(!cut2)
  assert_eq(explain_cell(small, 1, 0).length(), few.length())
}
