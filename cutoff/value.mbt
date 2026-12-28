// The value domain. Deliberately small: numbers, strings, booleans, blanks and
// errors. Every propagation rule the engine uses lives here so the incremental
// path and the naive oracle cannot drift apart.

///|
/// The eight error values a cell can hold; `err_code` renders the spreadsheet spelling.
pub enum ErrKind {
  EParse
  ERef
  ECycle
  EDiv0
  EName
  EType
  EValue
  ENa
}

///|
/// Manual Show (derive(Show) is deprecated in favor of Debug; consumers still
/// print/interpolate errors and `to_num` results).
pub impl Show for ErrKind with fn output(self, logger) {
  logger.write_string(
    match self {
      EParse => "EParse"
      ERef => "ERef"
      ECycle => "ECycle"
      EDiv0 => "EDiv0"
      EName => "EName"
      EType => "EType"
      EValue => "EValue"
      ENa => "ENa"
    },
  )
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
    (ENa, ENa) => true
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
    ENa => "#N/A"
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
    ENa => "na"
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
/// Appends `to_text(v)` to a builder without the intermediate String for
/// numbers; CONCAT and the trace CSV call this once per cell.
fn write_value_text(sb : StringBuilder, v : Value) -> Unit {
  match v {
    VBlank => ()
    VNum(x) => write_fmt_num(sb, x)
    VStr(s) => sb.write_string(s)
    VBool(b) =>
      if b {
        sb.write_string("TRUE")
      } else {
        sb.write_string("FALSE")
      }
    VErr(e) => sb.write_string(err_code(e))
  }
}

///|
/// `println(value)` and string interpolation print the same text the grid
/// shows (`to_text`), so a consumer does not have to unwrap `Value` by hand.
pub impl Show for Value with fn output(self, logger) {
  logger.write_string(to_text(self))
}

///|
fn write_num_json(sb : StringBuilder, x : Double) -> Unit {
  if x != x || x > 1.0e308 || x < -1.0e308 {
    sb.write_string("null")
  } else {
    write_fmt_num(sb, x)
  }
}

///|
/// Appends `value_json(v)` to `sb` without building the per-field strings.
fn write_value_json(sb : StringBuilder, v : Value) -> Unit {
  match v {
    VBlank => sb.write_string("{\"t\":\"blank\"}")
    VNum(x) => {
      sb.write_string("{\"t\":\"num\",\"v\":")
      write_num_json(sb, x)
      sb.write_char('}')
    }
    VStr(s) => {
      sb.write_string("{\"t\":\"str\",\"s\":")
      write_json_string(sb, s)
      sb.write_char('}')
    }
    VBool(b) => {
      sb.write_string("{\"t\":\"bool\",\"v\":")
      sb.write_string(if b { "true" } else { "false" })
      sb.write_char('}')
    }
    VErr(e) => {
      sb.write_string("{\"t\":\"err\",\"code\":")
      write_json_string(sb, err_code(e))
      sb.write_string(",\"name\":")
      write_json_string(sb, err_name(e))
      sb.write_char('}')
    }
  }
}

///|
fn value_json(v : Value) -> String {
  let sb = StringBuilder(capacity=48)
  write_value_json(sb, v)
  sb.to_string()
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
  assert_eq("\{EType}", "EType")
}
