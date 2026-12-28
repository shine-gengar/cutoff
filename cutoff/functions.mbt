// The function catalogue beyond the core aggregates.
//
// Every function here is a pure function of its arguments and the sheet, so the
// incremental engine and the naive oracle cannot disagree about it: both call
// straight into `eval_ast`. What each one has to get right is therefore its
// *semantics*, not its scheduling — which is why each one has a row in
// `functions_wbtest.mbt` rather than a paragraph in a design document.
//
// Three rules hold across the whole file, and they are the ones a spreadsheet
// user will actually trip over:
//
//   1. An error in an argument is propagated unchanged, except by `IFERROR`.
//   2. Arity is checked: too many or too few arguments is `#VALUE!`, never a
//      silently ignored argument.
//   3. `MID`/`LEFT`/`RIGHT`/`LEN` count UTF-16 code units, so a Chinese
//      character is one unit and an emoji is two. That is what the rest of the
//      engine does (`ch_at`), and being consistent with it beats being right
//      about grapheme clusters.

///|
/// Lowercase equivalent, ASCII only, mirroring `upper_of` in util.mbt.
fn lower_of(c : Char) -> Char {
  c.to_ascii_lowercase()
}

///|
/// ASCII-only case mapping, for the same reason `upper_string` is: the engine
/// has no Unicode tables and would rather be honest than half-right.
fn map_case(s : String, up : Bool) -> String {
  let sb = StringBuilder()
  for c in s {
    sb.write_char(if up { upper_of(c) } else { lower_of(c) })
  }
  sb.to_string()
}

///|
/// Spreadsheet `TRIM`: leading and trailing spaces go, and every run of spaces
/// inside collapses to one. Tabs and newlines are left alone, matching Excel.
fn trim_spaces(s : String) -> String {
  let sb = StringBuilder()
  let mut pending = false
  let mut started = false
  for c in s {
    if c == ' ' {
      if started {
        pending = true
      }
    } else {
      if pending {
        sb.write_char(' ')
        pending = false
      }
      sb.write_char(c)
      started = true
    }
  }
  sb.to_string()
}

///|
/// One argument as an integer, for the `n` in `LEFT`/`RIGHT`/`MID`. Values are
/// clamped before the cast so a huge double cannot overflow the conversion.
fn int_arg(
  args : Array[Ast],
  i : Int32,
  values : Array[Value],
  cols : Int32,
) -> Result[Int32, ErrKind] {
  match to_num(eval_ast(args[i], values, cols)) {
    Err(e) => Err(e)
    Ok(x) =>
      if x != x {
        Err(EValue)
      } else if x > 1.0e9 {
        Ok(1000000000)
      } else if x < -1.0e9 {
        Ok(-1000000000)
      } else {
        Ok(x.to_int())
      }
  }
}

///|
/// `LEFT(text, n)`, `RIGHT(text, n)`, `MID(text, start, n)`. `n` defaults to 1
/// for both ends, as in Excel; a negative count is `#VALUE!` rather than an
/// inferred direction, and counts past the end of the string clamp.
fn eval_slice(
  name : String,
  args : Array[Ast],
  values : Array[Value],
  cols : Int32,
) -> Value {
  if args.length() < 1 || args.length() > 3 {
    return VErr(EValue)
  }
  // An omitted text argument is the empty string, as in Excel
  // (`=LEFT(,1)` is ""); `IF` keeps reading an omitted branch as zero.
  let text = if args[0] is AOmitted {
    ""
  } else {
    match text_arg(eval_ast(args[0], values, cols)) {
      Err(e) => return VErr(e)
      Ok(t) => t
    }
  }
  let len = text.length()
  if name == "MID" {
    if args.length() != 3 {
      return VErr(EValue)
    }
    let start = match int_arg(args, 1, values, cols) {
      Err(e) => return VErr(e)
      Ok(x) => x
    }
    let take = match int_arg(args, 2, values, cols) {
      Err(e) => return VErr(e)
      Ok(x) => x
    }
    if start < 1 || take < 0 {
      return VErr(EValue)
    }
    let lo = start - 1
    if lo >= len || take == 0 {
      return VStr("")
    }
    let hi = if take > len - lo { len } else { lo + take }
    return VStr(text[lo.to_int():hi.to_int()].to_owned())
  }
  let take = if args.length() == 2 {
    match int_arg(args, 1, values, cols) {
      Err(e) => return VErr(e)
      Ok(x) => x
    }
  } else if args.length() == 1 {
    1
  } else {
    // LEFT/RIGHT take one or two arguments; a third is a mistake, not a hint.
    return VErr(EValue)
  }
  if take < 0 {
    return VErr(EValue)
  }
  let n = if take > len { len } else { take }
  if name == "RIGHT" {
    VStr(text[(len - n).to_int():len.to_int()].to_owned())
  } else {
    VStr(text[:n.to_int()].to_owned())
  }
}

///|
/// `PRODUCT(a, b, ...)`: multiplication with SUM's rules — blanks and text are
/// skipped, errors propagate, and no numeric argument at all yields 0 the way
/// Excel does, rather than the empty product 1 that would surprise a user.
fn eval_product(
  args : Array[Ast],
  values : Array[Value],
  cols : Int32,
) -> Value {
  // Same rule as SUM and MAX: a text literal is a type error, text from a cell
  // is skipped.
  for i in 0..<args.length() {
    if args[i] is ALit(VStr(_)) {
      return VErr(EType)
    }
  }
  let mut acc = 1.0
  let mut numeric = 0
  let rows = rows_of(values, cols)
  for i in 0..<args.length() {
    match args[i] {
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
              VNum(x) => {
                acc = acc * x
                numeric = numeric + 1
              }
              _ => ()
            }
            c = c + 1
          }
          r = r + 1
        }
      }
      other =>
        match eval_ast(other, values, cols) {
          VErr(e) => return VErr(e)
          VNum(x) => {
            acc = acc * x
            numeric = numeric + 1
          }
          _ => ()
        }
    }
  }
  if numeric == 0 {
    VNum(0.0)
  } else {
    VNum(acc)
  }
}

///|
/// `MOD(a, b)`: the remainder with the sign of the divisor, which is what
/// `a - b*floor(a/b)` gives and what `%` does not for negative operands.
fn eval_mod(a : Double, b : Double) -> Value {
  if b == 0.0 {
    VErr(EDiv0)
  } else {
    VNum(a - b * floor_double(a / b))
  }
}

// ---------------------------------------------------------------- 0.1.8 additions

///|
/// The digits argument of the rounding family: omitted means 0, and `round_dir`
/// clamps the range the way `round_to` does.
fn digits_arg(
  args : Array[Ast],
  i : Int32,
  values : Array[Value],
  cols : Int32,
) -> Result[Int32, ErrKind] {
  if i >= args.length() {
    return Ok(0)
  }
  int_arg(args, i, values, cols)
}

///|
/// `ROUNDUP` (away from zero) and `ROUNDDOWN`/`TRUNC` (toward zero), at the same
/// digits as `ROUND`. Excel's TRUNC and ROUNDDOWN agree for every input this
/// engine can format; both names are kept because a user types one or the other,
/// and a formula copied out of Excel has to keep working.
fn round_dir(x : Double, digits : Int32, away : Bool) -> Double {
  let d = if digits > 12 { 12 } else if digits < -12 { -12 } else { digits }
  let n = if d < 0 { 0 - d } else { d }
  let mut scale = 1.0
  let mut i = 0
  while i < n {
    scale = scale * 10.0
    i = i + 1
  }
  let scaled = if d < 0 { x / scale } else { x * scale }
  // Past 1e15 a double has no fractional part left to round, and the integer
  // conversion below would saturate; return the input rather than a bound.
  if scaled > 1.0e15 || scaled < -1.0e15 {
    return x
  }
  let t = scaled.to_int()
  let whole = t.to_double() == scaled
  let rounded = if !away || whole {
    t
  } else if scaled > 0.0 {
    t + 1
  } else {
    t - 1
  }
  if d < 0 {
    rounded.to_double() * scale
  } else {
    rounded.to_double() / scale
  }
}

///|
/// `ISERROR`, `ISBLANK`, `ISNUMBER`, `ISTEXT`. The point of `ISERROR` in a
/// spreadsheet is to *look at* an error instead of propagating it, so it is the
/// second function after `IFERROR` that is allowed to swallow one.
///
/// A range argument is refused: `=ISERROR(A1:A3)` asks a question about three
/// cells and wants three answers, and this engine has no array results. Saying
/// `#VALUE!` is better than answering about the first cell and staying quiet.
fn eval_is(
  name : String,
  args : Array[Ast],
  values : Array[Value],
  cols : Int32,
) -> Value {
  if args.length() != 1 || args[0] is ARange(_, _, _, _) {
    return VErr(EValue)
  }
  let v = eval_ast(args[0], values, cols)
  if name == "ISERROR" {
    VBool(is_error(v))
  } else if name == "ISBLANK" {
    VBool(v is VBlank)
  } else if name == "ISNUMBER" {
    VBool(v is VNum(_))
  } else {
    VBool(v is VStr(_))
  }
}

///|
/// `MEDIAN(a, b, ...)`: the middle number, or the mean of the two middle ones.
///
/// Same collection rules as the other numeric aggregates: text from a cell is
/// skipped, a text *literal* is a type error, errors propagate. With no numbers
/// at all Excel answers `#NUM!`; this engine has eight error codes and not that
/// one, so it answers `#DIV/0!` — the same complaint `AVERAGE` makes about an
/// empty input. That is a documented gap, not an oversight.
fn eval_median(args : Array[Ast], values : Array[Value], cols : Int32) -> Value {
  if args.length() == 0 {
    return VErr(EValue)
  }
  for i in 0..<args.length() {
    if args[i] is ALit(VStr(_)) {
      return VErr(EType)
    }
  }
  let nums : Array[Double] = []
  let mut has_nan = false
  let rows = rows_of(values, cols)
  for i in 0..<args.length() {
    match args[i] {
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
              VNum(x) => {
                nums.push(x)
                if x != x {
                  has_nan = true
                }
              }
              _ => ()
            }
            c = c + 1
          }
          r = r + 1
        }
      }
      other =>
        match eval_ast(other, values, cols) {
          VErr(e) => return VErr(e)
          VNum(x) => {
            nums.push(x)
            if x != x {
              has_nan = true
            }
          }
          _ => ()
        }
    }
  }
  let n = nums.length()
  if n == 0 {
    return VErr(EDiv0)
  }
  // A column of identical numbers has that number as its median; checking
  // costs one pass at most and skips two quickselect passes on the shape a
  // copied column actually has.
  let first = nums[0]
  let mut all_equal = true
  let mut j = 1
  while j < n && all_equal {
    if nums[j] != first {
      all_equal = false
    }
    j = j + 1
  }
  if all_equal {
    return VNum(first)
  }
  if has_nan {
    // Keep the old comparator-based sort order when a NaN is present: its
    // "neither < nor >" rule makes every comparison with NaN equal.
    nums.sort_by((a, b) => if a < b { -1 } else if a > b { 1 } else { 0 })
    if n % 2 == 1 {
      VNum(nums[n / 2])
    } else {
      VNum((nums[n / 2 - 1] + nums[n / 2]) / 2.0)
    }
  } else if n % 2 == 1 {
    VNum(select_kth(nums, n / 2))
  } else {
    VNum((select_kth(nums, n / 2 - 1) + select_kth(nums, n / 2)) / 2.0)
  }
}

///|
/// The k-th smallest value (0-based) by three-way quickselect. The three-way
/// partition keeps a sheet of mostly-identical numbers (the common shape for a
/// copied column) linear instead of quadratic; the mean of the two middles for
/// an even count calls this twice on the same array, which is fine because
/// selection does not depend on order.
fn select_kth(a : Array[Double], k : Int32) -> Double {
  let mut lo = 0
  let mut hi = a.length() - 1
  while lo <= hi {
    if lo == hi {
      return a[lo]
    }
    let pivot = a[(lo + hi) / 2]
    let mut lt = lo
    let mut i = lo
    let mut gt = hi
    while i <= gt {
      let x = a[i]
      if x < pivot {
        a[i] = a[lt]
        a[lt] = x
        lt = lt + 1
        i = i + 1
      } else if x > pivot {
        a[i] = a[gt]
        a[gt] = x
        gt = gt - 1
      } else {
        i = i + 1
      }
    }
    if k < lt {
      hi = lt - 1
    } else if k > gt {
      lo = gt + 1
    } else {
      return pivot
    }
  }
  0.0
}

///|
/// `CHOOSE(index, a, b, ...)`: the index-th choice, one-based.
///
/// Only the chosen argument is evaluated. Excel is lazy here — `=CHOOSE(1,1,1/0)`
/// is 1, not `#DIV/0!` — and mooncalc agrees, so a lazy CHOOSE is the behaviour
/// a pasted formula expects. An index outside `1..n` is `#VALUE!`.
fn eval_choose(args : Array[Ast], values : Array[Value], cols : Int32) -> Value {
  if args.length() < 2 {
    return VErr(EValue)
  }
  let x = match to_num(eval_ast(args[0], values, cols)) {
    Err(e) => return VErr(e)
    Ok(x) => x
  }
  if x != x {
    return VErr(EValue)
  }
  let picked = x.to_int()
  if picked < 1 || picked > args.length() - 1 {
    return VErr(EValue)
  }
  eval_ast(args[picked], values, cols)
}

///|
/// `FIND(needle, haystack, [start])`: the one-based position of `needle`,
/// case-sensitive, or `#VALUE!` when it is not there. `start` is one-based and
/// clamps nothing: a start past the end is `#VALUE!`, as in Excel.
fn eval_find(args : Array[Ast], values : Array[Value], cols : Int32) -> Value {
  if args.length() < 2 || args.length() > 3 {
    return VErr(EValue)
  }
  let needle = match text_arg(eval_ast(args[0], values, cols)) {
    Err(e) => return VErr(e)
    Ok(s) => s
  }
  let hay = match text_arg(eval_ast(args[1], values, cols)) {
    Err(e) => return VErr(e)
    Ok(s) => s
  }
  let start = if args.length() == 3 {
    match int_arg(args, 2, values, cols) {
      Err(e) => return VErr(e)
      Ok(n) => n
    }
  } else {
    1
  }
  let n_hay = hay.length()
  if start < 1 || start > n_hay + 1 {
    return VErr(EValue)
  }
  let n_needle = needle.length()
  if n_needle == 0 {
    // Excel reports the start position for an empty needle.
    return VNum(start.to_double())
  }
  let mut i = start - 1
  while i + n_needle <= n_hay {
    if hay[i.to_int():i.to_int() + n_needle.to_int()].to_owned() == needle {
      return VNum((i + 1).to_double())
    }
    i = i + 1
  }
  VErr(EValue)
}

///|
/// `SUBSTITUTE(text, old, new, [instance])`: replace every occurrence, or only
/// the `instance`-th one. An empty `old` leaves the text alone rather than
/// inserting `new` between every character.
fn eval_substitute(
  args : Array[Ast],
  values : Array[Value],
  cols : Int32,
) -> Value {
  if args.length() < 3 || args.length() > 4 {
    return VErr(EValue)
  }
  let text = match text_arg(eval_ast(args[0], values, cols)) {
    Err(e) => return VErr(e)
    Ok(s) => s
  }
  let old = match text_arg(eval_ast(args[1], values, cols)) {
    Err(e) => return VErr(e)
    Ok(s) => s
  }
  let fresh = match text_arg(eval_ast(args[2], values, cols)) {
    Err(e) => return VErr(e)
    Ok(s) => s
  }
  let only = if args.length() == 4 {
    match int_arg(args, 3, values, cols) {
      Err(e) => return VErr(e)
      Ok(n) => n
    }
  } else {
    0
  }
  if only < 0 {
    return VErr(EValue)
  }
  if old.length() == 0 {
    return VStr(text)
  }
  let sb = StringBuilder()
  let n = text.length()
  let m = old.length()
  let mut i = 0
  let mut hits = 0
  while i < n {
    let room = i + m <= n
    let hit = if room {
      text[i.to_int():i.to_int() + m.to_int()].to_owned() == old
    } else {
      false
    }
    if hit {
      hits = hits + 1
      if only == 0 || hits == only {
        sb.write_string(fresh)
      } else {
        sb.write_string(old)
      }
      i = i + m
    } else {
      sb.write_char(ch_at(text, i))
      i = i + 1
    }
  }
  VStr(sb.to_string())
}

///|
/// `SQRT(x)`. A negative argument is `#VALUE!` here where Excel and mooncalc say
/// `#NUM!`: this engine has eight error codes and not that one, and inventing an
/// eighth for a single function would dilute the meaning of the other seven.
fn eval_sqrt(args : Array[Ast], values : Array[Value], cols : Int32) -> Value {
  if args.length() != 1 {
    return VErr(EValue)
  }
  match to_num(eval_ast(args[0], values, cols)) {
    Err(e) => VErr(e)
    Ok(x) => if x < 0.0 { VErr(EValue) } else { VNum(x.sqrt()) }
  }
}

// ---------------------------------------------------------------- 0.3.48 additions

///|
/// Normalised rectangle behind `INDEX`/`MATCH`'s array argument. Only a range
/// (or a single cell) names a reference; an arbitrary expression does not.
fn range_bounds_of(arg : Ast) -> (Int32, Int32, Int32, Int32)? {
  match arg {
    ARange(c1, r1, c2, r2) => {
      let lo_c = if c1 < c2 { c1 } else { c2 }
      let hi_c = if c1 < c2 { c2 } else { c1 }
      let lo_r = if r1 < r2 { r1 } else { r2 }
      let hi_r = if r1 < r2 { r2 } else { r1 }
      Some((lo_c, lo_r, hi_c, hi_r))
    }
    ARef(c, r) => Some((c, r, c, r))
    _ => None
  }
}

///|
/// One integer index argument for `INDEX`/`MATCH`. Excel truncates a fractional
/// index; NaN and values outside the Int32-safe range are `#VALUE!`.
fn index_arg(
  arg : Ast,
  values : Array[Value],
  cols : Int32,
) -> Result[Int32, ErrKind] {
  match to_num(eval_ast(arg, values, cols)) {
    Err(e) => Err(e)
    Ok(x) =>
      if x != x {
        Err(EValue)
      } else if x > 1.0e9 || x < -1.0e9 {
        Err(EValue)
      } else {
        Ok(x.to_int())
      }
  }
}

///|
/// `INDEX(array, row_num, [column_num])`: the one-based cell inside a range.
///
/// Only the scalar form is implemented (no array/spill results): a zero index,
/// a two-dimensional range with `column_num` omitted, or a non-range argument is
/// `#VALUE!`; an index past the range is `#REF!`. This is the shape real workbook
/// formulas use through `INDEX(range, MATCH(...), MATCH(...))`.
fn eval_index(args : Array[Ast], values : Array[Value], cols : Int32) -> Value {
  if args.length() < 2 || args.length() > 3 {
    return VErr(EValue)
  }
  let bounds = match range_bounds_of(args[0]) {
    Some(b) => b
    None => return VErr(EValue)
  }
  let (lo_c, lo_r, hi_c, hi_r) = bounds
  let nrows = hi_r - lo_r + 1
  let ncols = hi_c - lo_c + 1
  let row_num = match index_arg(args[1], values, cols) {
    Err(e) => return VErr(e)
    Ok(n) => n
  }
  if row_num < 1 {
    return VErr(EValue)
  }
  let (rr, cc) = if args.length() == 3 {
    let col_num = match index_arg(args[2], values, cols) {
      Err(e) => return VErr(e)
      Ok(n) => n
    }
    if col_num < 1 {
      return VErr(EValue)
    }
    (row_num, col_num)
  } else if ncols == 1 {
    (row_num, 1)
  } else if nrows == 1 {
    (1, row_num)
  } else {
    // A 2-D range needs both indices; returning a whole row would be an array.
    return VErr(EValue)
  }
  if rr > nrows || cc > ncols {
    return VErr(ERef)
  }
  read_cell(values, cols, lo_c + cc - 1, lo_r + rr - 1)
}

///|
/// Comparable ordering for `MATCH`: `None` when the two values are different
/// kinds (numbers never match text, matching the rest of the engine). Text
/// comparison is ASCII case-insensitive, as in Excel.
fn match_cmp(a : Value, b : Value) -> Int32? {
  match (a, b) {
    (VNum(x), VNum(y)) => Some(order_of(x, y))
    (VStr(x), VStr(y)) => Some(str_cmp(map_case(x, false), map_case(y, false)))
    (VBool(x), VBool(y)) => Some(if x == y { 0 } else if x { 1 } else { -1 })
    (VBlank, VBlank) => Some(0)
    _ => None
  }
}

///|
/// Exact `MATCH` equality (case-insensitive for text; no wildcard expansion).
fn match_eq(a : Value, b : Value) -> Bool {
  match match_cmp(a, b) {
    Some(0) => true
    _ => false
  }
}

///|
/// `MATCH(lookup_value, lookup_array, [match_type])`: one-based position of the
/// lookup value in a single row or column range. `match_type` defaults to 1
/// (largest value <= lookup in ascending data); 0 is exact, -1 is smallest
/// value >= lookup in descending data. Not found, or a 2-D lookup array, is
/// `#N/A` — the new eighth error kind added with this function. Error cells
/// inside the range are skipped, matching the tolerant aggregate rule.
fn eval_match(args : Array[Ast], values : Array[Value], cols : Int32) -> Value {
  if args.length() < 2 || args.length() > 3 {
    return VErr(EValue)
  }
  let lookup = eval_ast(args[0], values, cols)
  match lookup {
    VErr(e) => return VErr(e)
    _ => ()
  }
  let bounds = match range_bounds_of(args[1]) {
    Some(b) => b
    None => return VErr(EValue)
  }
  let (lo_c, lo_r, hi_c, hi_r) = bounds
  if lo_c < 0 || lo_r < 0 || hi_c >= cols || hi_r >= rows_of(values, cols) {
    return VErr(ERef)
  }
  let nrows = hi_r - lo_r + 1
  let ncols = hi_c - lo_c + 1
  if nrows > 1 && ncols > 1 {
    return VErr(ENa)
  }
  let mode = if args.length() == 3 {
    match index_arg(args[2], values, cols) {
      Err(e) => return VErr(e)
      Ok(n) => if n > 0 { 1 } else if n < 0 { -1 } else { 0 }
    }
  } else {
    1
  }
  let count = if nrows == 1 { ncols } else { nrows }
  let mut best = 0
  let mut k = 0
  while k < count {
    let c = if nrows == 1 { lo_c + k } else { lo_c }
    let r = if nrows == 1 { lo_r } else { lo_r + k }
    let v = read_cell(values, cols, c, r)
    match v {
      VErr(_) => ()
      _ =>
        if mode == 0 {
          if match_eq(lookup, v) {
            return VNum((k + 1).to_double())
          }
        } else {
          match match_cmp(v, lookup) {
            None => ()
            Some(ord) =>
              if mode == 1 {
                if ord <= 0 {
                  best = k + 1
                } else if best > 0 {
                  break
                }
              } else if ord >= 0 {
                best = k + 1
              } else if best > 0 {
                break
              }
          }
        }
    }
    k = k + 1
  }
  if best > 0 {
    VNum(best.to_double())
  } else {
    VErr(ENa)
  }
}

///|
/// Dispatch for everything not handled in `eval_call`. Returning `None` leaves
/// the name to be reported as `#NAME?`.
fn eval_extra(
  name : String,
  args : Array[Ast],
  values : Array[Value],
  cols : Int32,
) -> Value? {
  if name == "SUMIF" || name == "COUNTIF" || name == "AVERAGEIF" {
    return Some(eval_criteria_fn(name, args, values, cols))
  }
  if name == "SUMIFS" || name == "COUNTIFS" {
    return Some(eval_criteria_multi(name, args, values, cols))
  }
  if name == "ISERROR" ||
    name == "ISBLANK" ||
    name == "ISNUMBER" ||
    name == "ISTEXT" {
    return Some(eval_is(name, args, values, cols))
  }
  if name == "MEDIAN" {
    return Some(eval_median(args, values, cols))
  }
  if name == "ROUNDUP" || name == "ROUNDDOWN" || name == "TRUNC" {
    if args.length() < 1 || args.length() > 2 {
      return Some(VErr(EValue))
    }
    let x = match to_num(eval_ast(args[0], values, cols)) {
      Err(e) => return Some(VErr(e))
      Ok(x) => x
    }
    let d = match digits_arg(args, 1, values, cols) {
      Err(e) => return Some(VErr(e))
      Ok(d) => d
    }
    return Some(VNum(round_dir(x, d, name == "ROUNDUP")))
  }
  if name == "POWER" {
    if args.length() != 2 {
      return Some(VErr(EValue))
    }
    let a = match to_num(eval_ast(args[0], values, cols)) {
      Err(e) => return Some(VErr(e))
      Ok(x) => x
    }
    let b = match to_num(eval_ast(args[1], values, cols)) {
      Err(e) => return Some(VErr(e))
      Ok(y) => y
    }
    return Some(pow_value(a, b))
  }
  if name == "CHOOSE" {
    return Some(eval_choose(args, values, cols))
  }
  if name == "FIND" {
    return Some(eval_find(args, values, cols))
  }
  if name == "SUBSTITUTE" {
    return Some(eval_substitute(args, values, cols))
  }
  if name == "SQRT" {
    return Some(eval_sqrt(args, values, cols))
  }
  if name == "INDEX" {
    return Some(eval_index(args, values, cols))
  }
  if name == "MATCH" {
    return Some(eval_match(args, values, cols))
  }
  if name == "LEFT" || name == "RIGHT" || name == "MID" {
    return Some(eval_slice(name, args, values, cols))
  }
  if name == "PRODUCT" {
    return Some(eval_product(args, values, cols))
  }
  if name == "IFERROR" {
    if args.length() != 2 {
      return Some(VErr(EValue))
    }
    let v = eval_ast(args[0], values, cols)
    return Some(
      match v {
        VErr(_) => eval_ast(args[1], values, cols)
        _ => v
      },
    )
  }
  if name == "MOD" {
    if args.length() != 2 {
      return Some(VErr(EValue))
    }
    let a = match to_num(eval_ast(args[0], values, cols)) {
      Err(e) => return Some(VErr(e))
      Ok(x) => x
    }
    let b = match to_num(eval_ast(args[1], values, cols)) {
      Err(e) => return Some(VErr(e))
      Ok(x) => x
    }
    return Some(eval_mod(a, b))
  }
  if name == "UPPER" || name == "LOWER" || name == "TRIM" {
    if args.length() != 1 {
      return Some(VErr(EValue))
    }
    let s = match text_arg(eval_ast(args[0], values, cols)) {
      Err(e) => return Some(VErr(e))
      Ok(t) => t
    }
    if name == "UPPER" {
      return Some(VStr(map_case(s, true)))
    }
    if name == "LOWER" {
      return Some(VStr(map_case(s, false)))
    }
    return Some(VStr(trim_spaces(s)))
  }
  None
}
