// A deliberately naive reference implementation.
//
// It shares the *evaluator* with the engine (so both agree on semantics) but
// shares none of the incremental machinery: no adjacency lists, no rectangle
// index, no cutoff. It resolves cells by repeated "everything I depend on is
// already resolved" passes, which is exactly the kind of implementation the
// incremental engine is supposed to beat — and to agree with, cell by cell.

///|
fn refs_resolved(
  ast : Ast,
  cols : Int32,
  rows : Int32,
  resolved : Array[Bool],
) -> Bool {
  let cells : Array[(Int32, Int32)] = []
  let rects : Array[(Int32, Int32, Int32, Int32)] = []
  collect_refs(ast, cells, rects)
  for i in 0..<cells.length() {
    match cell_index(cells[i].0, cells[i].1, cols, rows) {
      Some(idx) => if !resolved[idx] { return false }
      None => ()
    }
  }
  for i in 0..<rects.length() {
    let r = rects[i]
    let lo_c = if r.0 < r.2 { r.0 } else { r.2 }
    let hi_c = if r.0 < r.2 { r.2 } else { r.0 }
    let lo_r = if r.1 < r.3 { r.1 } else { r.3 }
    let hi_r = if r.1 < r.3 { r.3 } else { r.1 }
    let mut row = lo_r
    while row <= hi_r {
      let mut col = lo_c
      while col <= hi_c {
        match cell_index(col, row, cols, rows) {
          Some(idx) => if !resolved[idx] { return false }
          None => ()
        }
        col = col + 1
      }
      row = row + 1
    }
  }
  true
}

///|
/// Reference values for a whole sheet. Unresolved cells after the fixed point
/// are the ones that sit on, or downstream of, a cycle.
fn oracle_values(
  cols : Int32,
  rows : Int32,
  formulas : Array[Ast?],
) -> Array[Value] {
  let n = cols * rows
  let values : Array[Value] = Array::make(n, VBlank)
  let resolved : Array[Bool] = Array::make(n, true)
  for i in 0..<n {
    match formulas[i] {
      Some(_) => resolved[i] = false
      None => ()
    }
  }
  let mut passes = 0
  let mut progress = true
  while progress && passes <= n + 1 {
    progress = false
    passes = passes + 1
    for i in 0..<n {
      if resolved[i] {
        continue
      }
      match formulas[i] {
        None => {
          resolved[i] = true
          progress = true
        }
        Some(ast) =>
          if refs_resolved(ast, cols, rows, resolved) {
            values[i] = eval_ast(ast, values, cols)
            resolved[i] = true
            progress = true
          }
      }
    }
  }
  for i in 0..<n {
    if !resolved[i] {
      values[i] = VErr(ECycle)
    }
  }
  values
}

///|
/// Reference values for a sheet described by text, which is how the differential
/// corpus describes sheets.
fn oracle_of_texts(
  cols : Int32,
  rows : Int32,
  texts : Array[String],
) -> Array[Value] {
  let formulas : Array[Ast?] = Array::make(cols * rows, None)
  for i in 0..<texts.length() {
    if i < formulas.length() && texts[i].length() > 0 {
      match parse_cell_text(texts[i]) {
        Ok(ast) => formulas[i] = Some(ast)
        Err(_) => formulas[i] = Some(ALit(VErr(EParse)))
      }
    }
  }
  oracle_values(cols, rows, formulas)
}

///|
/// Deterministic pseudo random generator. The multiplier stays small so the
/// 32-bit arithmetic can never overflow, which keeps the corpus reproducible on
/// every backend.
priv struct Rng {
  mut s : Int32
}

///|
fn new_rng(seed : Int32) -> Rng {
  Rng::{ s: seed % 100003, }
}

///|
fn rng_next(g : Rng) -> Int32 {
  g.s = (g.s * 73 + 41) % 100003
  g.s
}

///|
fn rng_range(g : Rng, n : Int32) -> Int32 {
  if n <= 0 {
    0
  } else {
    rng_next(g) % n
  }
}

///|
fn gen_op(g : Rng) -> String {
  let ops = ["+", "-", "*", "/", "^", "<", ">", "=", "<=", ">=", "<>"]
  ops[rng_range(g, 11)]
}

///|
fn gen_atom(g : Rng, cols : Int32, rows : Int32) -> String {
  let pick = rng_range(g, 100)
  if pick < 50 {
    let col = rng_range(g, cols)
    let row = rng_range(g, rows)
    cell_name(col, row)
  } else if pick < 68 {
    let n = rng_range(g, 20) - 5
    "\{n}"
  } else if pick < 78 {
    "SUM(\{cell_name(rng_range(g, cols), rng_range(g, rows))}:\{cell_name(rng_range(g, cols), rng_range(g, rows))})"
  } else if pick < 84 {
    // A rectangle plus a criterion: the differential test has to agree on the
    // dependency edge as well as on the value.
    let a = cell_name(rng_range(g, cols), rng_range(g, rows))
    let b = cell_name(rng_range(g, cols), rng_range(g, rows))
    "SUMIF(\{a}:\{b},\">\{rng_range(g, 5)}\")"
  } else if pick < 90 {
    "IF(\{gen_atom(g, cols, rows)}\{gen_op(g)}\{gen_atom(g, cols, rows)},\{rng_range(g, 9)},\{rng_range(g, 9)})"
  } else if pick < 95 {
    "ROUND(\{rng_range(g, 100)}.{rng_range(g, 99)},\{rng_range(g, 3)})"
  } else {
    "LEFT(\{cell_name(rng_range(g, cols), rng_range(g, rows))},\{rng_range(g, 4)})"
  }
}

///|
/// A formula that is allowed to be nonsense: the parser rejects some of these and
/// the corpus records that as `#PARSE!`, which both implementations must agree on.
fn gen_formula(g : Rng, cols : Int32, rows : Int32) -> String {
  let pick = rng_range(g, 100)
  if pick < 6 {
    // Occasional malformed text, to keep the parser's error path exercised.
    "=1+"
  } else if pick < 12 {
    // Self reference: the simplest cycle.
    let col = rng_range(g, cols)
    let row = rng_range(g, rows)
    "=\{cell_name(col, row)}"
  } else {
    "=\{gen_atom(g, cols, rows)}\{gen_op(g)}\{gen_atom(g, cols, rows)}"
  }
}

///|
/// Builds a sheet of random cells and an edit script that overwrites some of them.
/// It is public on purpose: the differential test is `gen_corpus` + `oracle_values`,
/// and a consumer that wants the same check on their own engine can reuse both.
pub fn gen_corpus(
  cols : Int32,
  rows : Int32,
  seed : Int32,
  edits : Int32,
) -> (Array[String], Array[(Int32, Int32, String)]) {
  let g = new_rng(seed)
  let texts : Array[String] = Array::make(cols * rows, "")
  for i in 0..<texts.length() {
    let pick = rng_range(g, 100)
    if pick < 45 {
      texts[i] = gen_formula(g, cols, rows)
    } else if pick < 80 {
      texts[i] = "\{rng_range(g, 200) - 20}"
    } else {
      texts[i] = ""
    }
  }
  let ops : Array[(Int32, Int32, String)] = []
  for _ in 0..<edits {
    let col = rng_range(g, cols)
    let row = rng_range(g, rows)
    let text = if rng_range(g, 100) < 70 {
      gen_formula(g, cols, rows)
    } else if rng_range(g, 100) < 50 {
      ""
    } else {
      "\{rng_range(g, 500) - 50}"
    }
    ops.push((col, row, text))
  }
  (texts, ops)
}

///|
test "oracle agrees with itself on a small chain" {
  let texts : Array[String] = ["1", "=A1+1", "=B1+1"]
  let values = oracle_of_texts(3, 1, texts)
  assert_true(value_eq(values[2], VNum(3.0)))
}
