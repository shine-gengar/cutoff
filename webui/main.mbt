// Application state, actions, and event routing.
//
// The page is a small unidirectional loop: an event mutates `App`, then the
// regions that depend on it are re-rendered from scratch. The sheet itself lives
// in the engine, so the UI never keeps a second copy of a cell's text or value.

///|
const STORE_KEY : String = "cutoff.workbook.v2"

///|
const VISIBLE_COLS : Int32 = 12

///|
/// Four columns is the narrowest the grid gets: below that a spreadsheet stops
/// being a grid.
const MIN_VISIBLE_COLS : Int32 = 4

///|
const ROWHEAD_W : Int32 = 44

///|
const TRACE_NODES : Int32 = 24

///|
pub struct App {
  mut sheet : @engine.Sheet
  mut sel_col : Int32
  mut sel_row : Int32
  // The other corner of a dragged selection. Equal to the anchor when one cell is
  // selected, which is the common case.
  mut sel_col2 : Int32
  mut sel_row2 : Int32
  mut dragging : Bool
  mut col_offset : Int32
  mut cw : Int32
  mut editing : Bool
  mut edit_col : Int32
  mut edit_row : Int32
  mut note : String
  mut last_ms : Double
  mut has_cmp : Bool
  mut cmp_inc_ms : Double
  mut cmp_full_ms : Double
  mut cmp_inc_n : Int32
  mut cmp_full_n : Int32
  mut report : @engine.RecalcReport
  mut log : Array[String]
  mut toast_text : String
  mut toast_on : Bool
  mut toast_gen : Int32
  mut save_gen : Int32
  mut playing : Bool
  mut undo : Array[(Int32, Int32, String)]
  mut redo : Array[(Int32, Int32, String)]
  mut resize_pending : Bool
  // What the grid currently shows. `grid_key` summarises the structure (sheet
  // shape, visible width, first column, column width): when it changes the table
  // is rebuilt and the `<td>` handles are re-queried. Otherwise a render writes
  // only the cells whose text or class actually differs, which is the difference
  // between 3000 node writes and a handful on the 100k-cell demo.
  mut grid_key : String
  mut grid_cells : Array[Elem]
  mut grid_sig : Array[String]
  mut grid_cw : Int32
  mut dom_writes : Int32
  mut dom_rebuild : Bool
  // Milliseconds the last `render_grid` took, and from `boot()` to the first painted
  // grid. -1 until measured, so the heading says nothing rather than "0 ms".
  mut render_ms : Double
  mut boot_ms : Double
  // Median gap between paints during the last scroll burst, and the sampling state
  // that produces it. -1 until a scroll has happened.
  mut scroll_gap_ms : Double
  mut fps_on : Bool
  mut fps_gaps : Array[Double]
  mut fps_last : Double
  mut fps_start : Double
}

///|
fn new_app() -> App {
  let sheet = @engine.new_sheet(12, 14)
  let report = @engine.recompute_all(sheet)
  App::{
    sheet,
    sel_col: 0,
    sel_row: 0,
    sel_col2: 0,
    sel_row2: 0,
    dragging: false,
    col_offset: 0,
    cw: 80,
    editing: false,
    edit_col: 0,
    edit_row: 0,
    note: "",
    last_ms: -1.0,
    has_cmp: false,
    cmp_inc_ms: 0.0,
    cmp_full_ms: 0.0,
    cmp_inc_n: 0,
    cmp_full_n: 0,
    report,
    log: [],
    toast_text: "",
    toast_on: false,
    toast_gen: 0,
    save_gen: 0,
    playing: false,
    undo: [],
    redo: [],
    resize_pending: false,
    grid_key: "",
    grid_cells: [],
    grid_sig: [],
    grid_cw: 0,
    dom_writes: 0,
    dom_rebuild: true,
    render_ms: -1.0,
    boot_ms: -1.0,
    scroll_gap_ms: -1.0,
    fps_on: false,
    fps_gaps: [],
    fps_last: 0.0,
    fps_start: 0.0,
  }
}

///|
let app_cell : Array[App] = [new_app()]

///|
fn app() -> App {
  app_cell[0]
}

// ---------------------------------------------------------------- helpers

///|
fn to_int(s : String) -> Int32 {
  match @engine.parse_num(s) {
    Some(v) => v.to_int()
    None => 0
  }
}

///|
fn td_selector(col : Int32, row : Int32) -> String {
  "td[data-c=\"\{col}\"][data-r=\"\{row}\"]"
}

///|
fn trim(s : String) -> String {
  let n = s.length()
  let mut start = 0
  let mut end = n
  while start < end && is_blank(ch_at(s, start)) {
    start = start + 1
  }
  while end > start && is_blank(ch_at(s, end - 1)) {
    end = end - 1
  }
  s[start:end].to_owned()
}

///|
fn is_blank(c : Char) -> Bool {
  c == ' ' || c == '\t' || c == '\r' || c == '\n'
}

// ---------------------------------------------------------------- toast

///|
fn toast(msg : String) -> Unit {
  let a = app()
  a.toast_gen = a.toast_gen + 1
  a.toast_text = msg
  a.toast_on = msg.length() > 0
  render_toast(a)
  let gen = a.toast_gen
  on_timer(
    fn() {
      let cur = app()
      if cur.toast_gen == gen {
        cur.toast_on = false
        render_toast(cur)
      }
    },
    2600.0,
  )
}

// ---------------------------------------------------------------- log

///|
fn push_log(a : App, op : String, detail : String, ms : String) -> Unit {
  let entry = "<li><span class=\"op\">\{html_escape(op)}</span><span>\{html_escape(detail)}</span><span class=\"n\">\{html_escape(ms)}</span></li>"
  let next : Array[String] = [entry]
  let mut i = 0
  while i < a.log.length() && next.length() < 8 {
    next.push(a.log[i])
    i = i + 1
  }
  a.log = next
}

// ---------------------------------------------------------------- actions

///|
fn select_cell(col : Int32, row : Int32) -> Unit {
  let a = app()
  if col < 0 || row < 0 || col >= a.sheet.cols || row >= a.sheet.rows {
    return
  }
  a.sel_col = col
  a.sel_row = row
  a.sel_col2 = col
  a.sel_row2 = row
  a.dragging = false
  ensure_col_visible(a, col)
  render_grid(a)
  sync_formula(a)
  render_side(a)
}

///|
/// Drags the far corner of the selection: the anchor (`sel_col`/`sel_row`, which
/// the formula bar and the provenance panel follow) stays where the drag began.
fn extend_selection(col : Int32, row : Int32) -> Unit {
  let a = app()
  if col < 0 || row < 0 || col >= a.sheet.cols || row >= a.sheet.rows {
    return
  }
  if col == a.sel_col2 && row == a.sel_row2 {
    return
  }
  a.sel_col2 = col
  a.sel_row2 = row
  render_grid(a)
  render_side(a)
}

///|
fn ensure_col_visible(a : App, col : Int32) -> Unit {
  let width = visible_cols(a)
  if col < a.col_offset {
    a.col_offset = col
  } else if col >= a.col_offset + width {
    a.col_offset = col - width + 1
  }
}

///|
/// Applies an edit without touching the history stacks. Undo and redo go through
/// this as well, so replaying an edit does not record another history entry.
fn apply_cell(col : Int32, row : Int32, text : String, op : String) -> Unit {
  let a = app()
  let t0 = now_ms()
  let rep = @engine.set_cell(a.sheet, col, row, text)
  a.last_ms = now_ms() - t0
  a.has_cmp = false
  a.report = rep
  push_log(
    a,
    op,
    "重算 \{rep.recomputed} · 跳过 \{rep.skipped} · 变化 \{rep.changed}",
    "\{fixed2(a.last_ms)}ms",
  )
  refresh_all(a)
  schedule_save(a)
}

///|
fn push_history(
  stack : Array[(Int32, Int32, String)],
  item : (Int32, Int32, String),
) -> Array[(Int32, Int32, String)] {
  // Oldest first, newest last: undo takes the tail. Bounded so a long session
  // cannot grow without limit; the oldest entry is dropped at the cap.
  let next : Array[(Int32, Int32, String)] = []
  for i in 0..<stack.length() {
    next.push(stack[i])
  }
  next.push(item)
  if next.length() <= 100 {
    return next
  }
  let capped : Array[(Int32, Int32, String)] = []
  let mut i = 1
  while i < next.length() {
    capped.push(next[i])
    i = i + 1
  }
  capped
}

///|
fn edit_label(col : Int32, row : Int32, text : String) -> String {
  let shown = if text.length() == 0 { "（清空）" } else { text }
  "\{@engine.cell_name(col, row)} ← \{truncate(shown, 18)}"
}

///|
fn set_cell_ui(col : Int32, row : Int32, text : String) -> Unit {
  let a = app()
  let old = @engine.text_at(a.sheet, col, row)
  if old == text {
    return
  }
  a.undo = push_history(a.undo, (col, row, old))
  a.redo = []
  apply_cell(col, row, text, edit_label(col, row, text))
}

///|
fn undo_edit() -> Unit {
  let a = app()
  if a.undo.length() == 0 {
    toast("没有可撤销的编辑")
    return
  }
  let item = a.undo[a.undo.length() - 1]
  ignore(a.undo.pop())
  let current = @engine.text_at(a.sheet, item.0, item.1)
  a.redo = push_history(a.redo, (item.0, item.1, current))
  apply_cell(
    item.0,
    item.1,
    item.2,
    "撤销 \{edit_label(item.0, item.1, item.2)}",
  )
}

///|
fn redo_edit() -> Unit {
  let a = app()
  if a.redo.length() == 0 {
    toast("没有可重做的编辑")
    return
  }
  let item = a.redo[a.redo.length() - 1]
  ignore(a.redo.pop())
  let current = @engine.text_at(a.sheet, item.0, item.1)
  a.undo = push_history(a.undo, (item.0, item.1, current))
  apply_cell(
    item.0,
    item.1,
    item.2,
    "重做 \{edit_label(item.0, item.1, item.2)}",
  )
}

///|
fn commit_formula() -> Unit {
  let input = qs("#formula-input")
  if absent(input) {
    return
  }
  let a = app()
  set_cell_ui(a.sel_col, a.sel_row, el_value(input))
  blur_el(input)
}

///|
fn begin_edit(col : Int32, row : Int32) -> Unit {
  let a = app()
  if a.editing {
    return
  }
  let td = qs(td_selector(col, row))
  if absent(td) {
    return
  }
  a.editing = true
  a.edit_col = col
  a.edit_row = row
  // The cell is about to hold an <input>, so whatever the patch believes is on
  // screen there is wrong. An empty signature is not one any cell can produce,
  // which forces the next render to write this cell back.
  let slot = row * visible_cols(a) + (col - a.col_offset)
  if slot >= 0 && slot < a.grid_sig.length() {
    a.grid_sig[slot.to_int()] = ""
  }
  add_class(td, "editing")
  set_html(
    td,
    "<input class=\"cell-edit\" spellcheck=\"false\" autocomplete=\"off\" value=\"\{html_escape(@engine.text_at(a.sheet, col, row))}\">",
  )
  let input = qs("td.editing input.cell-edit")
  if !absent(input) {
    focus_end(input)
  }
}

///|
fn finish_edit(commit : Bool) -> Unit {
  let a = app()
  if !a.editing {
    return
  }
  let input = qs(".cell-edit")
  let value = if absent(input) { "" } else { el_value(input) }
  a.editing = false
  let original = @engine.text_at(a.sheet, a.edit_col, a.edit_row)
  if commit && value != original {
    set_cell_ui(a.edit_col, a.edit_row, value)
  } else {
    render_grid(a)
    sync_formula(a)
  }
}

///|
fn load_demo(name : String) -> Unit {
  let a = app()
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
fn import_text(text : String) -> Unit {
  let a = app()
  let rows = @engine.parse_csv(text)
  let cells : Array[(Int32, Int32, String)] = []
  let mut max_c = 0
  let mut max_r = 0
  for r in 0..<rows.length() {
    for c in 0..<rows[r.to_int()].length() {
      let t = trim(rows[r.to_int()][c])
      if t.length() > 0 && cells.length() < 20000 {
        let cc = if c > 511 { 511 } else { c }
        let rr = if r > 511 { 511 } else { r }
        cells.push((cc, rr, t))
        if c > max_c {
          max_c = c
        }
        if r > max_r {
          max_r = r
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

// ---------------------------------------------------------------- events

///|
fn on_click(ev : Event) -> Unit {
  let target = ev_target(ev)
  if absent(target) {
    return
  }
  let td = closest(target, "td[data-c]")
  if !absent(td) {
    select_cell(to_int(get_attr(td, "data-c")), to_int(get_attr(td, "data-r")))
    return
  }
  let demo = closest(target, "[data-demo]")
  if !absent(demo) {
    load_demo(get_attr(demo, "data-demo"))
    return
  }
  let cell_inject = closest(target, "[data-inject]")
  if !absent(cell_inject) {
    inject(get_attr(cell_inject, "data-inject"))
    return
  }
  if !absent(closest(target, "#compare")) {
    compare()
  } else if !absent(closest(target, "#autoplay")) {
    autoplay()
  } else if !absent(closest(target, "#export")) {
    export_csv()
  } else if !absent(closest(target, "#import")) {
    start_import()
  } else if !absent(closest(target, "#reset")) {
    reset_workbook()
  } else if !absent(closest(target, "#commit")) {
    commit_formula()
  }
}

///|
fn on_dblclick(ev : Event) -> Unit {
  let target = ev_target(ev)
  if absent(target) {
    return
  }
  let td = closest(target, "td[data-c]")
  if !absent(td) {
    begin_edit(to_int(get_attr(td, "data-c")), to_int(get_attr(td, "data-r")))
  }
}

///|
/// The selection as tab-separated text, which is what every spreadsheet pastes.
fn selection_tsv(a : App) -> String {
  let (c1, r1, c2, r2) = sel_rect(a)
  let sb = StringBuilder()
  for r in r1..<=r2 {
    for c in c1..<=c2 {
      if c > c1 {
        sb.write_char('\t')
      }
      sb.write_string(@engine.text_at(a.sheet, c, r))
    }
    if r < r2 {
      sb.write_char('\n')
    }
  }
  sb.to_string()
}

///|
fn copy_selection() -> Unit {
  let a = app()
  let (c1, r1, c2, r2) = sel_rect(a)
  ignore(write_clipboard(selection_tsv(a)))
  let cols = c2 - c1 + 1
  let rows = r2 - r1 + 1
  toast(
    "已复制 \{cols} × \{rows} = \{cols * rows} 格（制表符分隔）",
  )
}

///|
fn on_keydown(ev : Event) -> Unit {
  let a = app()
  let target = ev_target(ev)
  if absent(target) {
    return
  }
  let key = ev_key(ev)
  let editor = closest(target, ".cell-edit")
  if !absent(editor) {
    if key == "Enter" {
      prevent_default(ev)
      finish_edit(true)
    } else if key == "Escape" {
      prevent_default(ev)
      finish_edit(false)
    } else if key == "Tab" {
      prevent_default(ev)
      let col = a.edit_col
      let row = a.edit_row
      finish_edit(true)
      select_cell(col + 1, row)
    }
    return
  }
  let formula = closest(target, "#formula-input")
  if !absent(formula) {
    if key == "Enter" {
      prevent_default(ev)
      commit_formula()
    }
    return
  }
  if ev_ctrl(ev) && (key == "z" || key == "Z" || key == "y" || key == "Y") {
    prevent_default(ev)
    if (key == "z" || key == "Z") && !ev_shift(ev) {
      undo_edit()
    } else {
      redo_edit()
    }
    return
  }
  if ev_ctrl(ev) && (key == "c" || key == "C") {
    prevent_default(ev)
    copy_selection()
    return
  }
  if key == "Delete" {
    prevent_default(ev)
    set_cell_ui(a.sel_col, a.sel_row, "")
    return
  }
  if key == "ArrowUp" {
    prevent_default(ev)
    if ev_shift(ev) {
      extend_selection(a.sel_col2, a.sel_row2 - 1)
    } else {
      select_cell(a.sel_col, a.sel_row - 1)
    }
  } else if key == "ArrowDown" {
    prevent_default(ev)
    if ev_shift(ev) {
      extend_selection(a.sel_col2, a.sel_row2 + 1)
    } else {
      select_cell(a.sel_col, a.sel_row + 1)
    }
  } else if key == "ArrowLeft" {
    prevent_default(ev)
    if ev_shift(ev) {
      extend_selection(a.sel_col2 - 1, a.sel_row2)
    } else {
      select_cell(a.sel_col - 1, a.sel_row)
    }
  } else if key == "ArrowRight" {
    prevent_default(ev)
    if ev_shift(ev) {
      extend_selection(a.sel_col2 + 1, a.sel_row2)
    } else {
      select_cell(a.sel_col + 1, a.sel_row)
    }
  }
}

///|
fn on_focusout(ev : Event) -> Unit {
  let target = ev_target(ev)
  if absent(target) {
    return
  }
  if !absent(closest(target, ".cell-edit")) {
    finish_edit(true)
  }
}

///|
fn on_hscroll(ev : Event) -> Unit {
  ignore(ev)
  let a = app()
  if a.editing {
    return
  }
  let bar = qs("#hscroll")
  if absent(bar) {
    return
  }
  let width = visible_cols(a)
  let cw = if a.cw < 1 { 80 } else { a.cw }
  let next = (scroll_left(bar) / cw.to_double()).to_int()
  let max_off = if a.sheet.cols - width < 0 { 0 } else { a.sheet.cols - width }
  let clamped = if next < 0 {
    0
  } else if next > max_off {
    max_off
  } else {
    next
  }
  if clamped != a.col_offset {
    a.col_offset = clamped
    render_grid(a)
  }
  // The bar only fires while the user is dragging it, so this is also where a
  // scroll burst starts: sample the frames it produces and put the number in the
  // heading.
  start_fps_sample()
}

///|
/// Counts paints for 400ms after a scroll begins. `requestAnimationFrame` fires
/// once per painted frame, so the count is what the user actually saw, not what a
/// timer could schedule.
fn start_fps_sample() -> Unit {
  let a = app()
  if a.fps_on {
    return
  }
  a.fps_on = true
  a.fps_gaps = []
  a.fps_start = now_ms()
  a.fps_last = a.fps_start
  sample_fps_frame()
}

///|
fn sample_fps_frame() -> Unit {
  let a = app()
  let now = now_ms()
  a.fps_gaps.push(now - a.fps_last)
  a.fps_last = now
  let elapsed = now - a.fps_start
  if elapsed >= 400.0 {
    a.fps_on = false
    let gaps = a.fps_gaps
    gaps.sort_by((x, y) => if x < y { -1 } else if x > y { 1 } else { 0 })
    a.scroll_gap_ms = if gaps.length() == 0 {
      0.0
    } else {
      gaps[gaps.length() / 2]
    }
    render_status(a)
  } else {
    on_frame(sample_fps_frame)
  }
}

///|
fn on_file_change(ev : Event) -> Unit {
  let target = ev_target(ev)
  if absent(target) {
    return
  }
  handle_file(target)
}

///|
fn on_resize(ev : Event) -> Unit {
  ignore(ev)
  let a = app()
  if a.editing || a.resize_pending {
    return
  }
  a.resize_pending = true
  on_timer(
    fn() {
      let cur = app()
      cur.resize_pending = false
      // One re-render per burst, and only when the width bucket actually changed:
      // otherwise dragging the window rebuilds every cell for every pixel.
      if measure_col_width(visible_cols(cur)) != cur.cw {
        render_grid(cur)
      }
    },
    0.0,
  )
}

///|
fn on_mousedown(ev : Event) -> Unit {
  let target = ev_target(ev)
  if absent(target) {
    return
  }
  let td = closest(target, "td[data-c]")
  if !absent(td) {
    // The anchor moves to where the drag began; the corner follows the pointer.
    select_cell(to_int(get_attr(td, "data-c")), to_int(get_attr(td, "data-r")))
    app().dragging = true
  }
}

///|
fn on_mouseover(ev : Event) -> Unit {
  let a = app()
  if !a.dragging {
    return
  }
  let target = ev_target(ev)
  if absent(target) {
    return
  }
  let td = closest(target, "td[data-c]")
  if !absent(td) {
    extend_selection(
      to_int(get_attr(td, "data-c")),
      to_int(get_attr(td, "data-r")),
    )
  }
}

///|
fn on_mouseup(_ev : Event) -> Unit {
  app().dragging = false
}

///|
fn wire_events() -> Unit {
  // Delegated on the document, not on #app: Focusout/keys can originate outside
  // the container, and clicks on the toast or footer still need to be ignored
  // gracefully rather than missed.
  let root = doc()
  add_listener(root, "click", on_click)
  add_listener(root, "dblclick", on_dblclick)
  add_listener(root, "keydown", on_keydown)
  add_listener(root, "focusout", on_focusout)
  // A drag across cells selects the rectangle between the two corners; the mouseup
  // is on the document because the pointer often leaves the table before it.
  add_listener(root, "mousedown", on_mousedown)
  add_listener(root, "mouseover", on_mouseover)
  add_listener(root, "mouseup", on_mouseup)
  let bar = by_id("hscroll")
  add_listener(bar, "scroll", on_hscroll)
  let file = by_id("csv-file")
  add_listener(file, "change", on_file_change)
  on_window("resize", on_resize)
}

// ---------------------------------------------------------------- query string

///|
fn query_value(query : String, key : String) -> String? {
  let n = query.length()
  let mut i = if n > 0 && ch_at(query, 0) == '?' { 1 } else { 0 }
  while i < n {
    let start = i
    while i < n && ch_at(query, i) != '&' {
      i = i + 1
    }
    let pair = query[start:i].to_owned()
    let eq = index_of(pair, '=')
    if eq >= 0 {
      let name = pair[0:eq.to_int()].to_owned()
      if name == key {
        return Some(decode_uri(pair[eq.to_int() + 1:].to_owned()))
      }
    }
    i = i + 1
  }
  None
}

///|
fn apply_edit_query(spec : String) -> Unit {
  let eq = index_of(spec, '=')
  if eq <= 0 {
    return
  }
  let name = spec[0:eq.to_int()].to_owned()
  let text = spec[eq.to_int() + 1:].to_owned()
  match @engine.parse_cell_name(name) {
    None => ()
    Some(pos) => {
      select_cell(pos.0, pos.1)
      let input = qs("#formula-input")
      if !absent(input) {
        set_value(input, text)
      }
      set_cell_ui(pos.0, pos.1, text)
    }
  }
}

// ---------------------------------------------------------------- boot

///|
/// Entry point imported by index.html: builds the shell once, wires delegated
/// events, then loads a scenario (or the saved workbook).
#export_name("boot")
pub fn boot() -> Unit {
  let t0 = now_ms()
  let root = by_id("app")
  if absent(root) {
    return
  }
  set_html(root, shell_html(@engine.version()))
  wire_events()
  let query = search()
  match query_value(query, "demo") {
    Some(name) =>
      // Let the shell paint before a 100k-cell sheet is built.
      on_timer(
        fn() {
          load_demo(name)
          match query_value(search(), "edit") {
            Some(spec) => apply_edit_query(spec)
            None => ()
          }
          finish_boot(t0)
        },
        0.0,
      )
    None =>
      if try_restore() {
        match query_value(query, "edit") {
          Some(spec) => apply_edit_query(spec)
          None => ()
        }
        finish_boot(t0)
      } else {
        // A first visit lands on the scenario that shows what the engine is for —
        // an edit whose propagation stops at B1 (recompute 2, skip 10) — rather
        // than on a table that looks like any other invoice. Returning visitors
        // still get their own workbook back.
        load_demo("chain")
        apply_edit_query("A1=42")
        finish_boot(t0)
      }
  }
}

///|
/// Stops the first-paint clock and rewrites the heading once, so the number in it
/// is measured rather than estimated.
fn finish_boot(t0 : Double) -> Unit {
  let a = app()
  a.boot_ms = now_ms() - t0
  render_status(a)
}

///|
fn is_demo(name : String) -> Bool {
  name == "invoice" || name == "chain" || name == "grid"
}

///|
/// The scenario buttons are static markup; the active one has to follow whatever
/// was loaded last, including a `?demo=` deep link.
fn sync_demo_buttons(name : String) -> Unit {
  for key in ["invoice", "chain", "grid"] {
    let btn = qs("[data-demo=\"{key}\"]")
    if !absent(btn) {
      toggle_class(btn, "active", key == name)
      set_attr(btn, "aria-pressed", if key == name { "true" } else { "false" })
    }
  }
}
