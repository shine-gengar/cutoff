// A minimal consumer of the library: build a small sheet, edit one cell, print
// what the engine recomputed. No DOM, no JSON — the same calls the page makes.
//
//     moon run examples/recalc

///|
fn pad(s : String, width : Int32) -> String {
  let sb = StringBuilder()
  sb.write_string(s)
  let mut i = s.length()
  while i < width {
    sb.write_char(' ')
    i = i + 1
  }
  sb.to_string()
}

///|
fn dump(sheet : @cutoff.Sheet) -> Unit {
  for r in 0..<sheet.rows {
    let line = StringBuilder()
    for c in 0..<sheet.cols {
      line.write_string(pad(@cutoff.to_text(@cutoff.value_at(sheet, c, r)), 12))
    }
    println(line.to_string())
  }
}

///|
fn main {
  // 1. 一张小发票：字面量、逐行公式、一个区间汇总。
  let sheet = @cutoff.new_sheet(4, 4)
  let cells : Array[(Int32, Int32, String)] = [
    (0, 0, "SKU"),
    (1, 0, "QTY"),
    (2, 0, "PRICE"),
    (3, 0, "AMOUNT"),
    (0, 1, "MB-01"),
    (1, 1, "4"),
    (2, 1, "249"),
    (3, 1, "=B2*C2"),
    (0, 2, "MB-02"),
    (1, 2, "30"),
    (2, 2, "8.5"),
    (3, 2, "=B3*C3"),
    (3, 3, "=SUM(D2:D3)"),
  ]
  ignore(@cutoff.load_cells(sheet, cells))
  ignore(@cutoff.recompute_all(sheet))
  println("-- before any edit")
  dump(sheet)

  // 2. 改一个格子，看引擎报告做了什么。
  let report = @cutoff.set_cell(sheet, 1, 1, "40")
  println("\n-- after B2 = 40")
  println(
    "visited=\{report.visited}  recomputed=\{report.recomputed}  skipped=\{report.skipped}  changed=\{report.changed}",
  )
  dump(sheet)

  // 3. early cutoff：B1 恒等于 5，所以改了 A1 之后传播在 B1 停住，
  //    C1 / D1 显示为 skipped 而不是被重算。
  let chain = @cutoff.new_sheet(4, 1)
  ignore(
    @cutoff.load_cells(chain, [
      (0, 0, "10"),
      (1, 0, "=A1-A1+5"),
      (2, 0, "=B1+1"),
      (3, 0, "=C1+1"),
    ]),
  )
  ignore(@cutoff.recompute_all(chain))
  let cut = @cutoff.set_cell(chain, 0, 0, "42")
  println("\n-- cutoff chain, A1 = 42")
  println(
    "visited=\{cut.visited}  recomputed=\{cut.recomputed}  skipped=\{cut.skipped}  changed=\{cut.changed}",
  )
  dump(chain)

  // 4. 错误也是值：环会沿依赖链向下游污染。
  let broken = @cutoff.new_sheet(3, 1)
  ignore(
    @cutoff.load_cells(broken, [(0, 0, "=B1"), (1, 0, "=A1"), (2, 0, "=A1+1")]),
  )
  ignore(@cutoff.recompute_all(broken))
  println("\n-- a cycle, and the cell downstream of it")
  dump(broken)

  // 5. 命名区间（0.3.0）：公式里写名字，引擎在解析前把它换成区间文本，
  //    所以依赖、环、增量、溯源都不需要知道名字存在。
  let named = @cutoff.new_sheet(3, 3)
  ignore(
    @cutoff.load_cells(named, [
      (0, 0, "10"),
      (1, 0, "20"),
      (2, 0, "=SUM(预算)"),
    ]),
  )
  ignore(@cutoff.set_name(named, "预算", 0, 0, 1, 0))
  ignore(@cutoff.recompute_all(named))
  println("\n-- 预算 = A1:B1, and C1 = =SUM(预算)")
  dump(named)
  for n in @cutoff.names_of(named) {
    println("  " + n.label())
  }

  // 6. 一格是怎么算出来的：子表达式与各自的值。页面右侧的「求值过程」
  //    就是这张表；这里同一份 API 打印出来。
  println("\n-- how C1 got its value")
  for step in @cutoff.explain_cell(named, 2, 0) {
    println("  " + step.text + " = " + step.value)
  }
}
