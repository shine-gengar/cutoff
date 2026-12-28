// Rendering. Every panel on the page is a string built here and written into a
// stable container, so the shell (and the two inputs inside it) survives updates.

///|
/// How many columns fit. At the 64 px floor a phone gets four or five and a laptop
/// gets the full twelve, so a narrow window no longer opens on an 800 px table it
/// has to pan before the first cell is readable.
fn visible_cols(a : App) -> Int32 {
  let scroll = qs("#grid-scroll")
  let avail = if absent(scroll) {
    900.0
  } else {
    client_width(scroll) - ROWHEAD_W.to_double()
  }
  let fit = (avail / 64.0).to_int()
  let capped = if fit < MIN_VISIBLE_COLS {
    MIN_VISIBLE_COLS
  } else if fit > VISIBLE_COLS {
    VISIBLE_COLS
  } else {
    fit
  }
  if a.sheet.cols < capped {
    a.sheet.cols
  } else {
    capped
  }
}

///|
fn measure_col_width(width : Int32) -> Int32 {
  let scroll = qs("#grid-scroll")
  let avail = if absent(scroll) {
    900.0
  } else {
    client_width(scroll) - ROWHEAD_W.to_double()
  }
  let n = if width < 1 { 1 } else { width }
  let raw = (avail / n.to_double()).to_int()
  if raw < 64 {
    64
  } else if raw > 96 {
    96
  } else {
    raw
  }
}

///|
/// Marks the cells of the loop that runs through the selection, if there is one.
/// The loop comes from `cycle_path`, so a cell that merely consumes the loop is
/// not dotted — the grid says `#CYCLE!` there, which is a different fact.
fn ring_marks(a : App, first : Int32, width : Int32) -> Array[Bool] {
  let path = @engine.cycle_path(a.sheet, a.sel_col, a.sel_row)
  let cells : Array[Int32] = []
  for p in path {
    cells.push(p.1 * a.sheet.cols + p.0)
  }
  mark_visible(cells, a.sheet.cols, first, width, a.sheet.rows)
}

///|
/// The loop through the selected cell, spelled out as `B2 → C2 → B2`. Empty when
/// the cell is not on one, which is also when the grid draws no dashed edges.
fn ring_note_html(a : App) -> String {
  let path = @engine.cycle_path(a.sheet, a.sel_col, a.sel_row)
  if path.length() == 0 {
    return ""
  }
  let sb = StringBuilder()
  sb.write_string("<strong>环</strong> ")
  for p in path {
    sb.write_string(@engine.cell_name(p.0, p.1))
    sb.write_string(" → ")
  }
  sb.write_string(@engine.cell_name(path[0].0, path[0].1))
  sb.write_string("（\{path.length()} 格）")
  sb.to_string()
}

///|
/// The engine's own bookkeeping, read straight from the sheet: how many live
/// rectangles the indexes hold, how lumpy the column buckets are and how many
/// column buckets are active. Nothing here is estimated — that is the point of
/// the panel.
fn stats_html(a : App) -> String {
  let s = @engine.sheet_stats(a.sheet)
  "\{s.ranges} 条矩形 · 最大桶 \{s.max_bucket} · 活跃列桶 \{s.buckets}<br>generation \{s.gen} · 累计重算 \{s.recomputes} 格"
}

///|
fn value_class(v : @engine.Value) -> String {
  match v {
    @engine.VErr(_) => "err"
    @engine.VStr(_) => "str"
    @engine.VNum(_) => "num"
    _ => ""
  }
}

///|
/// The selected rectangle, normalized: first column, first row, last column, last
/// row. A single-cell selection has the same value twice.
fn sel_rect(a : App) -> (Int32, Int32, Int32, Int32) {
  let c1 = if a.sel_col < a.sel_col2 { a.sel_col } else { a.sel_col2 }
  let c2 = if a.sel_col < a.sel_col2 { a.sel_col2 } else { a.sel_col }
  let r1 = if a.sel_row < a.sel_row2 { a.sel_row } else { a.sel_row2 }
  let r2 = if a.sel_row < a.sel_row2 { a.sel_row2 } else { a.sel_row }
  (c1, r1, c2, r2)
}

///|
/// What a dragged selection adds to the heading: how many cells it covers, what
/// their numbers add up to, and whether a broken cell is inside it. Empty for a
/// single cell, which the counters panel already describes.
fn selection_summary(a : App) -> String {
  let (c1, r1, c2, r2) = sel_rect(a)
  if c1 == c2 && r1 == r2 {
    return ""
  }
  let mut cells = 0
  let mut sum = 0.0
  let mut numbers = 0
  let mut broken = false
  for r in r1..<=r2 {
    for c in c1..<=c2 {
      cells = cells + 1
      match @engine.value_at(a.sheet, c, r) {
        @engine.VNum(x) => {
          sum = sum + x
          numbers = numbers + 1
        }
        @engine.VErr(_) => broken = true
        _ => ()
      }
    }
  }
  let sums = if numbers == 0 {
    ""
  } else {
    " · 求和 \{@engine.fmt_num(sum)}"
  }
  let err = if broken { " · 含错误" } else { "" }
  " · 选区 \{c2 - c1 + 1} × \{r2 - r1 + 1} = \{cells} 格\{sums}\{err}"
}

///|
pub fn shell_html(version : String) -> String {
  let sb = StringBuilder()
  sb.write_string(
    "<header class=\"topbar\"><div class=\"brand\"><span class=\"mark\" aria-hidden=\"true\">◧</span><div><h1>Cutoff</h1><p>MoonBit 增量计算引擎 · 一次编辑：重算了哪些、跳过了哪些、为什么</p></div></div><div class=\"badges\"><span class=\"badge\">MoonBit → ESM</span><span class=\"badge ghost\">v\{html_escape(version)}</span></div></header>",
  )
  sb.write_string(
    "<section class=\"toolbar\"><div class=\"group\"><span class=\"label\">场景</span><button class=\"btn\" aria-pressed=\"false\" data-demo=\"invoice\">发票</button><button class=\"btn\" aria-pressed=\"false\" data-demo=\"chain\">Cutoff 链</button><button class=\"btn\" aria-pressed=\"false\" data-demo=\"grid\">10 万格</button></div>",
  )
  sb.write_string(
    "<div class=\"group\"><span class=\"label\">对照</span><button class=\"btn\" id=\"compare\">全量重算 vs 增量</button><button class=\"btn accent\" id=\"autoplay\">自动演示</button><button class=\"btn\" id=\"replay\">回放传播</button></div>",
  )
  sb.write_string(
    "<div class=\"group\"><span class=\"label\">错误注入</span><button class=\"btn danger\" data-inject=\"cycle\">循环引用</button><button class=\"btn danger\" data-inject=\"ref\">#REF!</button><button class=\"btn danger\" data-inject=\"div0\">除零</button><button class=\"btn danger\" data-inject=\"parse\">语法错误</button></div>",
  )
  sb.write_string(
    "<div class=\"group\"><span class=\"label\">查找</span><input id=\"find\" class=\"find-input\" placeholder=\"文本或显示值\" spellcheck=\"false\" autocomplete=\"off\" aria-label=\"查找内容\"></div>",
  )
  sb.write_string(
    "<div class=\"group\"><span class=\"label\">名称</span><input id=\"name-input\" class=\"find-input\" list=\"name-options\" placeholder=\"给选区起名，如 预算\" spellcheck=\"false\" autocomplete=\"off\" aria-label=\"名称\"><datalist id=\"name-options\"></datalist><button class=\"btn\" id=\"name-define\">定义</button><button class=\"btn\" id=\"name-remove\">删除</button></div>",
  )
  sb.write_string(
    "<div class=\"group\"><span class=\"label\">工作表</span><button class=\"btn\" id=\"export\">导出 CSV</button><button class=\"btn\" id=\"import\">导入 CSV</button><button class=\"btn\" id=\"slice\" title=\"把选中格的依赖闭包导出成 CSV\">依赖切片</button><button class=\"btn\" id=\"slice-load\" title=\"把选中格的依赖闭包载入成一张新表\">打开切片</button><button class=\"btn\" id=\"trace\" title=\"把本次重算逐格导出成 CSV（触发 / 输入变化 / 跳过 / 环，以及值有没有变）\">传播报告</button><button class='btn' id='trace-html' title='把本次重算导出成单文件 HTML（计数、传播子图、逐格 trace，离线可开）'>传播报告 HTML</button><button class=\"btn\" id=\"reset\">重置</button><input type=\"file\" id=\"csv-file\" accept=\".csv,text/csv\" hidden></div></section>",
  )
  sb.write_string(
    "<main><section class=\"panel grid-panel\"><div class=\"panel-head\"><h2>工作簿 <span class=\"meta\" id=\"sheet-meta\"></span></h2><div class=\"formula-bar\"><span class=\"addr\" id=\"cell-addr\">A1</span><input id=\"formula-input\" aria-label=\"当前单元格内容\" spellcheck=\"false\" autocomplete=\"off\" placeholder=\"输入数值、文本，或 =SUM(A2:A6) 这样的公式\"><button class=\"btn tiny\" id=\"commit\">提交</button></div></div>",
  )
  sb.write_string(
    "<div class=\"grid-scroll\" id=\"grid-scroll\"><table id=\"grid\" aria-label=\"工作簿\"></table></div><div class=\"hscroll hidden\" id=\"hscroll\"><div class=\"hscroll-inner\" id=\"hscroll-inner\"></div></div>",
  )
  sb.write_string(
    "<p class=\"hint\">双击单元格可直接编辑，<kbd>Enter</kbd> 提交、<kbd>Esc</kbd> 取消、<kbd>Tab</kbd> 提交并右移；<kbd>↑</kbd><kbd>↓</kbd><kbd>←</kbd><kbd>→</kbd> 移动，<kbd>Del</kbd> 清空，<kbd>Ctrl</kbd>+<kbd>Z</kbd> 撤销、<kbd>Ctrl</kbd>+<kbd>Y</kbd> 重做。选中格子时，<span class=\"k-pred\">蓝框</span>是它的输入，<span class=\"k-succ\">橙框</span>是它的下游。内容自动存到浏览器本地，也可以导出 CSV。<span class=\"persist\" id=\"persist-note\"></span></p></section>",
  )
  sb.write_string(
    "<aside class=\"side\"><section class=\"panel\"><h2>本次重算 <span class=\"meta\" id=\"gen\"></span></h2><div class=\"counters\" id=\"counters\" aria-live=\"polite\"></div><div class=\"bar\" id=\"bar\"></div><div class=\"timing\" id=\"timing\" aria-live=\"polite\"></div><div class=\"stats\" id=\"stats\"></div></section>",
  )
  sb.write_string(
    "<section class=\"panel\"><h2>传播子图</h2><svg id=\"graph\" viewBox=\"0 0 340 230\" role=\"img\" aria-label=\"本次重算的依赖子图\"></svg><p class=\"legend\"><span class=\"dot root\"></span>触发 <span class=\"dot input\"></span>输入变化 <span class=\"dot cutoff\"></span>cutoff 跳过 <span class=\"dot cycle\"></span>环</p><p class=\"ring-note\" id=\"ring-note\"></p><p class=\"ring-note\" id=\"replay-note\"></p></section>",
  )
  sb.write_string(
    "<section class=\"panel\"><h2>为什么 <span class=\"meta\" id=\"why-cell\"></span></h2><div class=\"why\" id=\"why\"></div></section>",
  )
  sb.write_string(
    "<section class=\"panel\"><h2>求值过程 <span class=\"meta\" id=\"steps-cell\"></span></h2><ol class=\"steps\" id=\"steps\"></ol><p class=\"lint\" id=\"lint\"></p></section>",
  )
  sb.write_string(
    "<section class=\"panel\"><h2>溯源 <span class=\"meta\" id=\"prov-cell\"></span></h2><div class=\"prov\" id=\"prov\"></div></section>",
  )
  sb.write_string(
    "<section class=\"panel\"><h2>日志</h2><ol class=\"log\" id=\"log\"></ol></section></aside></main>",
  )
  sb.write_string(
    "<footer class=\"footer\"><span>引擎：<code>shine-gengar/cutoff</code> · 浏览器内运行 MoonBit 编译产物</span><span><a href=\"./interop.html\">跟 mooncalc 对拍（93.6%）</a> · <a href=\"./judge.html\">评委验收</a> · <a href=\"./xlsx-check.html\">xlsx 体检</a> · 所有计数与耗时均来自本次调用，无预置数据 · <a href=\"./LICENSE.txt\">Apache-2.0</a> · <a href=\"./NOTICE.txt\">NOTICE</a></span></footer>",
  )
  sb.write_string(
    "<div class=\"fill-handle hidden\" id=\"fill-handle\" role=\"button\" aria-label=\"拖到目标格填充\"></div>",
  )
  sb.write_string("<div class=\"toast\" id=\"toast\"></div>")
  sb.to_string()
}

///|
/// Marks the highlighted cells that fall inside the visible window. Every visible
/// cell asks "highlighted?" once per render, so the lookup has to be O(1) — but a
/// hash set and a sorted array each pull ~10 KB of core code into the bundle. A
/// flag array of `width * rows` bools is cheaper than either, and O(deps) to fill.
fn mark_visible(
  cells : Array[Int32],
  cols : Int32,
  first : Int32,
  width : Int32,
  rows : Int32,
) -> Array[Bool] {
  let marks = Array::make(width * rows, false)
  for idx in cells {
    let c = idx % cols
    let r = idx / cols
    if c >= first && c < first + width && r < rows {
      marks[r * width + (c - first)] = true
    }
  }
  marks
}

///|
/// The `<col>` list for the current column width. Rewritten on its own when only
/// the width changes, so a reflow does not cost a table rebuild.
fn grid_colgroup(a : App, width : Int32) -> String {
  let sb = StringBuilder()
  sb.write_string("<col style=\"width:\{ROWHEAD_W}px\">")
  for i in 0..<width {
    sb.write_string("<col style=\"width:\{a.cw}px\">")
    ignore(i)
  }
  sb.to_string()
}

///|
/// The table shape without any cell content: colgroup, header row, and one empty
/// `<td>` per visible cell carrying nothing but its coordinates. Written once per
/// structural change; `render_grid` fills it in afterwards.
fn grid_skeleton(a : App, first : Int32, width : Int32) -> String {
  let sb = StringBuilder()
  sb.write_string("<colgroup>")
  sb.write_string(grid_colgroup(a, width))
  sb.write_string("</colgroup><thead><tr><th class=\"corner\"></th>")
  for i in 0..<width {
    let label = match @engine.letters_of_col(first + i) {
      Some(name) => name
      None => "?"
    }
    sb.write_string("<th>\{label}</th>")
  }
  sb.write_string("</tr></thead><tbody>")
  for r in 0..<a.sheet.rows {
    sb.write_string("<tr><th>\{r + 1}</th>")
    for i in 0..<width {
      sb.write_string("<td data-c=\"\{first + i}\" data-r=\"\{r}\"></td>")
    }
    sb.write_string("</tr>")
  }
  sb.write_string("</tbody>")
  sb.to_string()
}

///|
/// Paints the grid. The table is rebuilt only when its *structure* changes — sheet
/// shape, visible width, first column, column width — and after that a render
/// writes just the cells whose text, value class, selection or dependency
/// highlight differs from what is already on screen. Rewriting the whole table on
/// every keystroke was the largest remaining cost in the page: on the 100k-cell
/// demo it meant 3000 `<td>` nodes destroyed and recreated for an edit that
/// changed seven cells.
pub fn render_grid(a : App) -> Unit {
  let grid = qs("#grid")
  if absent(grid) {
    return
  }
  let t0 = now_ms()
  let width = visible_cols(a)
  let max_first = if a.sheet.cols - width < 0 {
    0
  } else {
    a.sheet.cols - width
  }
  let first = if a.col_offset > max_first { max_first } else { a.col_offset }
  a.col_offset = first
  a.cw = measure_col_width(width)
  let slots = width * a.sheet.rows
  // Column width is deliberately NOT part of the key: it is measured from the
  // scroll container, and the container's own width settles one frame after a
  // demo switch (a horizontal scrollbar appears). Putting it in the key made that
  // one reflow rebuild every cell; instead a changed width rewrites the colgroup,
  // which is thirteen elements.
  let key = "\{a.sheet.cols}|\{a.sheet.rows}|\{width}|\{first}"
  let rebuild = key != a.grid_key || a.grid_cells.length() != slots.to_int()
  if rebuild {
    set_html(grid, grid_skeleton(a, first, width))
    a.grid_cells = []
    for td in qsa(grid, "td") {
      a.grid_cells.push(td)
    }
    a.grid_sig = Array::make(slots, "")
    a.grid_key = key
    a.grid_cw = a.cw
  } else if a.grid_cw != a.cw {
    let cols = grid_colgroup(a, width)
    let cg = qs("#grid colgroup")
    if !absent(cg) {
      set_html(cg, cols)
    }
    a.grid_cw = a.cw
  }
  a.dom_rebuild = rebuild
  // Dependency highlight: outline what the selected cell reads (blue) and what
  // reads it (orange). Recomputed on every render, so it follows edits.
  let preds = mark_visible(
    @engine.direct_precedents(a.sheet, a.sel_col, a.sel_row),
    a.sheet.cols,
    first,
    width,
    a.sheet.rows,
  )
  let succs = mark_visible(
    @engine.direct_dependents(a.sheet, a.sel_col, a.sel_row),
    a.sheet.cols,
    first,
    width,
    a.sheet.rows,
  )
  let ring = ring_marks(a, first, width)
  let hits = mark_visible(a.hits, a.sheet.cols, first, width, a.sheet.rows)
  let mut writes = 0
  for r in 0..<a.sheet.rows {
    for i in 0..<width {
      let c = first + i
      // A cell being edited holds an <input>; the patch must not overwrite it.
      if a.editing && c == a.edit_col && r == a.edit_row {
        continue
      }
      let slot = r * width + i
      let v = @engine.value_at(a.sheet, c, r)
      let text = @engine.text_at(a.sheet, c, r)
      let (sc1, sr1, sc2, sr2) = sel_rect(a)
      let in_sel = c >= sc1 && c <= sc2 && r >= sr1 && r <= sr2
      // The dependency highlight explains one cell; on a dragged rectangle it would
      // outline two unrelated sets, so it only appears for a single cell.
      let single = sc1 == sc2 && sr1 == sr2
      let cls = value_class(v) +
        (if in_sel { " sel" } else { "" }) +
        (if ring[slot] { " ring" } else { "" }) +
        (if hits[slot] { " hit" } else { "" }) +
        (if !single {
          ""
        } else if preds[slot] {
          " hl-pred"
        } else if succs[slot] {
          " hl-succ"
        } else {
          ""
        })
      // A tooltip on every cell costs one attribute per rendered cell and repeats
      // text that is already on screen; only the ones that get elided need one.
      let tip = if text.length() > 12 { html_escape(text) } else { "" }
      let shown = @engine.to_text(v)
      let sig = "\{cls}|\{tip}|\{shown}"
      if rebuild || a.grid_sig[slot] != sig {
        let td = a.grid_cells[slot]
        set_attr(td, "class", cls)
        set_text(td, shown)
        set_attr(td, "title", tip)
        a.grid_sig[slot] = sig
        writes = writes + 1
      }
    }
  }
  a.dom_writes = writes
  a.render_ms = now_ms() - t0
  // The write count belongs next to the grid it describes, and it is updated
  // here rather than in render_status because selecting a cell re-renders the
  // grid without going through status.
  write_meta(a)
  set_width(grid, (ROWHEAD_W + width * a.cw).to_double())
  sync_hscroll(a)
  place_fill_handle(a)
}

///|
/// Pins the fill handle to the bottom-right corner of the selection. The position
/// comes from the cell's measured rectangle, not from arithmetic on column widths,
/// so it stays correct while the table is scrolled or the window resizes — and it
/// hides instead of drifting when the corner cell is scrolled out of view.
fn place_fill_handle(a : App) -> Unit {
  let handle = qs("#fill-handle")
  if absent(handle) {
    return
  }
  let (_, _, c2, r2) = sel_rect(a)
  let td = qs(td_selector(c2, r2))
  if absent(td) {
    toggle_class(handle, "hidden", true)
    return
  }
  toggle_class(handle, "hidden", false)
  set_fixed(handle, rect_right(td) - 4.0, rect_bottom(td) - 4.0)
}

///|
pub fn sync_hscroll(a : App) -> Unit {
  let bar = qs("#hscroll")
  if absent(bar) {
    return
  }
  let width = visible_cols(a)
  let need = a.sheet.cols > width
  toggle_class(bar, "hidden", !need)
  if !need {
    return
  }
  let inner = qs("#hscroll-inner")
  if !absent(inner) {
    set_width(inner, (ROWHEAD_W + a.sheet.cols * a.cw).to_double())
  }
  let want = (a.col_offset * a.cw).to_double()
  let have = scroll_left(bar)
  let delta = if have > want { have - want } else { want - have }
  if delta > 1.0 {
    set_scroll_left(bar, want)
  }
}

///|
/// One decimal place, without going through the engine's cell-number formatting:
/// this is a millisecond count, not a value.
fn one_decimal(x : Double) -> String {
  let scaled : Int32 = (x * 10.0 + 0.5).to_int()
  "\{scaled / 10}.\{scaled % 10}"
}

///|
/// What the grid panel's heading says: the sheet shape, how many cells the last
/// render actually wrote, and how long the first paint took. All three are
/// measured; none is estimated.
fn meta_html(a : App) -> String {
  let rebuilt = if a.dom_rebuild { "（整表重建）" } else { "" }
  let boot = if a.boot_ms < 0.0 {
    ""
  } else {
    " · 首屏 \{one_decimal(a.boot_ms)} ms"
  }
  let render = if a.render_ms < 0.0 {
    ""
  } else {
    " · 渲染 \{one_decimal(a.render_ms)} ms"
  }
  let fps = if a.scroll_gap_ms < 0.0 {
    ""
  } else {
    " · 滚动中位帧间隔 \{one_decimal(a.scroll_gap_ms)} ms"
  }
  "\{a.sheet.cols} × \{a.sheet.rows} = \{grouped(a.sheet.cols * a.sheet.rows)} 单元格 · 渲染写入 \{a.dom_writes} 格\{rebuilt}\{render}\{fps}\{boot}\{names_summary(a)}\{selection_summary(a)}"
}

///|
/// The names defined on this sheet, in the meta line next to the shape: a name
/// a user cannot see is a name they will never use.
fn names_summary(a : App) -> String {
  let names = @engine.names_of(a.sheet)
  if names.length() == 0 {
    return ""
  }
  let labels : Array[String] = []
  for r in names {
    labels.push(html_escape(r.label()))
  }
  " · 名称 " + labels.join(" · ")
}

///|
fn write_meta(a : App) -> Unit {
  let meta = qs("#sheet-meta")
  if !absent(meta) {
    set_html(meta, meta_html(a))
  }
}

///|
/// The names as suggestions for the box: the input's `list=` points here, so a
/// sheet with a dozen names does not have to be memorised.
fn write_name_options(a : App) -> Unit {
  let list = qs("#name-options")
  if absent(list) {
    return
  }
  let sb = StringBuilder()
  for n in @engine.names_of(a.sheet) {
    sb.write_string("<option value=\"" + html_escape(n.name) + "\"></option>")
  }
  set_html(list, sb.to_string())
}

///|
pub fn render_status(a : App) -> Unit {
  write_meta(a)
  write_name_options(a)
  let note = qs("#persist-note")
  if !absent(note) {
    set_html(note, html_escape(a.note))
  }
}

///|
pub fn render_toast(a : App) -> Unit {
  let box = qs("#toast")
  if absent(box) {
    return
  }
  set_html(box, html_escape(a.toast_text))
  toggle_class(box, "show", a.toast_on)
}

///|
pub fn sync_formula(a : App) -> Unit {
  let addr = qs("#cell-addr")
  if !absent(addr) {
    set_html(addr, @engine.cell_name(a.sel_col, a.sel_row))
  }
  let input = qs("#formula-input")
  if !absent(input) {
    if !a.editing {
      set_value(input, @engine.text_at(a.sheet, a.sel_col, a.sel_row))
    }
  }
}

///|
fn counter_html(label : String, value : Int32, cls : String) -> String {
  "<div class=\"counter \{cls}\"><span class=\"k\">\{label}</span><span class=\"v\">\{value}</span></div>"
}

///|
pub fn render_side(a : App) -> Unit {
  let rep = a.report
  let counters = qs("#counters")
  if !absent(counters) {
    let cls4 = if rep.cycles > 0 { "warn" } else { "" }
    let sb = StringBuilder()
    sb.write_string(counter_html("重算 recomputed", rep.recomputed, "hot"))
    sb.write_string(counter_html("跳过 cutoff", rep.skipped, "cool"))
    sb.write_string(counter_html("受影响 visited", rep.visited, ""))
    sb.write_string(counter_html("值变化 changed", rep.changed, cls4))
    set_html(counters, sb.to_string())
  }
  let bar = qs("#bar")
  if !absent(bar) {
    let total = if rep.visited < 1 { 1 } else { rep.visited }
    let rw = rep.recomputed * 100 / total
    let sw = if rep.cycles > 0 {
      0
    } else {
      let rest = 100 - rw
      if rest < 0 {
        0
      } else {
        rest
      }
    }
    set_html(
      bar,
      "<i class=\"r\" style=\"width:\{rw}%\"></i><i class=\"s\" style=\"width:\{sw}%\"></i>",
    )
  }
  let timing = qs("#timing")
  if !absent(timing) {
    set_html(timing, timing_html(a))
  }
  let stats = qs("#stats")
  if !absent(stats) {
    set_html(stats, stats_html(a))
  }
  let gen = qs("#gen")
  if !absent(gen) {
    set_html(gen, "generation \{rep.gen}")
  }
  let graph = qs("#graph")
  if !absent(graph) {
    set_html(graph, graph_html(a))
  }
  let ring_note = qs("#ring-note")
  if !absent(ring_note) {
    set_html(ring_note, ring_note_html(a))
  }
  let prov = qs("#prov")
  if !absent(prov) {
    set_html(prov, prov_html(a))
  }
  let prov_cell = qs("#prov-cell")
  if !absent(prov_cell) {
    set_html(prov_cell, @engine.cell_name(a.sel_col, a.sel_row))
  }
  let log = qs("#log")
  if !absent(log) {
    set_html(log, log_html(a))
  }
  let steps = qs("#steps")
  if !absent(steps) {
    set_html(steps, steps_html(a))
  }
  let steps_cell = qs("#steps-cell")
  if !absent(steps_cell) {
    set_html(steps_cell, @engine.cell_name(a.sel_col, a.sel_row))
  }
  let lint = qs("#lint")
  if !absent(lint) {
    set_html(lint, lint_html(a))
  }
  let why = qs("#why")
  if !absent(why) {
    set_html(why, why_html(a))
  }
  let why_cell = qs("#why-cell")
  if !absent(why_cell) {
    set_html(why_cell, @engine.cell_name(a.sel_col, a.sel_row))
  }
}

///|
/// Why the selected cell took part in the sweep, in one sentence. This is the
/// report's own trace plus `cutoff_reason`: a skipped cell names the upstream
/// cell that recomputed and kept its value, which is the stop.
///
/// A full recompute is a different story: every formula was forced, so there is
/// no skip to explain and `cutoff_reason` deliberately declines to invent one.
fn why_html(a : App) -> String {
  if a.report.full {
    let cell = a.sel_row * a.sheet.cols + a.sel_col
    let mut why : @engine.TraceWhy? = None
    for entry in a.report.trace {
      if entry.cell == cell {
        why = Some(entry.why)
      }
    }
    match why {
      None =>
        return "整表重算：这一格不是公式，没有参与这一次求值。"
      Some(@engine.TCycle) =>
        return "整表重算：这一格在环上，值是 <code>#CYCLE!</code>。"
      Some(_) => ()
    }
    if a.report.changed_cells.contains(cell) {
      return "整表重算（每个公式都算了一遍）：这一格重算了，值变了；它没有被「跳过」，所以没有传播停点。"
    }
    return "整表重算（每个公式都算了一遍）：这一格重算了，值没变；它没有被「跳过」，所以没有传播停点。"
  }
  match @engine.cutoff_reason(a.sheet, a.report, a.sel_col, a.sel_row) {
    Some(reason) => {
      let at = @engine.cell_name(reason.col, reason.row)
      if reason.steps == 0 {
        "这一格重算了，但值仍是 <code>\{html_escape(reason.value)}</code>（<code>\{html_escape(reason.text)}</code>）；传播在这里停住，下游没有重算。"
      } else {
        "这一格被跳过。上游 <code>\{at}</code> 重算后仍是 <code>\{html_escape(reason.value)}</code>（<code>\{html_escape(reason.text)}</code>），传播在那里停住（隔 \{reason.steps} 跳）。"
      }
    }
    None => {
      let cell = a.sel_row * a.sheet.cols + a.sel_col
      let mut why : @engine.TraceWhy? = None
      for entry in a.report.trace {
        if entry.cell == cell {
          why = Some(entry.why)
        }
      }
      // An error has its own story, and it does not need the trace: the graph
      // alone says which cell computed it. This is the half the panel never had.
      if @engine.error_source(a.sheet, a.sel_col, a.sel_row) is Some(src) {
        return error_html(src)
      }
      let rows = @engine.trace_rows(a.report)
      let truncated = @engine.trace_truncated(a.report)
      if why is None && truncated {
        return "这次扫描碰了 \{a.report.visited} 格，报告只留了前 \{rows} 格的 trace（上限），这一格不在其中，所以查不到停点。"
      }
      let skipped = if truncated {
        "这一格被跳过；它的停点在 trace 之外（这次扫描 \{a.report.visited} 格，报告只留前 \{rows} 格）。"
      } else {
        "这一格被跳过，但报告里找不到停点——报告是引擎自己写的，这不该发生。"
      }
      match why {
        Some(@engine.TRoot) =>
          "触发格：这次编辑从 <code>\{@engine.cell_name(a.sel_col, a.sel_row)}</code> 开始。"
        Some(@engine.TInput) =>
          "输入变了，重算后值也变了；传播继续。"
        Some(@engine.TCycle) =>
          "它在环上；这个值会作为 <code>#CYCLE!</code> 向下游传播。"
        Some(@engine.TCutoff) => skipped
        None => "这一格不在本次重算的受影响集合里。"
      }
    }
  }
}

///|
/// The static audit for the selected cell, as one line. Empty unless there is
/// something to say: a clean cell should not take up room on a panel it shares
/// with the evaluation steps.
fn lint_html(a : App) -> String {
  let findings = @engine.lint_cell(a.sheet, a.sel_col, a.sel_row)
  if findings.length() == 0 {
    return ""
  }
  let sb = StringBuilder()
  sb.write_string("<strong>体检</strong> ")
  for i in 0..<findings.length() {
    if i > 0 {
      sb.write_string(" · ")
    }
    sb.write_string(html_escape(findings[i.to_int()].msg))
  }
  sb.to_string()
}

///|
/// The selected cell's formula, one line per subexpression with the value it
/// produced. The tree is drawn with indentation rather than nested markup: the
/// engine returns a flat pre-order walk, and one `<li>` per step keeps this panel
/// as cheap to re-render as the log next to it.
fn steps_html(a : App) -> String {
  let (steps, cut) = @engine.explain_steps(a.sheet, a.sel_col, a.sel_row)
  if steps.length() == 0 {
    let text = @engine.text_at(a.sheet, a.sel_col, a.sel_row)
    if text.length() > 0 && ch_at(text, 0) == '=' {
      return "<li class=\"empty\">公式解析失败：没有可展开的求值过程</li>"
    }
    return "<li class=\"empty\">这一格不是公式。双击它写一个 =A1*2 试试。</li>"
  }
  let sb = StringBuilder()
  for i in 0..<steps.length() {
    let s = steps[i.to_int()]
    let pad = s.depth * 14
    sb.write_string(
      "<li style=\"padding-left:\{pad}px\"><code>\{html_escape(s.text)}</code><span class=\"v\">\{html_escape(s.value)}</span></li>",
    )
  }
  if cut {
    // A prefix drawn without a note reads as the whole tree.
    sb.write_string(
      "<li class=\"empty\">这个公式更大，只画了前 \{steps.length()} 步。</li>",
    )
  }
  sb.to_string()
}

///|
fn timing_html(a : App) -> String {
  let sb = StringBuilder()
  if a.last_ms >= 0.0 {
    sb.write_string(
      "<div class=\"row\"><span>本次增量</span><span>\{fixed2(a.last_ms)} ms</span></div>",
    )
    // The grid is patched, not rebuilt: the count lives in the grid heading, next
    // to the sheet shape it describes.
  }
  if a.has_cmp {
    let ratio = a.cmp_full_ms /
      (if a.cmp_inc_ms < 0.01 { 0.01 } else { a.cmp_inc_ms })
    sb.write_string(
      "<div class=\"row\"><span>全量重算</span><span>\{fixed2(a.cmp_full_ms)} ms · \{a.cmp_full_n} 格</span></div>",
    )
    sb.write_string(
      "<div class=\"row\"><span>本次编辑</span><span>\{fixed2(a.cmp_inc_ms)} ms · \{a.cmp_inc_n} 格</span></div>",
    )
    sb.write_string(
      "<div class=\"row\"><span>倍率</span><span class=\"win\">×\{fixed1(ratio)}</span></div>",
    )
  }
  if sb.to_string().length() == 0 {
    sb.write_string(
      "<div class=\"row\"><span>等待一次编辑…</span><span></span></div>",
    )
  }
  sb.to_string()
}

///|
fn fixed1(x : Double) -> String {
  // One decimal, without dragging in a formatting API for two call sites.
  let scaled = (x * 10.0 + 0.5).to_int()
  "\{scaled / 10}.\{scaled % 10}"
}

///|
fn fixed2(x : Double) -> String {
  let scaled = (x * 100.0 + 0.5).to_int()
  let whole = scaled / 100
  let frac = scaled % 100
  let pad = if frac < 10 { "0" } else { "" }
  "\{whole}.\{pad}\{frac}"
}

///|
fn log_html(a : App) -> String {
  let sb = StringBuilder()
  for i in 0..<a.log.length() {
    sb.write_string(a.log[i])
  }
  sb.to_string()
}

///|
fn prov_html(a : App) -> String {
  let sb = StringBuilder()
  let v = @engine.value_at(a.sheet, a.sel_col, a.sel_row)
  let text = @engine.text_at(a.sheet, a.sel_col, a.sel_row)
  sb.write_string(
    "<div class=\"item\"><span>\{@engine.cell_name(a.sel_col, a.sel_row)}</span><span class=\"val\">\{html_escape(@engine.to_text(v))}</span></div>",
  )
  if text.length() > 0 && text[0:1].to_owned() == "=" {
    sb.write_string(
      "<div class=\"item\"><span>公式</span><span class=\"val\">\{html_escape(truncate(text, 34))}</span></div>",
    )
  }
  let chain = @engine.provenance(a.sheet, a.sel_col, a.sel_row, 6)
  if chain.length() == 0 {
    sb.write_string(
      "<div class=\"item\"><span>没有上游依赖</span><span class=\"val\">字面量 / 空</span></div>",
    )
  } else {
    let cap = if chain.length() > 14 { 14 } else { chain.length() }
    for i in 0..<cap {
      let from = chain[i].0
      let level = chain[i].1
      let to = chain[i].2
      sb.write_string(
        "<div class=\"item\"><span>\{@engine.cell_name(from % a.sheet.cols, from / a.sheet.cols)} → \{@engine.cell_name(to % a.sheet.cols, to / a.sheet.cols)}</span><span class=\"val\">L\{level}</span></div>",
      )
    }
  }
  sb.to_string()
}

///|
fn truncate(s : String, n : Int32) -> String {
  if s.length() <= n {
    return s
  }
  let head = s[0:n.to_int()].to_owned()
  "\{head}…"
}

// ---------------------------------------------------------------- graph

///|
priv struct GNode {
  cell : Int32
  why : @engine.TraceWhy
}

///|
fn node_index(nodes : Array[GNode], cell : Int32) -> Int32 {
  for i in 0..<nodes.length() {
    if nodes[i].cell == cell {
      return i.to_int()
    }
  }
  -1
}

///|
fn graph_html(a : App) -> String {
  let rep = a.report
  let nodes : Array[GNode] = []
  let cap = if rep.trace.length() > TRACE_NODES {
    TRACE_NODES
  } else {
    rep.trace.length()
  }
  for i in 0..<cap {
    nodes.push(GNode::{ cell: rep.trace[i].cell, why: rep.trace[i].why, })
  }
  let sb = StringBuilder()
  if nodes.length() == 0 {
    sb.write_string(
      "<text x=\"170\" y=\"118\" fill=\"#5f6f8d\" font-size=\"11\" text-anchor=\"middle\">本次没有重算节点</text>",
    )
    return sb.to_string()
  }
  let all_edges = @engine.trace_edges(a.sheet, rep)
  let edges : Array[(Int32, Int32)] = []
  let indeg : Array[Int32] = Array::make(nodes.length(), 0)
  for k in 0..<all_edges.length() {
    let from = all_edges[k].0
    let to = all_edges[k].1
    let fi = node_index(nodes, from)
    let ti = node_index(nodes, to)
    if fi >= 0 && ti >= 0 {
      edges.push((from, to))
      indeg[ti.to_int()] = indeg[ti.to_int()] + 1
    }
  }
  let level : Array[Int32] = Array::make(nodes.length(), -1)
  let queue : Array[Int32] = []
  for i in 0..<nodes.length() {
    if indeg[i] == 0 {
      level[i] = 0
      queue.push(i.to_int())
    }
  }
  if queue.length() == 0 {
    level[0] = 0
    queue.push(0)
  }
  let mut head = 0
  let mut steps = 0
  while head < queue.length() && steps < 4000 {
    steps = steps + 1
    let i = queue[head]
    head = head + 1
    for k in 0..<edges.length() {
      if edges[k].0 == nodes[i.to_int()].cell {
        let j = node_index(nodes, edges[k].1)
        if j >= 0 {
          let candidate = level[i.to_int()] + 1
          if candidate > level[j.to_int()] {
            level[j.to_int()] = candidate
            queue.push(j)
          }
        }
      }
    }
  }
  let mut max_level = 0
  for i in 0..<nodes.length() {
    if level[i] < 0 {
      level[i] = 0
    }
    if level[i] > max_level {
      max_level = level[i]
    }
  }
  let horizontal = max_level >= 5
  let radius = if horizontal {
    if max_level >= 8 {
      9.0
    } else {
      11.0
    }
  } else if max_level > 6 {
    9.0
  } else {
    12.0
  }
  let w = 340.0
  let h = 230.0
  let pad = 22.0
  let xs : Array[Double] = Array::make(nodes.length(), 0.0)
  let ys : Array[Double] = Array::make(nodes.length(), 0.0)
  let placed : Array[Bool] = Array::make(nodes.length(), false)
  let mut lv = 0
  while lv <= max_level {
    let members : Array[Int32] = []
    for i in 0..<nodes.length() {
      if level[i] == lv && members.length() < 6 {
        members.push(i.to_int())
      }
    }
    let count = members.length()
    for k in 0..<count {
      let i = members[k]
      if horizontal {
        let x = if max_level > 0 {
          pad + lv.to_double() * (w - 2.0 * pad) / max_level.to_double()
        } else {
          w / 2.0
        }
        let spread = if count > 1 {
          let raw = (h - 2.0 * pad) / count.to_double()
          if raw > 30.0 {
            30.0
          } else {
            raw
          }
        } else {
          0.0
        }
        let y = h / 2.0 +
          (k.to_double() - (count.to_double() - 1.0) / 2.0) * spread
        xs[i.to_int()] = x
        ys[i.to_int()] = y
      } else {
        let x = pad +
          (k.to_double() + 0.5) * (w - 2.0 * pad) / count.to_double()
        let y = if max_level > 0 {
          pad + lv.to_double() * (h - 2.0 * pad) / max_level.to_double()
        } else {
          h / 2.0
        }
        xs[i.to_int()] = x
        ys[i.to_int()] = y
      }
      placed[i.to_int()] = true
    }
    lv = lv + 1
  }
  sb.write_string(
    "<defs><marker id=\"arrow\" viewBox=\"0 0 6 6\" refX=\"5.2\" refY=\"3\" markerWidth=\"4.6\" markerHeight=\"4.6\" orient=\"auto\"><path d=\"M0,0 L6,3 L0,6 z\" fill=\"#33445f\"/></marker></defs>",
  )
  for k in 0..<edges.length() {
    let fi = node_index(nodes, edges[k].0)
    let ti = node_index(nodes, edges[k].1)
    if fi < 0 || ti < 0 {
      continue
    }
    if !placed[fi.to_int()] || !placed[ti.to_int()] {
      continue
    }
    let x1 = xs[fi.to_int()]
    let y1 = ys[fi.to_int()]
    let x2 = xs[ti.to_int()]
    let y2 = ys[ti.to_int()]
    let dx = x2 - x1
    let dy = y2 - y1
    let len = sqrt_pos(dx * dx + dy * dy)
    let rad = radius + 1.0
    let sx = x1 + dx / len * rad
    let sy = y1 + dy / len * rad
    let ex = x2 - dx / len * rad
    let ey = y2 - dy / len * rad
    let cut = if nodes[ti.to_int()].why is @engine.TCutoff {
      " cut"
    } else {
      ""
    }
    sb.write_string(
      "<line class=\"edge\{cut}\" x1=\"\{fixed1(sx)}\" y1=\"\{fixed1(sy)}\" x2=\"\{fixed1(ex)}\" y2=\"\{fixed1(ey)}\" marker-end=\"url(#arrow)\"/>",
    )
  }
  for i in 0..<nodes.length() {
    if !placed[i] {
      continue
    }
    let color = match nodes[i].why {
      @engine.TRoot => "#ffd166"
      @engine.TCycle => "#ef476f"
      @engine.TCutoff => "#6b7a99"
      @engine.TInput => "#4cc9f0"
    }
    let opacity = if nodes[i].why is @engine.TCutoff { "0.45" } else { "0.92" }
    let cell = nodes[i].cell
    let label = @engine.cell_name(cell % a.sheet.cols, cell / a.sheet.cols)
    sb.write_string(
      "<g class=\"node\"><circle cx=\"\{fixed1(xs[i])}\" cy=\"\{fixed1(ys[i])}\" r=\"\{fixed0(radius)}\" fill=\"\{color}\" fill-opacity=\"\{opacity}\" stroke=\"\{color}\"/><text x=\"\{fixed1(xs[i])}\" y=\"\{fixed1(ys[i])}\">\{label}</text></g>",
    )
  }
  if rep.trace.length() > TRACE_NODES {
    sb.write_string(
      "<text x=\"332\" y=\"16\" fill=\"#5f6f8d\" font-size=\"9\" text-anchor=\"end\">+\{rep.trace.length() - TRACE_NODES} 节点</text>",
    )
  }
  sb.to_string()
}

///|
fn fixed0(x : Double) -> String {
  "\{(x + 0.5).to_int()}"
}

///|
fn sqrt_pos(x : Double) -> Double {
  if x <= 0.0 {
    return 0.0
  }
  // Newton iterations are plenty for a 340px viewport and avoid depending on a
  // platform `sqrt` binding.
  let mut guess = x
  let mut i = 0
  while i < 20 {
    guess = 0.5 * (guess + x / guess)
    i = i + 1
  }
  guess
}

///|
pub fn refresh_all(a : App) -> Unit {
  render_grid(a)
  render_side(a)
  render_status(a)
  sync_formula(a)
  render_toast(a)
}

///|
/// Where the selected cell's error came from, in one sentence. The ring is quoted
/// in path order when the error was born on a cycle, because `#CYCLE!` without
/// the loop is a name, not an explanation.
fn error_html(src : @engine.ErrorSource) -> String {
  let at = @engine.cell_name(src.col, src.row)
  let text = html_escape(src.text)
  let code = html_escape(src.code)
  let ring = src.ring.map(p => @engine.cell_name(p.0, p.1)).join(" → ")
  if src.cycle {
    if src.ring.length() == 0 {
      "这一格在环上，值是 <code>\{code}</code>（<code>\{text}</code>）。"
    } else if src.steps == 0 {
      "这一格在环上，值是 <code>\{code}</code>；环是 <code>\{ring}</code>。"
    } else {
      "这一格的 <code>\{code}</code> 来自环上的 <code>\{at}</code>（<code>\{text}</code>，隔 \{src.steps} 跳）；环是 <code>\{ring}</code>。"
    }
  } else if src.steps == 0 {
    "这一格的 <code>\{code}</code> 是它自己算出来的（<code>\{text}</code>），不是从上游收到的。"
  } else {
    "这个 <code>\{code}</code> 来自上游 <code>\{at}</code>（<code>\{text}</code>，隔 \{src.steps} 跳）。"
  }
}
