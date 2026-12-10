// Pratt parser for the formula language.
//
// Precedence (low to high): comparison, + -, * /, ^, unary, primary.
// Ranges (`A1:B3`) are produced only when a cell reference is followed by `:`,
// which keeps them out of scalar positions by construction.

///|
/// A parse failure, with the offset where it happened.
pub struct ParseError {
  pos : Int32
  msg : String
}

///|
/// Offset in the formula text where parsing stopped.
pub fn parse_error_pos(e : ParseError) -> Int32 {
  e.pos
}

///|
/// Human-readable reason for the failure.
pub fn parse_error_msg(e : ParseError) -> String {
  e.msg
}

///|
priv struct Parser {
  toks : Array[Token]
  mut pos : Int32
  mut depth : Int32
}

///|
/// Recursive descent means hostile input can nest arbitrarily deep; past this
/// level the parser reports an error instead of growing the stack until it dies.
const MAX_DEPTH : Int32 = 128

///|
fn perr(p : Parser, msg : String) -> ParseError {
  ParseError::{ pos: p.toks[p.pos].pos, msg, }
}

///|
fn peek(p : Parser) -> Tok {
  p.toks[p.pos].kind
}

///|
fn advance(p : Parser) -> Unit {
  if p.pos < p.toks.length() - 1 {
    p.pos = p.pos + 1
  }
}

///|
fn is_rparen(t : Tok) -> Bool {
  match t {
    TRParen => true
    _ => false
  }
}

///|
fn is_lparen(t : Tok) -> Bool {
  match t {
    TLParen => true
    _ => false
  }
}

///|
fn is_colon(t : Tok) -> Bool {
  match t {
    TColon => true
    _ => false
  }
}

///|
fn bin_prec(t : Tok) -> Int32 {
  match t {
    TEq => 1
    TNe => 1
    TLt => 1
    TLe => 1
    TGt => 1
    TGe => 1
    TPlus => 2
    TMinus => 2
    TStar => 3
    TSlash => 3
    TCaret => 4
    _ => 0
  }
}

///|
fn bin_op_of(t : Tok) -> BinOp {
  match t {
    TEq => BEq
    TNe => BNe
    TLt => BLt
    TLe => BLe
    TGt => BGt
    TGe => BGe
    TPlus => BAdd
    TMinus => BSub
    TStar => BMul
    TSlash => BDiv
    _ => BPow
  }
}

///|
fn parse_expr(p : Parser, min_prec : Int32) -> Result[Ast, ParseError] {
  p.depth = p.depth + 1
  if p.depth > MAX_DEPTH {
    p.depth = p.depth - 1
    return Err(perr(p, "expression nests deeper than \{MAX_DEPTH} levels"))
  }
  let out = parse_expr_inner(p, min_prec)
  p.depth = p.depth - 1
  out
}

///|
fn parse_expr_inner(p : Parser, min_prec : Int32) -> Result[Ast, ParseError] {
  match parse_unary(p) {
    Err(e) => Err(e)
    Ok(first) => {
      let mut left = first
      let mut go = true
      while go {
        let t = peek(p)
        let prec = bin_prec(t)
        if prec == 0 || prec < min_prec {
          go = false
        } else {
          let op = bin_op_of(t)
          let next_min = match op {
            BPow => prec
            _ => prec + 1
          }
          advance(p)
          match parse_expr(p, next_min) {
            Err(e) => return Err(e)
            Ok(right) => left = ABinary(op, left, right)
          }
        }
      }
      Ok(left)
    }
  }
}

///|
fn parse_unary(p : Parser) -> Result[Ast, ParseError] {
  match peek(p) {
    TMinus => {
      advance(p)
      match parse_unary(p) {
        Err(e) => Err(e)
        Ok(inner) => Ok(AUnary(UMinus, inner))
      }
    }
    TPlus => {
      advance(p)
      match parse_unary(p) {
        Err(e) => Err(e)
        Ok(inner) => Ok(AUnary(UPlus, inner))
      }
    }
    _ => parse_primary(p)
  }
}

///|
/// Argument list of a call. A slot with nothing in it is kept as `AOmitted`
/// rather than rejected: `=IF(a,,b)` and `=SUM(1,,2)` are empty arguments in
/// Excel, which reads them as zero. Only a slot can be empty — a dangling
/// operator (`=1+`) is still a syntax error.
fn parse_args(p : Parser) -> Result[Array[Ast], ParseError] {
  let args : Array[Ast] = []
  if is_rparen(peek(p)) {
    advance(p)
    return Ok(args)
  }
  let mut go = true
  while go {
    match peek(p) {
      TComma | TRParen => args.push(AOmitted)
      _ =>
        match parse_expr(p, 0) {
          Err(e) => return Err(e)
          Ok(a) => args.push(a)
        }
    }
    match peek(p) {
      TComma => advance(p)
      TRParen => {
        advance(p)
        go = false
      }
      other =>
        return Err(perr(p, "expected ',' or ')', found \{tok_desc(other)}"))
    }
  }
  Ok(args)
}

///|
fn parse_primary(p : Parser) -> Result[Ast, ParseError] {
  match peek(p) {
    TNum(v) => {
      advance(p)
      Ok(ALit(VNum(v)))
    }
    TStr(s) => {
      advance(p)
      Ok(ALit(VStr(s)))
    }
    TLParen => {
      advance(p)
      match parse_expr(p, 0) {
        Err(e) => Err(e)
        Ok(inner) =>
          if is_rparen(peek(p)) {
            advance(p)
            Ok(inner)
          } else {
            Err(perr(p, "expected ')'"))
          }
      }
    }
    TName(raw) => {
      advance(p)
      let up = upper_string(raw)
      if up == "TRUE" {
        Ok(ALit(VBool(true)))
      } else if up == "FALSE" {
        Ok(ALit(VBool(false)))
      } else if is_lparen(peek(p)) {
        advance(p)
        match parse_args(p) {
          Err(e) => Err(e)
          Ok(args) => Ok(ACall(up, args))
        }
      } else {
        match parse_cell_name(raw) {
          None => Err(perr(p, "unknown name '\{raw}'"))
          Some(first) => parse_reference_tail(p, first)
        }
      }
    }
    other => Err(perr(p, "unexpected \{tok_desc(other)}"))
  }
}

///|
fn parse_reference_tail(
  p : Parser,
  first : (Int32, Int32),
) -> Result[Ast, ParseError] {
  if is_colon(peek(p)) {
    advance(p)
    match peek(p) {
      TName(second) =>
        match parse_cell_name(second) {
          None => Err(perr(p, "expected a cell reference after ':'"))
          Some(second_cell) => {
            advance(p)
            Ok(ARange(first.0, first.1, second_cell.0, second_cell.1))
          }
        }
      _ => Err(perr(p, "expected a cell reference after ':'"))
    }
  } else {
    Ok(ARef(first.0, first.1))
  }
}

///|
/// Parses the body of a formula. The leading `=` is optional so the same
/// routine serves the editor, the corpus generator and the CLI.
pub fn parse_formula(text : String) -> Result[Ast, ParseError] {
  let body = if text.length() > 0 && ch_at(text, 0) == '=' {
    text[1:].to_owned()
  } else {
    text
  }
  let p = Parser::{ toks: tokenize(body), pos: 0, depth: 0, }
  match parse_expr(p, 0) {
    Err(e) => Err(e)
    Ok(ast) =>
      match peek(p) {
        TEOF => Ok(ast)
        other => Err(perr(p, "unexpected trailing \{tok_desc(other)}"))
      }
  }
}

///|
/// Convenience for corpus generation: returns `None` when the formula does not
/// parse, and the AST otherwise.
fn parse_ok(text : String) -> Ast? {
  match parse_formula(text) {
    Ok(a) => Some(a)
    Err(_) => None
  }
}

///|
test "parse shapes" {
  match parse_ok("=A1+B2*2") {
    Some(ast) => assert_eq(ast_text(ast), "(A1+(B2*2))")
    None => assert_true(false)
  }
  match parse_ok("SUM(A1:B2,3)") {
    Some(ast) => assert_eq(ast_text(ast), "SUM(A1:B2,3)")
    None => assert_true(false)
  }
  // Unary minus binds tighter than `^`, matching spreadsheet convention:
  // =-A1^2 is (-A1)^2, not -(A1^2).
  match parse_ok("=-A1^2") {
    Some(ast) => assert_eq(ast_text(ast), "(-A1^2)")
    None => assert_true(false)
  }
}

///|
test "parse errors" {
  assert_true(parse_ok("=1+") is None)
  assert_true(parse_ok("=A1:") is None)
  assert_true(parse_ok("=FOO(1") is None)
  match parse_formula("=1+") {
    Err(e) => assert_true(parse_error_msg(e).length() > 0)
    Ok(_) => assert_true(false)
  }
}
