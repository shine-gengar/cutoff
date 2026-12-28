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
