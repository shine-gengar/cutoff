// Formula AST. Ranges are first-class nodes because interval dependencies are a
// distinct edge kind in the dependency graph: one `SUM(A1:A1000)` must produce
// one rectangle edge, not one thousand cell edges.

///|
/// Binary operators the formula language understands.
pub enum BinOp {
  BAdd
  BSub
  BMul
  BDiv
  BPow
  BEq
  BNe
  BLt
  BLe
  BGt
  BGe
}

///|
/// Unary operators; negation is the only one today.
pub enum UnOp {
  UPlus
  UMinus
}

///|
/// A parsed formula: literal, cell, range, call, binary, unary, or an argument
/// slot the caller left empty. Excel reads the empty slot as zero, so the parser
/// keeps a node for it (`=IF(a,,b)`) instead of rejecting the formula; see
/// `parse_args` in `parser.mbt`.
pub enum Ast {
  ALit(Value)
  ARef(Int32, Int32)
  ARange(Int32, Int32, Int32, Int32)
  AUnary(UnOp, Ast)
  ABinary(BinOp, Ast, Ast)
  ACall(String, Array[Ast])
  AOmitted
}

///|
fn collect_refs(
  ast : Ast,
  cells : Array[(Int32, Int32)],
  ranges : Array[(Int32, Int32, Int32, Int32)],
) -> Unit {
  match ast {
    ALit(_) => ()
    AOmitted => ()
    ARef(c, r) => cells.push((c, r))
    ARange(c1, r1, c2, r2) => ranges.push((c1, r1, c2, r2))
    AUnary(_, a) => collect_refs(a, cells, ranges)
    ABinary(_, a, b) => {
      collect_refs(a, cells, ranges)
      collect_refs(b, cells, ranges)
    }
    ACall(_, args) =>
      for i in 0..<args.length() {
        collect_refs(args[i], cells, ranges)
      }
  }
}

///|
fn bin_op_text(op : BinOp) -> String {
  match op {
    BAdd => "+"
    BSub => "-"
    BMul => "*"
    BDiv => "/"
    BPow => "^"
    BEq => "="
    BNe => "<>"
    BLt => "<"
    BLe => "<="
    BGt => ">"
    BGe => ">="
  }
}

///|
/// Canonical source text for an AST. Used by the provenance panel and by the
/// differential test corpus so both sides describe formulas identically.
fn ast_text(ast : Ast) -> String {
  match ast {
    ALit(v) => to_text(v)
    AOmitted => ""
    ARef(c, r) => cell_name(c, r)
    ARange(c1, r1, c2, r2) => "\{cell_name(c1, r1)}:\{cell_name(c2, r2)}"
    AUnary(op, a) =>
      match op {
        UMinus => "-\{ast_text(a)}"
        UPlus => "+\{ast_text(a)}"
      }
    ABinary(op, a, b) => "(\{ast_text(a)}\{bin_op_text(op)}\{ast_text(b)})"
    ACall(name, args) => {
      let sb = StringBuilder()
      sb.write_string(name)
      sb.write_char('(')
      for i in 0..<args.length() {
        if i > 0 {
          sb.write_char(',')
        }
        sb.write_string(ast_text(args[i]))
      }
      sb.write_char(')')
      sb.to_string()
    }
  }
}

///|
test "ast_text roundtrip shape" {
  let ast = ABinary(BAdd, ARef(0, 0), ACall("SUM", [ARange(1, 0, 1, 2)]))
  assert_eq(ast_text(ast), "(A1+SUM(B1:B3))")
}
