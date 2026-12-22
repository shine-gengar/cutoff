// Evaluation. Both the incremental engine and the naive oracle call into this
// file, so the two implementations cannot disagree about what a formula means —
// they can only disagree about *when* it is recomputed, which is exactly what
// the differential test measures.

///|
fn rows_of(values : Array[Value], cols : Int32) -> Int32 {
  if cols <= 0 {
    0
  } else {
    values.length() / cols
  }
}

///|
fn cell_index(col : Int32, row : Int32, cols : Int32, rows : Int32) -> Int32? {
  if col < 0 || row < 0 || col >= cols || row >= rows {
    None
  } else {
    Some(row * cols + col)
  }
}

///|
fn read_cell(
  values : Array[Value],
  cols : Int32,
  col : Int32,
  row : Int32,
) -> Value {
  if cols <= 0 || col < 0 || row < 0 || col >= cols {
    return VErr(ERef)
  }
  let i = row * cols + col
  if i < values.length() {
    values[i]
  } else {
    VErr(ERef)
  }
}

///|
fn op_is_cmp(op : BinOp) -> Bool {
  match op {
    BEq => true
    BNe => true
    BLt => true
    BLe => true
    BGt => true
    BGe => true
    _ => false
  }
}

///|
fn str_cmp(a : String, b : String) -> Int32 {
  let n = if a.length() < b.length() { a.length() } else { b.length() }
  let mut i = 0
  while i < n {
    let ca = ch_at(a, i)
    let cb = ch_at(b, i)
    if ca < cb {
      return -1
    }
    if ca > cb {
      return 1
    }
    i = i + 1
  }
  if a.length() < b.length() {
    -1
  } else if a.length() > b.length() {
    1
  } else {
    0
  }
}

///|
fn cmp_num(op : BinOp, x : Double, y : Double) -> Value {
  match op {
    BEq => VBool(x == y)
    BNe => VBool(x != y)
    BLt => VBool(x < y)
    BLe => VBool(x <= y)
    BGt => VBool(x > y)
    BGe => VBool(x >= y)
    _ => VErr(EType)
  }
}

///|
fn cmp_int(op : BinOp, x : Int32, y : Int32) -> Value {
  match op {
    BEq => VBool(x == y)
    BNe => VBool(x != y)
    BLt => VBool(x < y)
    BLe => VBool(x <= y)
    BGt => VBool(x > y)
    BGe => VBool(x >= y)
    _ => VErr(EType)
  }
}

///|
fn cmp_bool(op : BinOp, x : Bool, y : Bool) -> Value {
  match op {
    BEq => VBool(x == y)
    BNe => VBool(x != y)
    _ => VErr(EType)
  }
}

///|
fn cmp_values(op : BinOp, a : Value, b : Value) -> Value {
  match (a, b) {
    (VErr(e), _) => VErr(e)
    (_, VErr(e)) => VErr(e)
    (VNum(x), VNum(y)) => cmp_num(op, x, y)
    (VNum(x), VBlank) => cmp_num(op, x, 0.0)
    (VBlank, VNum(y)) => cmp_num(op, 0.0, y)
    (VBlank, VBlank) => cmp_num(op, 0.0, 0.0)
    (VStr(x), VStr(y)) => cmp_int(op, str_cmp(x, y), 0)
    (VStr(x), VBlank) => cmp_int(op, str_cmp(x, ""), 0)
    (VBlank, VStr(y)) => cmp_int(op, str_cmp("", y), 0)
    (VBool(x), VBool(y)) => cmp_bool(op, x, y)
    _ => VErr(EType)
  }
}

///|
fn pow_value(a : Double, b : Double) -> Value {
  let ei = b.to_int()
  if ei.to_double() != b {
    return VErr(EValue)
  }
  if ei > 64 || ei < -64 {
    return VErr(EValue)
  }
  let n = if ei < 0 { 0 - ei } else { ei }
  let mut acc = 1.0
  let mut i = 0
  while i < n {
    acc = acc * a
    i = i + 1
  }
  if ei < 0 {
    if acc == 0.0 {
      VErr(EDiv0)
    } else {
      VNum(1.0 / acc)
    }
  } else {
    VNum(acc)
  }
}

///|
fn arith(op : BinOp, va : Value, vb : Value) -> Value {
  match (va, vb) {
    (VNum(x), VNum(y)) =>
      match op {
        BAdd => VNum(x + y)
        BSub => VNum(x - y)
        BMul => VNum(x * y)
        BDiv => if y == 0.0 { VErr(EDiv0) } else { VNum(x / y) }
        _ => pow_value(x, y)
      }
    _ =>
      match (to_num(va), to_num(vb)) {
        (Err(e), _) => VErr(e)
        (_, Err(e)) => VErr(e)
        (Ok(x), Ok(y)) =>
          match op {
            BAdd => VNum(x + y)
            BSub => VNum(x - y)
            BMul => VNum(x * y)
            BDiv => if y == 0.0 { VErr(EDiv0) } else { VNum(x / y) }
            _ => pow_value(x, y)
          }
      }
  }
}

///|
/// Expands every argument into a flat value list. Ranges are the only node that
/// produces more than one value; a range used as a scalar has already been
/// rejected by the parser.
fn collect_values(
  args : Array[Ast],
  values : Array[Value],
  cols : Int32,
) -> Array[Value] {
  let out : Array[Value] = []
  let rows = rows_of(values, cols)
  for k in 0..<args.length() {
    match args[k] {
      ARange(c1, r1, c2, r2) => {
        let lo_c = if c1 < c2 { c1 } else { c2 }
        let hi_c = if c1 < c2 { c2 } else { c1 }
        let lo_r = if r1 < r2 { r1 } else { r2 }
        let hi_r = if r1 < r2 { r2 } else { r1 }
        let mut r = lo_r
        while r <= hi_r {
          let mut c = lo_c
          while c <= hi_c {
            match cell_index(c, r, cols, rows) {
              Some(i) => out.push(values[i])
              None => out.push(VErr(ERef))
            }
            c = c + 1
          }
          r = r + 1
        }
      }
      other => out.push(eval_ast(other, values, cols))
    }
  }
  out
}

///|
priv struct Acc {
  mut sum : Double
  mut count : Int32
  mut nonblank : Int32
  mut minv : Double
  mut maxv : Double
  mut has : Bool
  mut first_err : ErrKind?
}

///|
/// Feeds one cell into an aggregate. `tolerant` is true for COUNT and COUNTA,
/// which — as in Excel — ignore error values instead of propagating them: a count
/// of the numbers in a range should not turn into an error because one cell in
/// the range is broken. COUNTA counts the error cell itself, because it is not
/// empty.
fn acc_feed(a : Acc, v : Value, tolerant : Bool) -> Unit {
  match v {
    VNum(x) => {
      a.sum = a.sum + x
      a.count = a.count + 1
      a.nonblank = a.nonblank + 1
      if a.has {
        if x < a.minv {
          a.minv = x
        }
        if x > a.maxv {
          a.maxv = x
        }
      } else {
        a.minv = x
        a.maxv = x
        a.has = true
      }
    }
    VBlank => ()
    VErr(e) =>
      if tolerant {
        a.nonblank = a.nonblank + 1
      } else {
        match a.first_err {
          Some(_) => ()
          None => a.first_err = Some(e)
        }
      }
    _ => a.nonblank = a.nonblank + 1
  }
}

///|
fn is_agg_name(name : String) -> Bool {
  if name == "SUM" {
    return true
  }
  if name == "AVERAGE" {
    return true
  }
  if name == "AVG" {
    return true
  }
  if name == "MIN" {
    return true
  }
  if name == "MAX" {
    return true
  }
  if name == "COUNT" {
    return true
  }
  if name == "COUNTA" {
    return true
  }
  false
}

///|
fn finish_aggregate(name : String, acc : Acc) -> Value {
  match acc.first_err {
    Some(e) => VErr(e)
    None =>
      if name == "SUM" {
        VNum(acc.sum)
      } else if name == "AVERAGE" || name == "AVG" {
        if acc.count == 0 {
          VErr(EDiv0)
        } else {
          VNum(acc.sum / acc.count.to_double())
        }
      } else if name == "MIN" {
        VNum(acc.minv)
      } else if name == "MAX" {
        VNum(acc.maxv)
      } else if name == "COUNT" {
        VNum(acc.count.to_double())
      } else {
        VNum(acc.nonblank.to_double())
      }
  }
}

///|
/// Specialised `SUM`: same semantics as `aggregate_args` (numbers add, errors
/// keep the first error, blanks/text/booleans are ignored, literal text was
/// already rejected by `eval_call`), without an `Acc` allocation or a call per
/// cell.
fn sum_args(args : Array[Ast], values : Array[Value], cols : Int32) -> Value {
  let mut sum = 0.0
  let mut first_err : ErrKind? = None
  let rows = rows_of(values, cols)
  for k in 0..<args.length() {
    match args[k] {
      ARange(c1, r1, c2, r2) => {
        let lo_c = if c1 < c2 { c1 } else { c2 }
        let hi_c = if c1 < c2 { c2 } else { c1 }
        let lo_r = if r1 < r2 { r1 } else { r2 }
        let hi_r = if r1 < r2 { r2 } else { r1 }
        let mut r = lo_r
        while r <= hi_r {
          if r >= 0 && r < rows {
            let base = r * cols
            let mut c = lo_c
            while c <= hi_c && c < 0 {
              if first_err is None {
                first_err = Some(ERef)
              }
              c = c + 1
            }
            while c <= hi_c && c < cols {
              match values[base + c] {
                VNum(x) => sum = sum + x
                VErr(e) => if first_err is None { first_err = Some(e) }
                _ => ()
              }
              c = c + 1
            }
            while c <= hi_c {
              if first_err is None {
                first_err = Some(ERef)
              }
              c = c + 1
            }
          } else {
            let mut c = lo_c
            while c <= hi_c {
              if first_err is None {
                first_err = Some(ERef)
              }
              c = c + 1
            }
          }
          r = r + 1
        }
      }
      other =>
        match eval_ast(other, values, cols) {
          VNum(x) => sum = sum + x
          VErr(e) => if first_err is None { first_err = Some(e) }
          _ => ()
        }
    }
  }
  match first_err {
    Some(e) => VErr(e)
    None => VNum(sum)
  }
}

///|
/// Evaluates an aggregate's arguments straight from the sheet: a range is fed
/// cell by cell through the rectangle (row base + column offset), never through
/// an intermediate `Array[Value]`. A 1000-cell `SUM` used to allocate and fill
/// a 1000-element array before the first addition; the feed order, the #REF!
/// for out-of-sheet cells, and the text/blank/error rules are identical to
/// what flattening the range and folding its values would do.
fn aggregate_args(
  name : String,
  args : Array[Ast],
  values : Array[Value],
  cols : Int32,
) -> Value {
  if name == "SUM" {
    return sum_args(args, values, cols)
  }
  let tolerant = name == "COUNT" || name == "COUNTA"
  let acc = Acc::{
    sum: 0.0,
    count: 0,
    nonblank: 0,
    minv: 0.0,
    maxv: 0.0,
    has: false,
    first_err: None,
  }
  let rows = rows_of(values, cols)
  for k in 0..<args.length() {
    match args[k] {
      ARange(c1, r1, c2, r2) => {
        let lo_c = if c1 < c2 { c1 } else { c2 }
        let hi_c = if c1 < c2 { c2 } else { c1 }
        let lo_r = if r1 < r2 { r1 } else { r2 }
        let hi_r = if r1 < r2 { r2 } else { r1 }
        let mut r = lo_r
        while r <= hi_r {
          if r >= 0 && r < rows {
            let base = r * cols
            let mut c = lo_c
            while c <= hi_c && c < 0 {
              acc_feed(acc, VErr(ERef), tolerant)
              c = c + 1
            }
            while c <= hi_c && c < cols {
              acc_feed(acc, values[base + c], tolerant)
              c = c + 1
            }
            while c <= hi_c {
              acc_feed(acc, VErr(ERef), tolerant)
              c = c + 1
            }
          } else {
            let mut c = lo_c
            while c <= hi_c {
              acc_feed(acc, VErr(ERef), tolerant)
              c = c + 1
            }
          }
          r = r + 1
        }
      }
      other => acc_feed(acc, eval_ast(other, values, cols), tolerant)
    }
  }
  finish_aggregate(name, acc)
}

///|

///|
/// AND / OR over the arguments **as written**, because where a value came from
/// decides how text and blanks are read. Excel ignores text and empty cells that
/// arrive from a reference, and answers `#VALUE!` when nothing logical is left; a
/// literal is an argument in its own right, so `=AND("x")` is a type error. That
/// is the same split `SUM` makes for text: a range is data, a literal is a claim.
/// `NOT` does not split — its one argument is the value itself.
fn bool_fold(
  name : String,
  args : Array[Ast],
  values : Array[Value],
  cols : Int32,
) -> Value {
  let is_and = name == "AND"
  let mut acc = is_and
  let mut seen = false
  for arg in args {
    let from_ref = match arg {
      ARef(_, _) => true
      ARange(_, _, _, _) => true
      _ => false
    }
    for v in collect_values([arg], values, cols) {
      match v {
        VErr(e) => return VErr(e)
        VBlank => ()
        VStr(_) => if from_ref { () } else { return VErr(EType) }
        other =>
          match to_bool(other) {
            Err(e) => return VErr(e)
            Ok(b) => {
              seen = true
              if is_and {
                acc = acc && b
              } else {
                acc = acc || b
              }
            }
          }
      }
    }
  }
  // Every argument was text or empty: Excel has nothing to decide with.
  if !seen {
    return VErr(EValue)
  }
  VBool(acc)
}

///|
fn round_to(x : Double, digits : Int32) -> Double {
  // Digits are clamped: beyond ±12 the scale stops being exactly representable
  // and the 32-bit intermediate would overflow, so rounding would be a lie.
  let d = if digits > 12 { 12 } else if digits < -12 { -12 } else { digits }
  let n = if d < 0 { 0 - d } else { d }
  let mut scale = 1.0
  let mut i = 0
  while i < n {
    scale = scale * 10.0
    i = i + 1
  }
  // Round half away from zero on the scaled value.
  let scaled = if d < 0 { x / scale } else { x * scale }
  if scaled > 1.0e9 || scaled < -1.0e9 {
    return x
  }
  let rounded = if scaled >= 0.0 {
    (scaled + 0.5).to_int()
  } else {
    0 - (0.0 - scaled + 0.5).to_int()
  }
  if d < 0 {
    rounded.to_double() * scale
  } else {
    rounded.to_double() / scale
  }
}

///|
fn eval_if(args : Array[Ast], values : Array[Value], cols : Int32) -> Value {
  if args.length() < 2 {
    return VErr(EValue)
  }
  match to_bool(eval_ast(args[0], values, cols)) {
    Err(e) => VErr(e)
    Ok(cond) =>
      if cond {
        eval_ast(args[1], values, cols)
      } else if args.length() >= 3 {
        eval_ast(args[2], values, cols)
      } else {
        VBlank
      }
  }
}

///|
fn eval_call(
  name : String,
  args : Array[Ast],
  values : Array[Value],
  cols : Int32,
) -> Value {
  if name == "IF" {
    return eval_if(args, values, cols)
  }
  if name == "SUM" {
    // The hottest aggregate: skip the shared aggregate dispatch and the
    // COUNT/COUNTA checks that only apply to the other names.
    for i in 0..<args.length() {
      if args[i] is ALit(VStr(_)) {
        return VErr(EType)
      }
    }
    return sum_args(args, values, cols)
  }
  if is_agg_name(name) {
    // A text *literal* in a numeric aggregate is a type error: the formula says
    // "sum this word". Text that arrives from a cell is skipped instead, because
    // that is what a range means — Excel splits the same way, except that it
    // reads `"5"` as the number 5. This engine does not coerce, so `=SUM("5")`
    // is a type error too. COUNT and COUNTA count values rather than adding
    // them, so a literal is a value to them (0 and 1).
    if name != "COUNT" && name != "COUNTA" {
      for i in 0..<args.length() {
        if args[i] is ALit(VStr(_)) {
          return VErr(EType)
        }
      }
    }
    return aggregate_args(name, args, values, cols)
  }
  if name == "AND" || name == "OR" {
    return bool_fold(name, args, values, cols)
  }
  if name == "NOT" {
    if args.length() != 1 {
      return VErr(EValue)
    }
    match to_bool(eval_ast(args[0], values, cols)) {
      Err(e) => VErr(e)
      Ok(b) => VBool(!b)
    }
  } else if name == "ABS" || name == "INT" || name == "LEN" {
    if args.length() != 1 {
      return VErr(EValue)
    }
    let v = eval_ast(args[0], values, cols)
    if name == "LEN" {
      match text_arg(v) {
        Err(e) => VErr(e)
        Ok(t) => VNum(t.length().to_double())
      }
    } else {
      match to_num(v) {
        Err(e) => VErr(e)
        Ok(x) =>
          if name == "ABS" {
            VNum(if x < 0.0 { 0.0 - x } else { x })
          } else {
            VNum(floor_double(x))
          }
      }
    }
  } else if name == "ROUND" {
    if args.length() < 1 || args.length() > 2 {
      return VErr(EValue)
    }
    match to_num(eval_ast(args[0], values, cols)) {
      Err(e) => VErr(e)
      Ok(x) =>
        if args.length() == 1 {
          VNum(round_to(x, 0))
        } else {
          match to_num(eval_ast(args[1], values, cols)) {
            Err(e) => VErr(e)
            Ok(d) => VNum(round_to(x, d.to_int()))
          }
        }
    }
  } else if name == "CONCAT" {
    // An omitted slot is the empty string here, not the number zero: `=CONCAT(,"a")`
    // is "a" in Excel. Ranges still contribute every cell; a rectangle is
    // walked directly (out-of-sheet cells are #REF!, which propagates).
    let sb = StringBuilder()
    let rows = rows_of(values, cols)
    for k in 0..<args.length() {
      match args[k] {
        AOmitted => ()
        ARange(c1, r1, c2, r2) => {
          let lo_c = if c1 < c2 { c1 } else { c2 }
          let hi_c = if c1 < c2 { c2 } else { c1 }
          let lo_r = if r1 < r2 { r1 } else { r2 }
          let hi_r = if r1 < r2 { r2 } else { r1 }
          if lo_c < 0 || lo_r < 0 || hi_c >= cols || hi_r >= rows {
            return VErr(ERef)
          }
          let mut r = lo_r
          while r <= hi_r {
            let base = r * cols
            let mut c = lo_c
            while c <= hi_c {
              match values[base + c] {
                VErr(e) => return VErr(e)
                other => write_value_text(sb, other)
              }
              c = c + 1
            }
            r = r + 1
          }
        }
        other =>
          match eval_ast(other, values, cols) {
            VErr(e) => return VErr(e)
            v => write_value_text(sb, v)
          }
      }
    }
    VStr(sb.to_string())
  } else {
    // Text, criterion-matching, and error-handling functions live in
    // functions.mbt. The aggregates stay here because they share `Acc`.
    match eval_extra(name, args, values, cols) {
      Some(v) => v
      None => VErr(EName)
    }
  }
}

///|
fn floor_double(x : Double) -> Double {
  let t = x.to_int()
  if t.to_double() > x {
    (t - 1).to_double()
  } else {
    t.to_double()
  }
}

///|
fn eval_ast(ast : Ast, values : Array[Value], cols : Int32) -> Value {
  match ast {
    ALit(v) => v
    AOmitted => VNum(0.0)
    ARef(c, r) => read_cell(values, cols, c, r)
    ARange(_, _, _, _) => VErr(EType)
    AUnary(op, inner) =>
      match eval_ast(inner, values, cols) {
        VNum(x) =>
          match op {
            UMinus => VNum(0.0 - x)
            UPlus => VNum(x)
          }
        other =>
          match to_num(other) {
            Err(e) => VErr(e)
            Ok(x) =>
              match op {
                UMinus => VNum(0.0 - x)
                UPlus => VNum(x)
              }
          }
      }
    ABinary(op, a, b) => {
      // The operands of an arithmetic formula are mostly a cell reference and a
      // literal; handling those two leaves inline avoids two recursive calls on
      // every formula in a chain or a copied column.
      let va = match a {
        ALit(v) => v
        ARef(c, r) => read_cell(values, cols, c, r)
        _ => eval_ast(a, values, cols)
      }
      let vb = match b {
        ALit(v) => v
        ARef(c, r) => read_cell(values, cols, c, r)
        _ => eval_ast(b, values, cols)
      }
      match (va, vb) {
        (VNum(x), VNum(y)) =>
          // Number/number is the overwhelming majority of binary nodes;
          // dispatching it here avoids the two helper calls (`op_is_cmp`,
          // `arith`/`cmp_values`) and their nested matches.
          match op {
            BAdd => VNum(x + y)
            BSub => VNum(x - y)
            BMul => VNum(x * y)
            BDiv => if y == 0.0 { VErr(EDiv0) } else { VNum(x / y) }
            BPow => pow_value(x, y)
            BEq => VBool(x == y)
            BNe => VBool(x != y)
            BLt => VBool(x < y)
            BLe => VBool(x <= y)
            BGt => VBool(x > y)
            BGe => VBool(x >= y)
          }
        _ =>
          if op_is_cmp(op) {
            cmp_values(op, va, vb)
          } else {
            arith(op, va, vb)
          }
      }
    }
    ACall(name, args) => eval_call(name, args, values, cols)
  }
}

///|
fn eval_text(text : String, values : Array[Value], cols : Int32) -> Value {
  match parse_ok(text) {
    Some(ast) => eval_ast(ast, values, cols)
    None => VErr(EParse)
  }
}

///|
test "eval arithmetic and functions" {
  let cols = 4
  let values : Array[Value] = [
    VNum(1.0),
    VNum(2.0),
    VNum(3.0),
    VBlank,
    VNum(10.0),
    VBlank,
    VBlank,
    VBlank,
  ]
  assert_true(value_eq(eval_text("=A1+B1*2", values, cols), VNum(5.0)))
  assert_true(value_eq(eval_text("=SUM(A1:C2)", values, cols), VNum(16.0)))
  assert_true(value_eq(eval_text("=AVERAGE(A1:C1)", values, cols), VNum(2.0)))
  assert_true(value_eq(eval_text("=COUNT(A1:C2)", values, cols), VNum(4.0)))
  assert_true(
    value_eq(eval_text("=IF(A1<0,\"neg\",\"pos\")", values, cols), VStr("pos")),
  )
  assert_true(value_eq(eval_text("=A1/0", values, cols), VErr(EDiv0)))
  assert_true(value_eq(eval_text("=B1^3", values, cols), VNum(8.0)))
  // ROUND inherits IEEE-754 representation: 2.345*100 is slightly below 234.5,
  // so the corpus uses exactly representable inputs instead of folklore.
  assert_true(value_eq(eval_text("=ROUND(1.234,2)", values, cols), VNum(1.23)))
  assert_true(value_eq(eval_text("=ROUND(2.5)", values, cols), VNum(3.0)))
  assert_true(value_eq(eval_text("=ROUND(-2.5)", values, cols), VNum(-3.0)))
  // Negative digits round to the left of the decimal point: this used to return
  // 150 for ROUND(15,-1) because the scale was multiplied back the wrong way.
  assert_true(value_eq(eval_text("=ROUND(15,-1)", values, cols), VNum(20.0)))
  assert_true(
    value_eq(eval_text("=ROUND(1250,-2)", values, cols), VNum(1300.0)),
  )
  assert_true(value_eq(eval_text("=ROUND(-15,-1)", values, cols), VNum(-20.0)))
  assert_true(
    value_eq(eval_text("=CONCAT(\"a\",A1)", values, cols), VStr("a1")),
  )
  assert_true(value_eq(eval_text("=NOPE(1)", values, cols), VErr(EName)))
  assert_true(value_eq(eval_text("=Z99", values, cols), VErr(ERef)))
}
