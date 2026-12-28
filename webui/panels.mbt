// Side-panel HTML builders: why/explain/lint/timing panels, propagation graph
// SVG, error provenance and formatting helpers.
// Split out of view.mbt with package-level visibility unchanged.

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
