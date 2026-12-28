// Criteria parsing and matching for SUMIF/COUNTIF/SUMIFS/COUNTIFS/AVERAGEIF.
// Split out of functions.mbt with package-level visibility unchanged.

///|
/// The right-hand side of a `SUMIF`/`COUNTIF` criterion.
priv enum CritOp {
  COpEq
  COpNe
  COpLt
  COpLe
  COpGt
  COpGe
}

///|
/// A parsed criterion: an operator plus either a number or a piece of text.
/// `is_blank` distinguishes the criteria `""` and an empty argument from the
/// number 0, which is the difference between counting empty cells and counting
/// zeroes.
priv struct Crit {
  op : CritOp
  num : Double
  text : String
  is_num : Bool
  is_blank : Bool
}

///|
fn crit_of_number(op : CritOp, x : Double) -> Crit {
  Crit::{ op, num: x, text: "", is_num: true, is_blank: false, }
}

///|
fn crit_of_text(op : CritOp, s : String) -> Crit {
  Crit::{ op, num: 0.0, text: s, is_num: false, is_blank: s.length() == 0, }
}

///|
/// Parses `">=3"`, `"<>x"`, `"hello"`, `3`, `TRUE`. A two-character operator is
/// checked before the one-character one, so `>=` never parses as `>` followed by
/// the text `=3`.
fn crit_parse(v : Value) -> Result[Crit, ErrKind] {
  match v {
    VErr(e) => Err(e)
    VNum(x) => Ok(crit_of_number(COpEq, x))
    VBool(b) => Ok(crit_of_text(COpEq, if b { "TRUE" } else { "FALSE" }))
    VBlank => Ok(crit_of_text(COpEq, ""))
    VStr(s) => {
      let t = trim_spaces_edges(s)
      let mut op = COpEq
      let mut rest = t
      if t.length() >= 2 && ch_at(t, 0) == '<' && ch_at(t, 1) == '=' {
        op = COpLe
        rest = t[2:].trim().to_owned()
      } else if t.length() >= 2 && ch_at(t, 0) == '>' && ch_at(t, 1) == '=' {
        op = COpGe
        rest = t[2:].trim().to_owned()
      } else if t.length() >= 2 && ch_at(t, 0) == '<' && ch_at(t, 1) == '>' {
        op = COpNe
        rest = t[2:].trim().to_owned()
      } else if t.length() >= 1 && ch_at(t, 0) == '>' {
        op = COpGt
        rest = t[1:].trim().to_owned()
      } else if t.length() >= 1 && ch_at(t, 0) == '<' {
        op = COpLt
        rest = t[1:].trim().to_owned()
      } else if t.length() >= 1 && ch_at(t, 0) == '=' {
        op = COpEq
        rest = t[1:].trim().to_owned()
      }
      match parse_num(rest) {
        Some(x) => Ok(crit_of_number(op, x))
        None => Ok(crit_of_text(op, rest))
      }
    }
  }
}

///|
/// Trims leading and trailing whitespace only; `trim_spaces` would also rewrite
/// the inside of a text criterion, which is not what a user typed.
fn trim_spaces_edges(s : String) -> String {
  let mut lo = 0
  let mut hi = s.length()
  while lo < hi && is_space(ch_at(s, lo)) {
    lo = lo + 1
  }
  while hi > lo && is_space(ch_at(s, hi - 1)) {
    hi = hi - 1
  }
  s[lo:hi].to_owned()
}

///|
/// -1, 0 or 1 for the three outcomes of an ordering comparison.
fn order_of(a : Double, b : Double) -> Int32 {
  if a < b {
    -1
  } else if a > b {
    1
  } else {
    0
  }
}

///|
fn crit_holds(op : CritOp, ord : Int32) -> Bool {
  match op {
    COpEq => ord == 0
    COpNe => ord != 0
    COpLt => ord < 0
    COpLe => ord <= 0
    COpGt => ord > 0
    COpGe => ord >= 0
  }
}

///|
/// Does one cell value satisfy a criterion? Comparisons happen inside a type:
/// a number criterion compares with numbers, and every other kind of cell is
/// only ever "not equal" to it. So `COUNTIF(range,"<>1")` counts the numbers that
/// are not 1 *and* every text cell — which is what a user means by "not 1" —
/// while `COUNTIF(range,">1")` never drags text in. An error cell never matches;
/// the caller has already turned a range containing an error into that error.
///
/// Text that *looks* like a number is the exception: a numeric criterion reads
/// `"2"` as 2 before comparing, which is what Excel does (`=COUNTIF(范围,"000123")`
/// counts `"0123"`). This is the one place the engine coerces, and it is the
/// criterion language rather than an expression: `=A1+1` still refuses text.
fn crit_match(c : Crit, v : Value) -> Bool {
  match v {
    VErr(_) => false
    VBlank => crit_is_eq(c.op) && c.is_blank
    VNum(x) =>
      if c.is_num {
        crit_holds(c.op, order_of(x, c.num))
      } else {
        crit_is_ne(c.op)
      }
    other =>
      if c.is_num {
        match parse_num(to_text(other)) {
          Some(x) => crit_holds(c.op, order_of(x, c.num))
          None => crit_is_ne(c.op)
        }
      } else {
        crit_holds(c.op, str_cmp(to_text(other), c.text))
      }
  }
}

///|
fn crit_is_eq(op : CritOp) -> Bool {
  match op {
    COpEq => true
    _ => false
  }
}

///|
fn crit_is_ne(op : CritOp) -> Bool {
  match op {
    COpNe => true
    _ => false
  }
}

///|
fn finish_criteria(
  name : String,
  hits : Int32,
  numeric : Int32,
  sum : Double,
) -> Value {
  if name == "COUNTIF" {
    VNum(hits.to_double())
  } else if name == "AVERAGEIF" {
    if numeric == 0 {
      VErr(EDiv0)
    } else {
      VNum(sum / numeric.to_double())
    }
  } else {
    VNum(sum)
  }
}

///|
/// `SUMIF(range, criteria)` and `SUMIF(range, criteria, sum_range)`, plus
/// `COUNTIF(range, criteria)`.
///
/// The third argument is positional: cell *i* of `sum_range` is added when cell
/// *i* of `range` matches, so the two must have the same shape. Excel stretches a
/// single-cell `sum_range` across the matched rectangle; this engine reports
/// `#VALUE!` instead, because guessing which cells were meant is worse than
/// saying the call is ambiguous.
///
/// A matched cell that holds an error makes the result that error, as in Excel. An
/// error inside the *criterion* range never matches and is skipped — that
/// difference is what the cross-engine comparison pointed out (docs/interop.md).
fn eval_criteria_fn(
  name : String,
  args : Array[Ast],
  values : Array[Value],
  cols : Int32,
) -> Value {
  let max_args = if name == "COUNTIF" { 2 } else { 3 }
  if args.length() < 2 || args.length() > max_args {
    return VErr(EValue)
  }
  let crit = match crit_parse(eval_ast(args[1], values, cols)) {
    Err(e) => return VErr(e)
    Ok(c) => c
  }
  // A single rectangle is walked directly for the common shape: no flat
  // Array[Value] is built for the criterion range (or for the sum range when
  // both rectangles have the same shape). Out-of-sheet cells are #REF!, which
  // never match; when the shapes differ the collect_values fallback below
  // keeps the exact old positional pairing.
  match args[0] {
    ARange(c1, r1, c2, r2) => {
      let lo_c = if c1 < c2 { c1 } else { c2 }
      let hi_c = if c1 < c2 { c2 } else { c1 }
      let lo_r = if r1 < r2 { r1 } else { r2 }
      let hi_r = if r1 < r2 { r2 } else { r1 }
      let rows = rows_of(values, cols)
      let r_lo = if lo_r < 0 { 0 } else { lo_r }
      let r_hi = if hi_r >= rows { rows - 1 } else { hi_r }
      let c_lo = if lo_c < 0 { 0 } else { lo_c }
      let c_hi = if hi_c >= cols { cols - 1 } else { hi_c }
      if args.length() == 2 {
        let mut hits = 0
        let mut numeric = 0
        let mut sum = 0.0
        if crit.is_num {
          // Numeric criterion: hoist the operator and operand out of the
          // rectangle walk and compare numbers directly. `x - target` keeps
          // the old order rule for NaN too: neither side compares so the
          // difference is neither < nor > zero.
          let op = crit.op
          let target = crit.num
          let mut r = r_lo
          while r <= r_hi {
            let base = r * cols
            let mut c = c_lo
            while c <= c_hi {
              match values[base + c] {
                VNum(x) => {
                  let d = x - target
                  let hit = match op {
                    COpEq => !(d < 0.0) && !(d > 0.0)
                    COpNe => d < 0.0 || d > 0.0
                    COpLt => d < 0.0
                    COpLe => !(d > 0.0)
                    COpGt => d > 0.0
                    COpGe => !(d < 0.0)
                  }
                  if hit {
                    hits = hits + 1
                    sum = sum + x
                    numeric = numeric + 1
                  }
                }
                VBlank => ()
                VErr(_) => ()
                other =>
                  match parse_num(to_text(other)) {
                    Some(x) => {
                      let d = x - target
                      let hit = match op {
                        COpEq => !(d < 0.0) && !(d > 0.0)
                        COpNe => d < 0.0 || d > 0.0
                        COpLt => d < 0.0
                        COpLe => !(d > 0.0)
                        COpGt => d > 0.0
                        COpGe => !(d < 0.0)
                      }
                      if hit {
                        hits = hits + 1
                      }
                    }
                    None => if op is COpNe { hits = hits + 1 }
                  }
              }
              c = c + 1
            }
            r = r + 1
          }
        } else {
          let mut r = r_lo
          while r <= r_hi {
            let base = r * cols
            let mut c = c_lo
            while c <= c_hi {
              let v = values[base + c]
              if crit_match(crit, v) {
                hits = hits + 1
                match v {
                  VNum(x) => {
                    sum = sum + x
                    numeric = numeric + 1
                  }
                  _ => ()
                }
              }
              c = c + 1
            }
            r = r + 1
          }
        }
        return finish_criteria(name, hits, numeric, sum)
      }
      if args.length() == 3 {
        match args[2] {
          ARange(d1, s1, d2, s2) => {
            let tlo_c = if d1 < d2 { d1 } else { d2 }
            let thi_c = if d1 < d2 { d2 } else { d1 }
            let tlo_r = if s1 < s2 { s1 } else { s2 }
            let thi_r = if s1 < s2 { s2 } else { s1 }
            if thi_c - tlo_c == hi_c - lo_c && thi_r - tlo_r == hi_r - lo_r {
              let mut hits = 0
              let mut numeric = 0
              let mut sum = 0.0
              let tr_lo = tlo_r + (r_lo - lo_r)
              let tr_hi = tlo_r + (r_hi - lo_r)
              let tc_lo = tlo_c + (c_lo - lo_c)
              let tc_hi = tlo_c + (c_hi - lo_c)
              if r_lo <= r_hi &&
                c_lo <= c_hi &&
                tr_lo >= 0 &&
                tr_hi < rows &&
                tc_lo >= 0 &&
                tc_hi < cols {
                // The sum rectangle stays inside the sheet for the whole walk:
                // no per-cell bounds check or row multiply, just a flat offset.
                let tc_off = tlo_c - lo_c
                let mut r = r_lo
                let mut tr = tr_lo
                while r <= r_hi {
                  let base = r * cols
                  let tbase = tr * cols + tc_off
                  let mut c = c_lo
                  while c <= c_hi {
                    let v = values[base + c]
                    if crit_match(crit, v) {
                      hits = hits + 1
                      match values[tbase + c] {
                        VNum(x) => {
                          sum = sum + x
                          numeric = numeric + 1
                        }
                        VErr(e) => return VErr(e)
                        _ => ()
                      }
                    }
                    c = c + 1
                  }
                  r = r + 1
                  tr = tr + 1
                }
                return finish_criteria(name, hits, numeric, sum)
              }
              let mut r = r_lo
              while r <= r_hi {
                let base = r * cols
                let tr = tlo_r + (r - lo_r)
                let mut c = c_lo
                while c <= c_hi {
                  let v = values[base + c]
                  if crit_match(crit, v) {
                    hits = hits + 1
                    let tc = tlo_c + (c - lo_c)
                    let tv = if tr >= 0 && tr < rows && tc >= 0 && tc < cols {
                      values[tr * cols + tc]
                    } else {
                      VErr(ERef)
                    }
                    match tv {
                      VNum(x) => {
                        sum = sum + x
                        numeric = numeric + 1
                      }
                      VErr(e) => return VErr(e)
                      _ => ()
                    }
                  }
                  c = c + 1
                }
                r = r + 1
              }
              return finish_criteria(name, hits, numeric, sum)
            }
          }
          _ => ()
        }
      }
    }
    _ => ()
  }
  let picked = collect_values([args[0]], values, cols)
  let targets = if args.length() == 3 {
    let sums = collect_values([args[2]], values, cols)
    if sums.length() != picked.length() {
      return VErr(EValue)
    }
    Some(sums)
  } else {
    None
  }
  // An error cell is not a candidate for any criterion: it is skipped rather
  // than propagated. That is Excel's behaviour, it is what COUNT and COUNTA do
  // with a broken cell, and the cross-engine comparison is what pointed the
  // inconsistency out (docs/interop.md).
  let mut hits = 0
  // AVERAGEIF divides by the *numeric* matches, not by the matches: a criterion
  // like "" matches blank cells, and averaging cells that hold nothing is
  // #DIV/0!, not zero. Counting them as hits made `=AVERAGEIF(B1:C4,"")`
  // answer 0 where Excel and mooncalc both answer #DIV/0!.
  let mut numeric = 0
  let mut sum = 0.0
  for i in 0..<picked.length() {
    let v = picked[i]
    if crit_match(crit, v) {
      hits = hits + 1
      match targets {
        Some(t) =>
          match t[i] {
            VNum(x) => {
              sum = sum + x
              numeric = numeric + 1
            }
            VErr(e) => return VErr(e)
            _ => ()
          }
        None =>
          match v {
            VNum(x) => {
              sum = sum + x
              numeric = numeric + 1
            }
            _ => ()
          }
      }
    }
  }
  finish_criteria(name, hits, numeric, sum)
}

///|
/// `SUMIFS(sum_range, range1, crit1, range2, crit2, ...)` and
/// `COUNTIFS(range1, crit1, ...)`.
///
/// Every range must have the same shape; Excel answers `#VALUE!` for mismatched
/// shapes and so does this. Errors inside a criteria range never match (they are
/// skipped, exactly as in `SUMIF`), while an error in a *matched* summed cell
/// propagates.
fn eval_criteria_multi(
  name : String,
  args : Array[Ast],
  values : Array[Value],
  cols : Int32,
) -> Value {
  let is_sum = name == "SUMIFS"
  let start = if is_sum { 1 } else { 0 }
  if args.length() < start + 2 || (args.length() - start) % 2 != 0 {
    return VErr(EValue)
  }
  let crits : Array[Crit] = []
  let mut k = start
  while k + 1 < args.length() {
    let c = match crit_parse(eval_ast(args[k + 1], values, cols)) {
      Err(e) => return VErr(e)
      Ok(c) => c
    }
    crits.push(c)
    k = k + 2
  }
  // Direct path: when every range argument is an ARange of the same shape,
  // walk the rectangles together without flattening any of them. A range with
  // a different shape falls back to the positional collect_values path below.
  let mut direct = true
  let ranges : Array[(Int32, Int32, Int32, Int32)] = []
  let arg_indices : Array[Int32] = []
  if is_sum {
    arg_indices.push(0)
  }
  let mut ai = start
  while ai + 1 < args.length() {
    arg_indices.push(ai)
    ai = ai + 2
  }
  let mut w0 = 0
  let mut h0 = 0
  for idx_i in 0..<arg_indices.length() {
    match args[arg_indices[idx_i]] {
      ARange(c1, r1, c2, r2) => {
        let lo_c = if c1 < c2 { c1 } else { c2 }
        let hi_c = if c1 < c2 { c2 } else { c1 }
        let lo_r = if r1 < r2 { r1 } else { r2 }
        let hi_r = if r1 < r2 { r2 } else { r1 }
        let w = hi_c - lo_c + 1
        let h = hi_r - lo_r + 1
        if idx_i == 0 {
          w0 = w
          h0 = h
        } else if w != w0 || h != h0 {
          direct = false
        }
        ranges.push((lo_c, lo_r, hi_c, hi_r))
      }
      _ => direct = false
    }
  }
  if direct {
    let off = if is_sum { 1 } else { 0 }
    let rows = rows_of(values, cols)
    let mut hits = 0
    let mut sum = 0.0
    // When every range lies inside the sheet, each range contributes only its
    // top-left index: a cell offset is `row * cols + col` added to that, with
    // no per-cell bounds check or rectangle lookup.
    let mut bounded = true
    let starts : Array[Int32] = []
    for ri in 0..<ranges.length() {
      let rg = ranges[ri]
      if rg.0 < 0 || rg.1 < 0 || rg.2 >= cols || rg.3 >= rows {
        bounded = false
      }
      starts.push(rg.1 * cols + rg.0)
    }
    if bounded {
      if crits.length() == 1 {
        let c0 = crits[0]
        let s0 = starts[off]
        if c0.is_num {
          let op = c0.op
          let target = c0.num
          let mut dr = 0
          while dr < h0 {
            let row_off = dr * cols
            let mut dc = 0
            while dc < w0 {
              let pos = row_off + dc
              let v = values[s0 + pos]
              let hit = match v {
                VNum(x) => {
                  let d = x - target
                  match op {
                    COpEq => !(d < 0.0) && !(d > 0.0)
                    COpNe => d < 0.0 || d > 0.0
                    COpLt => d < 0.0
                    COpLe => !(d > 0.0)
                    COpGt => d > 0.0
                    COpGe => !(d < 0.0)
                  }
                }
                VBlank => false
                VErr(_) => false
                other =>
                  match parse_num(to_text(other)) {
                    Some(x) => {
                      let d = x - target
                      match op {
                        COpEq => !(d < 0.0) && !(d > 0.0)
                        COpNe => d < 0.0 || d > 0.0
                        COpLt => d < 0.0
                        COpLe => !(d > 0.0)
                        COpGt => d > 0.0
                        COpGe => !(d < 0.0)
                      }
                    }
                    None => op is COpNe
                  }
              }
              if hit {
                hits = hits + 1
                if is_sum {
                  match values[starts[0] + pos] {
                    VNum(x) => sum = sum + x
                    VErr(e) => return VErr(e)
                    _ => ()
                  }
                }
              }
              dc = dc + 1
            }
            dr = dr + 1
          }
          if is_sum {
            return VNum(sum)
          } else {
            return VNum(hits.to_double())
          }
        }
        let mut dr = 0
        while dr < h0 {
          let row_off = dr * cols
          let mut dc = 0
          while dc < w0 {
            let pos = row_off + dc
            if crit_match(c0, values[s0 + pos]) {
              hits = hits + 1
              if is_sum {
                match values[starts[0] + pos] {
                  VNum(x) => sum = sum + x
                  VErr(e) => return VErr(e)
                  _ => ()
                }
              }
            }
            dc = dc + 1
          }
          dr = dr + 1
        }
        if is_sum {
          return VNum(sum)
        } else {
          return VNum(hits.to_double())
        }
      }
      let mut dr = 0
      while dr < h0 {
        let row_off = dr * cols
        let mut dc = 0
        while dc < w0 {
          let pos = row_off + dc
          let mut ok = true
          let mut jj = 0
          while jj < crits.length() {
            if !crit_match(crits[jj], values[starts[off + jj] + pos]) {
              ok = false
            }
            jj = jj + 1
          }
          if ok {
            hits = hits + 1
            if is_sum {
              match values[starts[0] + pos] {
                VNum(x) => sum = sum + x
                VErr(e) => return VErr(e)
                _ => ()
              }
            }
          }
          dc = dc + 1
        }
        dr = dr + 1
      }
      if is_sum {
        return VNum(sum)
      } else {
        return VNum(hits.to_double())
      }
    }
    let mut dr = 0
    while dr < h0 {
      let mut dc = 0
      while dc < w0 {
        let mut ok = true
        let mut jj = 0
        while jj < crits.length() {
          let rg = ranges[off + jj]
          let rr = rg.1 + dr
          let cc = rg.0 + dc
          let v = if rr >= 0 && rr < rows && cc >= 0 && cc < cols {
            values[rr * cols + cc]
          } else {
            VErr(ERef)
          }
          if !crit_match(crits[jj], v) {
            ok = false
          }
          jj = jj + 1
        }
        if ok {
          hits = hits + 1
          if is_sum {
            let sg = ranges[0]
            let rr = sg.1 + dr
            let cc = sg.0 + dc
            let tv = if rr >= 0 && rr < rows && cc >= 0 && cc < cols {
              values[rr * cols + cc]
            } else {
              VErr(ERef)
            }
            match tv {
              VNum(x) => sum = sum + x
              VErr(e) => return VErr(e)
              _ => ()
            }
          }
        }
        dc = dc + 1
      }
      dr = dr + 1
    }
    if is_sum {
      return VNum(sum)
    } else {
      return VNum(hits.to_double())
    }
  }
  let sums = if is_sum { collect_values([args[0]], values, cols) } else { [] }
  let sets : Array[Array[Value]] = []
  let mut k2 = start
  while k2 + 1 < args.length() {
    sets.push(collect_values([args[k2]], values, cols))
    k2 = k2 + 2
  }
  let n = sets[0].length()
  for i in 0..<sets.length() {
    if sets[i].length() != n {
      return VErr(EValue)
    }
  }
  if is_sum && sums.length() != n {
    return VErr(EValue)
  }
  let mut hits = 0
  let mut sum = 0.0
  for i in 0..<n {
    let mut ok = true
    for j in 0..<sets.length() {
      if !crit_match(crits[j], sets[j][i]) {
        ok = false
      }
    }
    if ok {
      hits = hits + 1
      if is_sum {
        match sums[i] {
          VNum(x) => sum = sum + x
          VErr(e) => return VErr(e)
          _ => ()
        }
      }
    }
  }
  if is_sum {
    VNum(sum)
  } else {
    VNum(hits.to_double())
  }
}

// ---------------------------------------------------------------- 0.2.0 additions
