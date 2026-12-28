// Demo scenarios. Each one is a real sheet built through the same install path
// the editor uses, so nothing here is a mock: the numbers the page shows are
// produced by the same engine that the tests exercise.

///|
fn put(
  out : Array[(Int32, Int32, String)],
  col : Int32,
  row : Int32,
  text : String,
) -> Unit {
  out.push((col, row, text))
}

///|
/// A small invoice: literals, per-row formulas, an aggregate, a rate and a
/// grand total. This is the scenario behind the "发票" preset.
pub fn demo_invoice_rows() -> Array[(Int32, Int32, String)] {
  let out : Array[(Int32, Int32, String)] = []
  put(out, 0, 0, "SKU")
  put(out, 1, 0, "QTY")
  put(out, 2, 0, "PRICE")
  put(out, 3, 0, "AMOUNT")
  put(out, 4, 0, "TIER")
  let skus = ["MB-01", "MB-02", "MB-03", "MB-04", "MB-05"]
  let qtys = [12, 4, 30, 7, 15]
  let prices = [19.9, 249.0, 8.5, 129.0, 42.0]
  for r in 0..<5 {
    let row = r + 1
    put(out, 0, row, skus[r])
    put(out, 1, row, "\{qtys[r]}")
    put(out, 2, row, fmt_num(prices[r]))
    put(out, 3, row, "=B\{row + 1}*C\{row + 1}")
    put(out, 4, row, "=IF(D\{row + 1}>1000,\"A\",\"B\")")
  }
  put(out, 0, 6, "SUBTOTAL")
  put(out, 3, 6, "=SUM(D2:D6)")
  put(out, 0, 7, "TAX 6%")
  put(out, 3, 7, "=ROUND(D7*0.06,2)")
  put(out, 0, 8, "TOTAL")
  put(out, 3, 8, "=D7+D8")
  put(out, 0, 9, "AVG")
  put(out, 3, 9, "=AVERAGE(C2:C6)")
  put(out, 0, 10, "ITEMS")
  put(out, 3, 10, "=SUM(B2:B6)")
  out
}

///|
/// The cutoff scenario: B1 is engineered to stay at 5 no matter what A1 is, so
/// editing A1 must recompute A1 and B1 and then stop. C1..J1 are downstream and
/// must be reported as skipped.
pub fn demo_chain_rows() -> Array[(Int32, Int32, String)] {
  let out : Array[(Int32, Int32, String)] = []
  put(out, 0, 0, "10")
  put(out, 1, 0, "=A1-A1+5")
  for c in 2..<10 {
    let prev = cell_name(c - 1, 0)
    put(out, c, 0, "=\{prev}+1")
  }
  put(out, 0, 2, "DOWN")
  put(out, 1, 2, "=J1*2")
  put(out, 2, 2, "=SUM(C1:J1)")
  out
}

///|
/// A 100k cell sheet: 16 columns of literals, 8 columns of formulas and 40
/// rectangle aggregates. The point is the ratio between "recompute everything"
/// and "recompute what an edit touched".
pub fn demo_grid_rows(
  cols : Int32,
  rows : Int32,
) -> Array[(Int32, Int32, String)] {
  let out : Array[(Int32, Int32, String)] = []
  let lit_cols = 16
  let formula_cols = 8
  for r in 0..<rows {
    for c in 0..<lit_cols {
      if c < cols {
        let v = (r * 7 + c * 3) % 97
        put(out, c, r, "\{v}")
      }
    }
    for c in lit_cols..<(lit_cols + formula_cols) {
      if c < cols {
        let a = cell_name(0, r)
        let b = cell_name(1, r)
        let d = cell_name(3, r)
        let text = match c % 4 {
          0 => "=\{a}+\{b}"
          1 => "=\{a}*2+\{d}"
          2 => "=ROUND((\{a}+\{d})/3,2)"
          _ => "=IF(\{a}>\{b},\{a},\{b})"
        }
        put(out, c, r, text)
      }
    }
  }
  // Rectangle aggregates over the literal columns.
  for c in 0..<8 {
    if c < cols {
      match letters_of_col(c) {
        Some(col) => {
          put(out, lit_cols + formula_cols, c, "=SUM(\{col}1:\{col}\{rows})")
          put(
            out,
            lit_cols + formula_cols + 1,
            c,
            "=AVERAGE(\{col}1:\{col}\{rows})",
          )
        }
        None => ()
      }
    }
  }
  out
}

///|
/// The three demo sheets by name (`invoice`, `chain`, `grid`), as columns, rows and
/// the cells to install; an unknown name falls back to `grid`.
pub fn demo_rows(
  name : String,
) -> (Int32, Int32, Array[(Int32, Int32, String)]) {
  if name == "invoice" {
    (12, 14, demo_invoice_rows())
  } else if name == "chain" {
    (12, 6, demo_chain_rows())
  } else {
    (400, 250, demo_grid_rows(400, 250))
  }
}

///|
test "demo scenarios build" {
  let invoice = demo_invoice_rows()
  assert_true(invoice.length() > 20)
  let chain = demo_chain_rows()
  assert_true(chain.length() >= 12)
  let grid = demo_grid_rows(40, 20)
  assert_true(grid.length() > 400)
}
