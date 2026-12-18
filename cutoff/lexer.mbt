// Tokenizer. Small on purpose: the grammar the demo needs is arithmetic,
// comparisons, cell references, ranges and function calls.

///|
priv enum Tok {
  TNum(Double)
  TStr(String)
  TName(String)
  TPlus
  TMinus
  TStar
  TSlash
  TCaret
  TLParen
  TRParen
  TComma
  TColon
  TEq
  TNe
  TLt
  TLe
  TGt
  TGe
  TEOF
  TBad(String)
}

///|
priv struct Token {
  kind : Tok
  pos : Int32
}

///|
fn tok_desc(t : Tok) -> String {
  match t {
    TNum(_) => "number"
    TStr(_) => "string"
    TName(_) => "name"
    TPlus => "+"
    TMinus => "-"
    TStar => "*"
    TSlash => "/"
    TCaret => "^"
    TLParen => "("
    TRParen => ")"
    TComma => ","
    TColon => ":"
    TEq => "="
    TNe => "<>"
    TLt => "<"
    TLe => "<="
    TGt => ">"
    TGe => ">="
    TEOF => "end of formula"
    TBad(s) => s
  }
}

///|
fn tok_of_char(c : Char) -> Tok {
  match c {
    '+' => TPlus
    '-' => TMinus
    '*' => TStar
    '/' => TSlash
    '^' => TCaret
    '(' => TLParen
    ')' => TRParen
    ',' => TComma
    ':' => TColon
    '=' => TEq
    '>' => TGt
    _ => TBad("unexpected character")
  }
}

///|
fn tokenize(src : String) -> Array[Token] {
  let out : Array[Token] = []
  let n = src.length()
  let mut i = 0
  while i < n {
    let c = ch_at(src, i)
    if is_space(c) {
      i = i + 1
    } else if is_digit(c) ||
      (c == '.' && i + 1 < n && is_digit(ch_at(src, i + 1))) {
      let start = i
      let mut seen_dot = false
      let mut go = true
      while i < n && go {
        let ch = ch_at(src, i)
        if is_digit(ch) {
          i = i + 1
        } else if ch == '.' && !seen_dot {
          seen_dot = true
          i = i + 1
        } else {
          go = false
        }
      }
      match parse_num(src[start:i].to_owned()) {
        Some(v) => out.push(Token::{ kind: TNum(v), pos: start, })
        None => out.push(Token::{ kind: TBad("bad number"), pos: start, })
      }
    } else if is_alpha(c) || c == '_' {
      let start = i
      let mut go = true
      while i < n && go {
        let ch = ch_at(src, i)
        if is_alnum(ch) || ch == '_' || ch == '.' {
          i = i + 1
        } else {
          go = false
        }
      }
      out.push(Token::{ kind: TName(src[start:i].to_owned()), pos: start, })
    } else if c == '"' {
      let start = i
      i = i + 1
      let sb = StringBuilder()
      let mut closed = false
      while i < n && !closed {
        let ch = ch_at(src, i)
        i = i + 1
        if ch == '"' {
          closed = true
        } else {
          sb.write_char(ch)
        }
      }
      if closed {
        out.push(Token::{ kind: TStr(sb.to_string()), pos: start, })
      } else {
        out.push(Token::{ kind: TBad("unterminated string"), pos: start, })
      }
    } else {
      let start = i
      i = i + 1
      if c == '<' && i < n {
        let two = ch_at(src, i)
        if two == '>' {
          i = i + 1
          out.push(Token::{ kind: TNe, pos: start, })
        } else if two == '=' {
          i = i + 1
          out.push(Token::{ kind: TLe, pos: start, })
        } else {
          out.push(Token::{ kind: TLt, pos: start, })
        }
      } else if c == '>' && i < n && ch_at(src, i) == '=' {
        i = i + 1
        out.push(Token::{ kind: TGe, pos: start, })
      } else {
        out.push(Token::{ kind: tok_of_char(c), pos: start, })
      }
    }
  }
  out.push(Token::{ kind: TEOF, pos: n, })
  out
}

///|
test "tokenize basics" {
  let ts = tokenize("SUM(A1:B2)+1.5<>\"x\"")
  assert_eq(ts.length(), 11)
  assert_eq(tok_desc(ts[0].kind), "name")
  assert_eq(tok_desc(ts[9].kind), "string")
}
