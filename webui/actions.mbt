// UI actions beyond direct cell editing: demo loading, comparison, error
// injection, search, named ranges, exports/imports, persistence and replay.
// Split out of main.mbt with package-level visibility unchanged.

///|
fn load_demo(name : String) -> Unit {
  let a = app()
  a.replay_gen = a.replay_gen + 1
  a.replaying = false
  let demo = if is_demo(name) { name } else { "invoice" }
  let spec = @engine.demo_rows(demo)
  let sheet = @engine.new_sheet(spec.0, spec.1)
  ignore(@engine.load_cells(sheet, spec.2))
  let rep = @engine.recompute_all(sheet)
  a.sheet = sheet
  a.undo = []
  a.redo = []
  a.sel_col = 0
  a.sel_row = 0
  a.col_offset = 0
  a.report = rep
  a.log = []
  a.has_cmp = false
  a.last_ms = -1.0
  let bar = qs("#hscroll")
  if !absent(bar) {
    set_scroll_left(bar, 0.0)
  }
  refresh_all(a)
  sync_demo_buttons(demo)
  let labels = if demo == "chain" {
    "B1 = A1-A1+5 恒为 5：改 A1 之后，下游应该全部被 cutoff"
  } else if demo == "grid" {
    "10 万格：编辑任意一格，再点「全量重算 vs 增量」对比耗时"
  } else {
    "发票场景：试试双击 B2 直接改，看哪些格子被重算"
  }
  let prefix = if demo == name {
    ""
  } else {
    "未知场景「\{name}」，已载入发票示例 · "
  }
  toast("\{prefix}\{labels}")
  schedule_save(a)
}

///|
fn compare() -> Unit {
  let a = app()
  let col = a.sel_col
  let row = a.sel_row
  let text = @engine.text_at(a.sheet, col, row)
  let t0 = now_ms()
  let inc = @engine.set_cell(a.sheet, col, row, text)
  let inc_ms = now_ms() - t0
  let t1 = now_ms()
  let full = @engine.recompute_all(a.sheet)
  let full_ms = now_ms() - t1
  a.report = inc
  a.replay_gen = a.replay_gen + 1
  a.replaying = false
  a.last_ms = inc_ms
  a.has_cmp = true
  a.cmp_inc_ms = inc_ms
  a.cmp_full_ms = full_ms
  a.cmp_inc_n = inc.recomputed
  a.cmp_full_n = full.recomputed
  let ratio = full_ms / (if inc_ms < 0.01 { 0.01 } else { inc_ms })
  push_log(
    a,
    "对照实验",
    "增量 \{inc.recomputed} 格 / 全量 \{full.recomputed} 格",
    "×\{fixed1(ratio)}",
  )
  refresh_all(a)
  toast(
    "增量 \{fixed2(inc_ms)}ms（\{inc.recomputed} 格） · 全量 \{fixed2(full_ms)}ms（\{full.recomputed} 格）",
  )
}

///|
fn inject(kind : String) -> Unit {
  let a = app()
  if kind == "cycle" {
    set_cell_ui(1, 1, "=C2")
    set_cell_ui(2, 1, "=B2")
    toast("B2 ↔ C2 形成环，相关格子显示 #CYCLE!")
  } else if kind == "ref" {
    set_cell_ui(a.sel_col, a.sel_row, "=ZZZ999")
    toast("越界引用 → #REF!")
  } else if kind == "div0" {
    set_cell_ui(a.sel_col, a.sel_row, "=A1/0")
    toast("除以零 → #DIV/0!")
  } else if kind == "parse" {
    set_cell_ui(a.sel_col, a.sel_row, "=1+")
    toast("解析失败 → #PARSE!")
  }
}

// ---------------------------------------------------------------- csv

///|
/// Highlights every cell whose text or displayed value contains the query and
/// jumps to the first hit. The list lives in `App.hits`, so a re-render (an
/// edit, a scroll, a selection) keeps the highlight instead of dropping it.
fn run_find(query : String) -> Unit {
  let a = app()
  let found = @engine.find_all(a.sheet, query, 500)
  let hits : Array[Int32] = []
  for p in found {
    hits.push(p.1 * a.sheet.cols + p.0)
  }
  a.hits = hits
  if found.length() == 0 {
    render_grid(a)
    toast(
      if query.length() == 0 {
        "输入要查找的内容"
      } else {
        "没有找到「\{query}」"
      },
    )
    return
  }
  let first = found[0]
  select_cell(first.0, first.1)
  toast(
    "找到 \{found.length()} 格，已跳到 \{@engine.cell_name(first.0, first.1)}",
  )
}

///|
/// Names the current selection. The rules live in the engine (`check_name`), so a
/// bad name is refused with the rule that failed and nothing lands; a good one is
/// substituted into every formula that mentions it, which is why the grid and the
/// panels are refreshed from the report `set_name` returns.
fn define_name() -> Unit {
  let a = app()
  let input = by_id("name-input")
  if absent(input) {
    return
  }
  let name = el_value(input)
  let c1 = if a.sel_col < a.sel_col2 { a.sel_col } else { a.sel_col2 }
  let c2 = if a.sel_col < a.sel_col2 { a.sel_col2 } else { a.sel_col }
  let r1 = if a.sel_row < a.sel_row2 { a.sel_row } else { a.sel_row2 }
  let r2 = if a.sel_row < a.sel_row2 { a.sel_row2 } else { a.sel_row }
  let failure = try {
    let rep = @engine.set_name(a.sheet, name, c1, r1, c2, r2)
    a.report = rep
    a.replay_gen = a.replay_gen + 1
    a.replaying = false
    a.has_cmp = false
    a.last_ms = 0.0
    push_log(
      a,
      "定义名称 \{name}",
      "重算 \{rep.recomputed} · 跳过 \{rep.skipped} · 变化 \{rep.changed}",
      "",
    )
    None
  } catch {
    e => Some(e)
  }
  match failure {
    Some(e) => toast(@engine.name_error_msg(e))
    None => {
      let label = if c1 == c2 && r1 == r2 {
        @engine.cell_name(c1, r1)
      } else {
        @engine.cell_name(c1, r1) + ":" + @engine.cell_name(c2, r2)
      }
      toast("已定义 \{name} = \{label}，公式里可以直接写 \{name}")
      refresh_all(a)
      schedule_save(a)
    }
  }
}

///|
/// Removes the name typed in the box. Cells that used it keep their text and go
/// back to `#PARSE!`, which is what Excel answers for a name it cannot find.
fn remove_named() -> Unit {
  let a = app()
  let input = by_id("name-input")
  if absent(input) {
    return
  }
  let name : String = "\{el_value(input).trim()}"
  if name.length() == 0 {
    toast("先在名称框里写上要删的名字")
    return
  }
  if @engine.remove_name(a.sheet, name) {
    a.replay_gen = a.replay_gen + 1
    a.replaying = false
    toast("已删除名称 \{name}")
    refresh_all(a)
    schedule_save(a)
  } else {
    toast("没有叫 \{name} 的名称")
  }
}

///|
/// Downloads the cells the selected cell is computed from. The CSV is built by
/// the engine, so what a reviewer gets is the engine's own view of the graph —
/// sorted, quoted, re-loadable — rather than a reconstruction in the page.
fn export_slice() -> Unit {
  let a = app()
  let cells = @engine.slice_cells(a.sheet, a.sel_col, a.sel_row)
  let name = "cutoff-slice-\{@engine.cell_name(a.sel_col, a.sel_row)}.csv"
  download_text(
    name,
    "text/csv;charset=utf-8",
    @engine.slice_csv(a.sheet, a.sel_col, a.sel_row),
  )
  push_log(
    a,
    "依赖切片",
    "\{@engine.cell_name(a.sel_col, a.sel_row)} 的依赖闭包",
    "\{cells.length()} 格",
  )
  render_side(a)
  toast(
    "已导出 \{@engine.cell_name(a.sel_col, a.sel_row)} 的依赖切片（\{cells.length()} 格）",
  )
}

///|
/// Downloads the last sweep as one row per visited cell. The file is built from
/// the same `RecalcReport` the graph and the counters read, so it cannot disagree
/// with what the page is showing: `changed=no` on an `input_changed` row is the
/// cutoff itself, and the `cutoff` rows below it are the wave that never came.
fn export_trace() -> Unit {
  let a = app()
  download_text(
    "cutoff-trace-\{today()}.csv",
    "text/csv;charset=utf-8",
    @engine.trace_csv(a.sheet, a.report),
  )
  // The file is the trace, and the trace is capped: say which of the two a reader
  // has, so a 512-row file is not mistaken for a 2040-cell sweep.
  let rows = @engine.trace_rows(a.report)
  let note = if @engine.trace_truncated(a.report) {
    "\{a.report.visited} 格（trace 留前 \{rows} 格）"
  } else {
    "\{a.report.visited} 格"
  }
  push_log(a, "传播报告", "本次重算的逐格原因", note)
  render_side(a)
  toast("已导出本次重算的传播报告（\{note}）")
}

///|
/// Downloads the same sweep as one self-contained HTML page: counters, an
/// inline SVG of the propagation subgraph, and the trace rows. It opens from
/// disk with no server and no network.
fn export_trace_html() -> Unit {
  let a = app()
  download_text(
    "cutoff-report-\{today()}.html",
    "text/html;charset=utf-8",
    @engine.trace_html(a.sheet, a.report),
  )
  let rows = @engine.trace_rows(a.report)
  let note = if @engine.trace_truncated(a.report) {
    "\{a.report.visited} 格（trace 留前 \{rows} 格）"
  } else {
    "\{a.report.visited} 格"
  }
  push_log(
    a, "传播报告 HTML", "单文件离线报告（计数 + 子图 + 逐格 trace）",
    note,
  )
  render_side(a)
  toast("已导出单文件 HTML 传播报告（\{note}）")
}

///|
/// Opens the selected cell's dependency closure as a workbook of its own: same
/// shape, same addresses, only the cells the value needs. Nothing is renumbered,
/// which is what keeps the formulas working — a slice is a *subset* of the sheet,
/// not a compacted copy.
fn open_slice() -> Unit {
  let a = app()
  let cells = @engine.slice_cells(a.sheet, a.sel_col, a.sel_row)
  let sheet = @engine.new_sheet(a.sheet.cols, a.sheet.rows)
  let loaded : Array[(Int32, Int32, String)] = []
  for p in cells {
    loaded.push((p.0, p.1, @engine.text_at(a.sheet, p.0, p.1)))
  }
  ignore(@engine.load_cells(sheet, loaded))
  let rep = @engine.recompute_all(sheet)
  a.sheet = sheet
  a.undo = []
  a.redo = []
  a.report = rep
  a.replay_gen = a.replay_gen + 1
  a.replaying = false
  a.log = []
  a.has_cmp = false
  a.last_ms = -1.0
  refresh_all(a)
  push_log(a, "载入切片", "\{cells.length()} 格", "—")
  render_side(a)
  toast(
    "已把 \{cells.length()} 格的依赖切片载入成新表（撤销历史已清空）",
  )
}

///|
fn export_csv() -> Unit {
  let a = app()
  let csv = @engine.csv_from_sheet(a.sheet)
  download_text("cutoff-\{today()}.csv", "text/csv;charset=utf-8", csv)
  push_log(a, "导出 CSV", "工作表已导出", "—")
  render_side(a)
  toast("已导出 CSV")
}

///|
fn start_import() -> Unit {
  let input = qs("#csv-file")
  if absent(input) {
    return
  }
  click_el(input)
}

///|
fn handle_file(input : Elem) -> Unit {
  read_text_file(input, fn(text) {
    clear_input(input)
    if text.length() == 0 {
      return
    }
    import_text(text)
  })
}

///|
/// `csv_from_sheet` now starts with the column-letter row (`A,B,C,...`). Detect
/// that header so a round-tripped export does not import it as cell values;
/// headerless CSV files still import unchanged.
fn looks_like_csv_header(row : Array[String]) -> Bool {
  if row.length() == 0 {
    return false
  }
  for i in 0..<row.length() {
    let expected = match @engine.letters_of_col(i) {
      Some(name) => name
      None => return false
    }
    if trim(row[i]) != expected {
      return false
    }
  }
  true
}

///|
fn import_text(text : String) -> Unit {
  let a = app()
  let rows = @engine.parse_csv(text)
  let start_row = if rows.length() > 0 && looks_like_csv_header(rows[0]) {
    1
  } else {
    0
  }
  let cells : Array[(Int32, Int32, String)] = []
  let mut max_c = 0
  let mut max_r = 0
  for r in start_row..<rows.length() {
    for c in 0..<rows[r.to_int()].length() {
      let t = trim(rows[r.to_int()][c])
      if t.length() > 0 && cells.length() < 20000 {
        let cc = if c > 511 { 511 } else { c }
        let rr0 = r - start_row
        let rr = if rr0 > 511 { 511 } else { rr0 }
        cells.push((cc, rr, t))
        if c > max_c {
          max_c = c
        }
        if rr > max_r {
          max_r = rr
        }
      }
    }
  }
  if cells.length() == 0 {
    toast("这个 CSV 里没有内容")
    return
  }
  let cols = if max_c + 1 > 12 { max_c + 1 } else { 12 }
  let rows_n = if max_r + 1 > 14 { max_r + 1 } else { 14 }
  let sheet = @engine.new_sheet(cols, rows_n)
  ignore(@engine.load_cells(sheet, cells))
  let rep = @engine.recompute_all(sheet)
  a.sheet = sheet
  a.undo = []
  a.redo = []
  a.sel_col = 0
  a.sel_row = 0
  a.col_offset = 0
  a.report = rep
  a.replay_gen = a.replay_gen + 1
  a.replaying = false
  a.log = []
  a.has_cmp = false
  a.last_ms = -1.0
  refresh_all(a)
  push_log(a, "导入 CSV", "\{cells.length()} 格", "—")
  render_side(a)
  toast("从 CSV 导入 \{cells.length()} 格")
  schedule_save(a)
}

// ---------------------------------------------------------------- persistence

///|
fn schedule_save(a : App) -> Unit {
  a.save_gen = a.save_gen + 1
  let gen = a.save_gen
  on_timer(
    fn() {
      let cur = app()
      if cur.save_gen == gen {
        save_now(cur)
      }
    },
    300.0,
  )
}

///|
fn save_now(a : App) -> Unit {
  let mut count = 0
  for r in 0..<a.sheet.rows {
    for c in 0..<a.sheet.cols {
      if @engine.text_at(a.sheet, c, r).length() > 0 {
        count = count + 1
      }
    }
  }
  if count > 4000 {
    a.note = "工作表较大（\{count} 格），本次未自动保存"
    render_status(a)
    return
  }
  if !store_set(STORE_KEY, encode_store(a.sheet)) {
    a.note = "本地存储已满，本次未保存（可先导出 CSV 留底）"
  } else {
    a.note = "\{count} 格已存到本地"
  }
  render_status(a)
}

///|
fn try_restore() -> Bool {
  let raw = store_get(STORE_KEY)
  if raw.length() == 0 {
    return false
  }
  match decode_store(raw) {
    None => false
    Some(stored) => {
      let a = app()
      let sheet = @engine.new_sheet(stored.cols, stored.rows)
      // Names first: `load_cells` re-parses every formula, and the substitution
      // has to be in place before that happens or the first pass would answer
      // `#PARSE!` for every `=SUM(预算)`.
      for (n, c1, r1, c2, r2) in stored.names {
        ignore(
          try {
            ignore(@engine.set_name(sheet, n, c1, r1, c2, r2))
            true
          } catch {
            _ => false
          },
        )
      }
      ignore(@engine.load_cells(sheet, stored.cells))
      let rep = @engine.recompute_all(sheet)
      a.sheet = sheet
      a.undo = []
      a.redo = []
      a.sel_col = 0
      a.sel_row = 0
      a.col_offset = 0
      a.report = rep
      a.log = []
      a.has_cmp = false
      a.last_ms = -1.0
      a.note = "\{stored.cells.length()} 格已存到本地"
      refresh_all(a)
      toast("已恢复上次的工作表（\{stored.cells.length()} 格）")
      true
    }
  }
}

///|
fn reset_workbook() -> Unit {
  store_remove(STORE_KEY)
  app().note = ""
  load_demo("invoice")
}

// ---------------------------------------------------------------- autoplay

///|
fn autoplay() -> Unit {
  let a = app()
  if a.playing {
    return
  }
  a.playing = true
  load_demo("chain")
  on_timer(fn() { autoplay_step(0) }, 900.0)
}

///|
fn autoplay_step(step : Int32) -> Unit {
  let values : Array[String] = ["10", "42", "7"]
  if step >= 3 {
    compare()
    app().playing = false
    return
  }
  set_cell_ui(0, 0, values[step.to_int()])
  on_timer(fn() { autoplay_step(step + 1) }, 1000.0)
}

///|
/// How many trace entries a replay walks. The chain is 12; a capped trace can
/// be 512, and 512 steps is not a demo any more. The cap is stated in the note.
const REPLAY_CAP : Int32 = 32

///|
fn replay_clear() -> Unit {
  for el in qsa(doc(), "td") {
    toggle_class(el, "replay-now", false)
    toggle_class(el, "replay-done", false)
  }
}

///|
fn replay_mark(col : Int32, row : Int32, now_on : Bool) -> Unit {
  let el = qs(
    "td[data-c=\"" + col.to_string() + "\"][data-r=\"" + row.to_string() + "\"]",
  )
  if absent(el) {
    return
  }
  toggle_class(el, "replay-now", now_on)
  toggle_class(el, "replay-done", !now_on)
}

///|
/// The one-line caption for a replay step: the cell, what happened to it, and
/// — when it is a stop or a skipped cell — the upstream cell that caused it.
fn replay_caption(a : App, node : Int32, why : @engine.TraceWhy) -> String {
  let col = node % a.sheet.cols
  let row = node / a.sheet.cols
  let at = @engine.cell_name(col, row)
  match why {
    @engine.TCutoff =>
      match @engine.cutoff_reason(a.sheet, a.report, col, row) {
        Some(reason) =>
          "\{at} 被跳过（停点 \{@engine.cell_name(reason.col, reason.row)}）"
        None => "\{at} 被跳过"
      }
    @engine.TInput =>
      match @engine.cutoff_reason(a.sheet, a.report, col, row) {
        Some(reason) => "\{at} 重算后仍是 \{reason.value} → 传播停止"
        None => "\{at} 重算，值变了 → 继续"
      }
    @engine.TRoot => "触发格 \{at}"
    @engine.TCycle => "\{at} 在环上"
  }
}

///|
fn replay() -> Unit {
  let a = app()
  if a.replaying {
    return
  }
  if a.report.trace.length() == 0 {
    toast("这次重算没有可回放的格子")
    return
  }
  a.replaying = true
  a.playing = false
  a.replay_gen = a.replay_gen + 1
  let gen = a.replay_gen
  replay_clear()
  set_html(qs("#replay-note"), "")
  toast("回放这次传播：\{a.report.trace.length()} 格")
  replay_step(gen, 0)
}

///|
fn replay_step(gen : Int32, step : Int32) -> Unit {
  let a = app()
  if a.replay_gen != gen {
    return
  }
  let rep = a.report
  let total = if rep.trace.length() < REPLAY_CAP {
    rep.trace.length()
  } else {
    REPLAY_CAP
  }
  if step >= total {
    a.replaying = false
    if total > 0 {
      let last = rep.trace[total - 1].cell
      replay_mark(last % a.sheet.cols, last / a.sheet.cols, false)
    }
    let note = "回放结束：重算 \{rep.recomputed} · 跳过 \{rep.skipped} · 值变化 \{rep.changed}"
    set_html(qs("#replay-note"), note)
    toast(note)
    return
  }
  if step > 0 {
    let previous = rep.trace[step - 1].cell
    replay_mark(previous % a.sheet.cols, previous / a.sheet.cols, false)
  }
  let entry = rep.trace[step]
  let node = entry.cell
  let col = node % a.sheet.cols
  let row = node / a.sheet.cols
  replay_mark(col, row, true)
  let note = "<strong>回放 \{step + 1}/\{total}</strong> · \{replay_caption(a, node, entry.why)}"
  set_html(qs("#replay-note"), note)
  on_timer(fn() { replay_step(gen, step + 1) }, 260.0)
}

// ---------------------------------------------------------------- events
