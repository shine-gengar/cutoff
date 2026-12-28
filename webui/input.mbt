// Selection clipboard, paste/fill, keyboard/pointer handlers, scroll and frame
// sampling. Split out of main.mbt with package-level visibility unchanged.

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
