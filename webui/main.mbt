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
  // A replay walks the last report's trace; `replay_gen` invalidates the timer
  // chain when the user starts a new one or edits a cell.
  mut replaying : Bool
  mut replay_gen : Int32
  // One entry per user edit, and an entry is a *group* of (col, row, previous
  // text) triples: a single-cell edit is a group of one, a paste or a fill is a
  // group of many, and undo pops one group either way — the user made one edit
  // either way.
  mut undo : Array[Array[(Int32, Int32, String)]]
  mut redo : Array[Array[(Int32, Int32, String)]]
  // True between mousedown on the fill handle and the mouseup that lands it.
  mut filling : Bool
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
  // The last search's hits, as cell indices. Kept so an edit or a scroll keeps
  // the highlight instead of dropping it on the next render.
  mut hits : Array[Int32]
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
    replaying: false,
    replay_gen: 0,
    undo: [],
    redo: [],
    filling: false,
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
    hits: [],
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
/// Applies a batch without touching the history stacks. Undo and redo go through
/// this as well, so replaying an edit does not record another history entry.
fn apply_group(edits : Array[(Int32, Int32, String)], op : String) -> Unit {
  let a = app()
  let t0 = now_ms()
  let rep = @engine.set_cells(a.sheet, edits)
  a.last_ms = now_ms() - t0
  a.has_cmp = false
  a.report = rep
  a.replay_gen = a.replay_gen + 1
  a.replaying = false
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
/// Appends one history entry. An entry is a group of (col, row, previous text)
/// triples: a single-cell edit is a group of one, a paste or a fill is a group of
/// many, and undo pops one group either way.
fn push_group(
  stack : Array[Array[(Int32, Int32, String)]],
  group : Array[(Int32, Int32, String)],
) -> Array[Array[(Int32, Int32, String)]] {
  // Oldest first, newest last: undo takes the tail. Bounded so a long session
  // cannot grow without limit; the oldest entry is dropped at the cap.
  let next : Array[Array[(Int32, Int32, String)]] = []
  for i in 0..<stack.length() {
    next.push(stack[i])
  }
  next.push(group)
  if next.length() <= 100 {
    return next
  }
  let capped : Array[Array[(Int32, Int32, String)]] = []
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
fn group_label(group : Array[(Int32, Int32, String)]) -> String {
  if group.length() == 1 {
    let g = group[0]
    return edit_label(g.0, g.1, g.2)
  }
  "\{group.length()} 格"
}

///|
/// The one history-aware write path: drop the edits that would change nothing,
/// record what the cells held as one group, then apply the batch in one sweep.
fn apply_edits_ui(edits : Array[(Int32, Int32, String)], op : String) -> Unit {
  let a = app()
  let before : Array[(Int32, Int32, String)] = []
  let changed : Array[(Int32, Int32, String)] = []
  for e in edits {
    let old = @engine.text_at(a.sheet, e.0, e.1)
    if old != e.2 {
      before.push((e.0, e.1, old))
      changed.push(e)
    }
  }
  if changed.length() == 0 {
    return
  }
  a.replay_gen = a.replay_gen + 1
  a.replaying = false
  a.undo = push_group(a.undo, before)
  a.redo = []
  apply_group(changed, op)
}

///|
fn set_cell_ui(col : Int32, row : Int32, text : String) -> Unit {
  apply_edits_ui([(col, row, text)], edit_label(col, row, text))
}

///|
fn undo_edit() -> Unit {
  let a = app()
  if a.undo.length() == 0 {
    toast("没有可撤销的编辑")
    return
  }
  let group = a.undo[a.undo.length() - 1]
  ignore(a.undo.pop())
  let redo_group : Array[(Int32, Int32, String)] = []
  for item in group {
    redo_group.push((item.0, item.1, @engine.text_at(a.sheet, item.0, item.1)))
  }
  a.redo = push_group(a.redo, redo_group)
  apply_group(group, "撤销 \{group_label(group)}")
}

///|
fn redo_edit() -> Unit {
  let a = app()
  if a.redo.length() == 0 {
    toast("没有可重做的编辑")
    return
  }
  let group = a.redo[a.redo.length() - 1]
  ignore(a.redo.pop())
  let undo_group : Array[(Int32, Int32, String)] = []
  for item in group {
    undo_group.push((item.0, item.1, @engine.text_at(a.sheet, item.0, item.1)))
  }
  a.undo = push_group(a.undo, undo_group)
  apply_group(group, "重做 \{group_label(group)}")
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
  } else if !absent(closest(target, "#replay")) {
    replay()
  } else if !absent(closest(target, "#name-define")) {
    define_name()
  } else if !absent(closest(target, "#name-remove")) {
    remove_named()
  } else if !absent(closest(target, "#export")) {
    export_csv()
  } else if !absent(closest(target, "#slice")) {
    export_slice()
  } else if !absent(closest(target, "#slice-load")) {
    open_slice()
  } else if !absent(closest(target, "#trace")) {
    export_trace()
  } else if !absent(closest(target, "#trace-html")) {
    export_trace_html()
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

// ---------------------------------------------------------------- paste / fill

///|
/// Splits a pasted block the way every spreadsheet writes it: rows by newline,
/// cells by tab. A trailing newline is a clipboard convention, not an empty row.
fn split_block(text : String) -> Array[String] {
  let out : Array[String] = []
  let n = text.length()
  let mut start = 0
  let mut i = 0
  while i < n {
    if ch_at(text, i) == '\n' {
      out.push(strip_cr(text[start:i].to_owned()))
      start = i + 1
    }
    i = i + 1
  }
  if start < n {
    out.push(strip_cr(text[start:n].to_owned()))
  }
  out
}

///|
fn strip_cr(s : String) -> String {
  let n = s.length()
  if n > 0 && ch_at(s, n - 1) == '\r' {
    s[:n - 1].to_owned()
  } else {
    s
  }
}

///|
fn split_tabs(s : String) -> Array[String] {
  let out : Array[String] = []
  let n = s.length()
  let mut start = 0
  let mut i = 0
  while i < n {
    if ch_at(s, i) == '\t' {
      out.push(s[start:i].to_owned())
      start = i + 1
    }
    i = i + 1
  }
  out.push(s[start:n].to_owned())
  out
}

///|
/// How many cells one paste or fill may write. A clipboard block is normally a
/// few dozen cells; the cap is there so a stray "copy the whole sheet" cannot
/// freeze the page inside one sweep that cannot be cancelled.
const MAX_BLOCK : Int32 = 4000

///|
/// Writes a clipboard block at the selection's anchor cell. Text that falls
/// outside the sheet is dropped rather than resizing it: the sheet belongs to the
/// scenario, and growing it under a paste would be a surprise.
fn paste_block(text : String) -> Unit {
  let a = app()
  let rows = split_block(text)
  let edits : Array[(Int32, Int32, String)] = []
  let mut max_c = a.sel_col
  let mut max_r = a.sel_row
  for r in 0..<rows.length() {
    let cells = split_tabs(rows[r.to_int()])
    for c in 0..<cells.length() {
      let col = a.sel_col + c
      let row = a.sel_row + r
      if col < a.sheet.cols && row < a.sheet.rows && edits.length() < MAX_BLOCK {
        edits.push((col, row, cells[c.to_int()]))
        if col > max_c {
          max_c = col
        }
        if row > max_r {
          max_r = row
        }
      }
    }
  }
  if edits.length() == 0 {
    toast("粘贴内容超出工作表范围")
    return
  }
  // Select what was pasted: the block is what the user wants to look at now, and
  // a fill or a second paste starts from it.
  a.sel_col2 = max_c
  a.sel_row2 = max_r
  let cols = max_c - a.sel_col + 1
  let nrows = max_r - a.sel_row + 1
  apply_edits_ui(edits, "粘贴 \{cols} × \{nrows} 格")
  toast("粘贴 \{edits.length()} 格（\{cols} × \{nrows}）")
}

///|
/// Modular index that stays non-negative, so a fill that runs right or down keeps
/// cycling the source block instead of indexing off its front.
fn wrap_index(v : Int32, n : Int32) -> Int32 {
  let m = v % n
  if m < 0 {
    m + n
  } else {
    m
  }
}

///|
/// Fill-handle drag: repeat the selected block over the rectangle the pointer
/// landed on, shifting relative references by as many rows and columns as the
/// copy moved. Numbers repeat instead of extrapolating: turning `1, 2` into
/// `3, 4` is a guess about intent, and the engine has no calendar to guess with.
fn fill_to(col : Int32, row : Int32) -> Unit {
  let a = app()
  let (c1, r1, c2, r2) = sel_rect(a)
  let src_w = c2 - c1 + 1
  let src_h = r2 - r1 + 1
  let uc1 = if col < c1 { col } else { c1 }
  let uc2 = if col > c2 { col } else { c2 }
  let ur1 = if row < r1 { row } else { r1 }
  let ur2 = if row > r2 { row } else { r2 }
  if uc1 == c1 && uc2 == c2 && ur1 == r1 && ur2 == r2 {
    return
  }
  let total = (uc2 - uc1 + 1) * (ur2 - ur1 + 1)
  if total.to_int() > MAX_BLOCK {
    toast("填充范围 \{total} 格太大，先选小一点")
    return
  }
  let edits : Array[(Int32, Int32, String)] = []
  let mut r = ur1
  while r <= ur2 {
    let mut c = uc1
    while c <= uc2 {
      if c < c1 || c > c2 || r < r1 || r > r2 {
        let sc = c1 + wrap_index(c - c1, src_w)
        let sr = r1 + wrap_index(r - r1, src_h)
        let base = @engine.text_at(a.sheet, sc, sr)
        edits.push((c, r, @engine.shift_formula(base, c - sc, r - sr)))
      }
      c = c + 1
    }
    r = r + 1
  }
  a.sel_col2 = uc2
  a.sel_row2 = ur2
  apply_edits_ui(edits, "填充 \{uc2 - uc1 + 1} × \{ur2 - ur1 + 1} 格")
  toast("填充到 \{@engine.cell_name(uc2, ur2)}")
}

///|
/// `Delete` clears the whole selected rectangle, which is what a spreadsheet
/// does; a single cell is the common case and is a group of one. Cells that are
/// already empty are left out, so pressing Delete on a blank block records
/// nothing to undo.
fn clear_selection() -> Unit {
  let a = app()
  let (c1, r1, c2, r2) = sel_rect(a)
  let edits : Array[(Int32, Int32, String)] = []
  let mut r = r1
  while r <= r2 {
    let mut c = c1
    while c <= c2 {
      if @engine.text_at(a.sheet, c, r).length() > 0 &&
        edits.length() < MAX_BLOCK {
        edits.push((c, r, ""))
      }
      c = c + 1
    }
    r = r + 1
  }
  if edits.length() == 0 {
    return
  }
  apply_edits_ui(
    edits,
    if edits.length() == 1 {
      "删除"
    } else {
      "清空 \{edits.length()} 格"
    },
  )
}

///|
fn on_paste(ev : Event) -> Unit {
  // Typing into the formula bar or a cell editor keeps the browser's own paste:
  // those are text fields, and replacing their content with a block would be
  // wrong even when the block parses.
  let target = ev_target(ev)
  if !absent(target) &&
    (
      !absent(closest(target, ".cell-edit")) ||
      !absent(closest(target, "#formula-input"))
    ) {
    return
  }
  let text = ev_clipboard_text(ev)
  if text.length() == 0 {
    return
  }
  prevent_default(ev)
  paste_block(text)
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
  let find = closest(target, "#find")
  if !absent(find) {
    if key == "Enter" {
      prevent_default(ev)
      run_find(el_value(find))
    }
    return
  }
  let name_input = closest(target, "#name-input")
  if !absent(name_input) {
    if key == "Enter" {
      prevent_default(ev)
      define_name()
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
    clear_selection()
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
  let start = a.fps_start
  // In a hidden or throttled tab requestAnimationFrame can stop firing
  // indefinitely, which used to leave fps_on stuck and the heading without a
  // number forever. A timer settles the sample with the frames seen so far.
  on_timer(
    fn() {
      let cur = app()
      if cur.fps_on && cur.fps_start == start {
        finish_fps_sample(cur)
      }
    },
    450.0,
  )
  sample_fps_frame()
}

///|
fn finish_fps_sample(a : App) -> Unit {
  if !a.fps_on {
    return
  }
  a.fps_on = false
  let gaps = a.fps_gaps
  gaps.sort_by((x, y) => if x < y { -1 } else if x > y { 1 } else { 0 })
  a.scroll_gap_ms = if gaps.length() == 0 {
    0.0
  } else {
    gaps[gaps.length() / 2]
  }
  render_status(a)
}

///|
fn sample_fps_frame() -> Unit {
  let a = app()
  if !a.fps_on {
    return
  }
  let now = now_ms()
  a.fps_gaps.push(now - a.fps_last)
  a.fps_last = now
  let elapsed = now - a.fps_start
  if elapsed >= 400.0 {
    finish_fps_sample(a)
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
  if !absent(closest(target, "#fill-handle")) {
    // The handle is not a cell: pressing it must fill, not start a selection
    // drag, and the browser must not begin its own text selection.
    prevent_default(ev)
    app().filling = true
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
fn on_mouseup(ev : Event) -> Unit {
  let a = app()
  a.dragging = false
  if !a.filling {
    return
  }
  a.filling = false
  // Where the pointer landed decides the rectangle. Nothing is filled while the
  // button is down, so a drag that ends outside the grid fills nothing.
  let el = element_from_point(ev_client_x(ev), ev_client_y(ev))
  if absent(el) {
    return
  }
  let td = closest(el, "td[data-c]")
  if absent(td) {
    return
  }
  fill_to(to_int(get_attr(td, "data-c")), to_int(get_attr(td, "data-r")))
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
  // Paste is a document-level event like the rest: the clipboard block lands at
  // the selection, and the table itself is not focusable.
  add_listener(root, "paste", on_paste)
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
