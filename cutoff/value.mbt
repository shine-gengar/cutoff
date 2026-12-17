// The value domain. Deliberately small: numbers, strings, booleans, blanks and
// errors. Every propagation rule the engine uses lives here so the incremental
// path and the naive oracle cannot drift apart.

///|
/// The seven error values a cell can hold; `err_code` renders the spreadsheet spelling.
pub enum ErrKind {
  EParse
  ERef
  ECycle
  EDiv0
  EName
  EType
  EValue
}

///|
fn err_eq(a : ErrKind, b : ErrKind) -> Bool {
  match (a, b) {
    (EParse, EParse) => true
    (ERef, ERef) => true
    (ECycle, ECycle) => true
    (EDiv0, EDiv0) => true
    (EName, EName) => true
    (EType, EType) => true
    (EValue, EValue) => true
    _ => false
  }
}

///|
/// The spreadsheet code for an error, e.g. `#DIV/0!`.
pub fn err_code(e : ErrKind) -> String {
  match e {
    EParse => "#PARSE!"
    ERef => "#REF!"
    ECycle => "#CYCLE!"
    EDiv0 => "#DIV/0!"
    EName => "#NAME?"
    EType => "#TYPE!"
    EValue => "#VALUE!"
  }
}

///|
/// Short stable tag (`div0`, `cycle`, …) used by logs and the JSON report.
pub fn err_name(e : ErrKind) -> String {
  match e {
    EParse => "parse"
    ERef => "ref"
    ECycle => "cycle"
    EDiv0 => "div0"
    EName => "name"
    EType => "type"
    EValue => "value"
  }
}

///|
/// A cell value: blank, number, string, boolean or error.
pub enum Value {
  VBlank
  VNum(Double)
  VStr(String)
  VBool(Bool)
  VErr(ErrKind)
}

///|
/// Equality the way the engine means it: NaN equals NaN, an error equals an error
/// of the same kind, and everything else compares by value. “Did this cell change?”
/// is answered with this function, not with `==`.
pub fn value_eq(a : Value, b : Value) -> Bool {
  match (a, b) {
    (VBlank, VBlank) => true
    (VNum(x), VNum(y)) => if x != x { y != y } else { x == y }
    (VStr(x), VStr(y)) => x == y
    (VBool(x), VBool(y)) => x == y
    (VErr(x), VErr(y)) => err_eq(x, y)
    _ => false
  }
}

///|
/// True for `VErr`.
pub fn is_error(v : Value) -> Bool {
  match v {
    VErr(_) => true
    _ => false
  }
}

///|
/// The error kind behind a value, or `None` when the value is not an error.
pub fn error_of(v : Value) -> ErrKind? {
  match v {
    VErr(e) => Some(e)
    _ => None
  }
}

///|
/// Numeric coercion used by arithmetic. Blank cells behave like 0, booleans
/// like 1/0 — the two rules that make spreadsheet demos predictable.
pub fn to_num(v : Value) -> Result[Double, ErrKind] {
  match v {
    VNum(x) => Ok(x)
    VBlank => Ok(0.0)
    VBool(b) => Ok(if b { 1.0 } else { 0.0 })
    VStr(_) => Err(EType)
    VErr(e) => Err(e)
  }
}

///|
/// Boolean coercion used by `IF`/`AND`/`OR`: blank is false, a number is true
/// when non-zero. Text is **not** a boolean: `=NOT("a")` is a type error, as it is
/// in Excel, because "non-empty means true" is exactly the kind of implicit
/// reading this engine refuses (docs/interop.md, 0.1.5).
pub fn to_bool(v : Value) -> Result[Bool, ErrKind] {
  match v {
    VBool(b) => Ok(b)
    VBlank => Ok(false)
    VNum(x) => Ok(x != 0.0)
    VStr(_) => Err(EType)
    VErr(e) => Err(e)
  }
}

///|
/// Text of an argument with errors kept as errors: `=UPPER(1/0)` is `#DIV/0!`,
/// not the string "#DIV/0!". Numbers and booleans still convert, which is what
/// `=LEN(-7)` relies on.
pub fn text_arg(v : Value) -> Result[String, ErrKind] {
  match v {
    VErr(e) => Err(e)
    other => Ok(to_text(other))
  }
}

///|
/// What the cell displays: numbers through `fmt_num`, booleans as TRUE/FALSE,
/// errors as their spreadsheet code.
pub fn to_text(v : Value) -> String {
  match v {
    VBlank => ""
    VNum(x) => fmt_num(x)
    VStr(s) => s
    VBool(b) => if b { "TRUE" } else { "FALSE" }
    VErr(e) => err_code(e)
  }
}

///|
/// `println(value)` and string interpolation print the same text the grid
/// shows (`to_text`), so a consumer does not have to unwrap `Value` by hand.
pub impl Show for Value with fn output(self, logger) {
  logger.write_string(to_text(self))
}

///|
/// JSON has no literal for NaN or infinity, so non-finite numbers are emitted
/// as null and the UI renders them as NaN.
fn num_json(x : Double) -> String {
  if x != x || x > 1.0e308 || x < -1.0e308 {
    "null"
  } else {
    fmt_num(x)
  }
}

///|
fn value_json(v : Value) -> String {
  match v {
    VBlank => jobj([jpair("t", jstr("blank"))])
    VNum(x) => jobj([jpair("t", jstr("num")), jpair("v", num_json(x))])
    VStr(s) => jobj([jpair("t", jstr("str")), jpair("s", jstr(s))])
    VBool(b) => jobj([jpair("t", jstr("bool")), jpair("v", jbool(b))])
    VErr(e) =>
      jobj([
        jpair("t", jstr("err")),
        jpair("code", jstr(err_code(e))),
        jpair("name", jstr(err_name(e))),
      ])
  }
}

///|
test "value_eq and json" {
  assert_true(value_eq(VNum(1.0), VNum(1.0)))
  assert_false(value_eq(VNum(1.0), VNum(2.0)))
  assert_true(value_eq(VBlank, VBlank))
  assert_false(value_eq(VBlank, VNum(0.0)))
  assert_true(value_eq(VErr(ECycle), VErr(ECycle)))
  assert_false(value_eq(VErr(ECycle), VErr(ERef)))
  assert_eq(value_json(VNum(2.5)), "{\"t\":\"num\",\"v\":2.5}")
  assert_eq(to_text(VBlank), "")
  assert_eq(to_text(VErr(ERef)), "#REF!")
  assert_eq("\{VNum(2.5)}", "2.5")
  assert_eq("\{VBlank}", "")
  assert_eq("\{VErr(ERef)}", "#REF!")
}
