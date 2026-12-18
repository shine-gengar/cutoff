// One self-contained HTML file per recalculation.
//
// A CSV trace needs a spreadsheet to look at; the console needs a server. This
// export is a single file that opens offline: the counters, the propagation
// graph as inline SVG, and the same row-per-cell trace `trace_csv` writes. It
// is built from the same `RecalcReport` and `trace_edges` the rest of the
// engine reads, so it cannot tell a different story than the page.

///|
fn html_escape(s : String) -> String {
  let mut needs = false
  for c in s {
    if c == '&' || c == '<' || c == '>' || c == '"' || c == '\'' {
      needs = true
    }
  }
  if !needs {
    return s
  }
  let sb = StringBuilder(capacity=s.length() + 16)
  for c in s {
    if c == '&' {
      sb.write_string("&amp;")
    } else if c == '<' {
      sb.write_string("&lt;")
    } else if c == '>' {
      sb.write_string("&gt;")
    } else if c == '"' {
      sb.write_string("&quot;")
    } else if c == '\'' {
      sb.write_string("&#39;")
    } else {
      sb.write_char(c)
    }
  }
  sb.to_string()
}

///|
fn why_color(why : TraceWhy) -> String {
  match why {
    TRoot => "#2b6cb0"
    TInput => "#dd6b20"
    TCutoff => "#64748b"
    TCycle => "#c53030"
  }
}

///|
fn write_html_graph(
  sb : StringBuilder,
  sheet : Sheet,
  report : RecalcReport,
  edges : Array[(Int32, Int32)],
) -> Unit {
  let why : Map[Int32, TraceWhy] = Map([])
  let seen : Map[Int32, Bool] = Map([])
  let nodes : Array[Int32] = []
  for entry in report.trace {
    why[entry.cell] = entry.why
    if !seen.contains(entry.cell) {
      seen[entry.cell] = true
      nodes.push(entry.cell)
    }
  }
  let preds : Map[Int32, Array[Int32]] = Map([])
  for e in edges {
    if seen.contains(e.0) && seen.contains(e.1) {
      if preds.contains(e.1) {
        preds.at(e.1).push(e.0)
      } else {
        preds[e.1] = [e.0]
      }
    }
  }
  let layer : Map[Int32, Int32] = Map([])
  let mut max_layer = 0
  for entry in report.trace {
    let cell = entry.cell
    let mut l = 0
    if preds.contains(cell) {
      for p in preds.at(cell) {
        let pl = layer.get_or_default(p, 0) + 1
        if pl > l {
          l = pl
        }
      }
    }
    layer[cell] = l
    if l > max_layer {
      max_layer = l
    }
  }
  let buckets : Array[Array[Int32]] = []
  for _ in 0..<(max_layer + 1) {
    buckets.push([])
  }
  for cell in nodes {
    buckets[layer.get_or_default(cell, 0)].push(cell)
  }
  let x : Map[Int32, Int32] = Map([])
  let y : Map[Int32, Int32] = Map([])
  let mut max_x = 0
  for li in 0..<buckets.length() {
    let b = buckets[li]
    b.sort()
    for ci in 0..<b.length() {
      let cell = b[ci]
      let px = 24 + ci * 112
      let py = 24 + li * 58
      x[cell] = px
      y[cell] = py
      if px > max_x {
        max_x = px
      }
    }
  }
  let svg_w = if nodes.length() == 0 { 320 } else { max_x + 112 }
  let svg_h = 24 + max_layer * 58 + 58
  sb.write_string(
    "<div class=\"graph\"><svg width=\"\{svg_w}\" height=\"\{svg_h}\" viewBox=\"0 0 \{svg_w} \{svg_h}\" role=\"img\" aria-label=\"传播子图\">",
  )
  for e in edges {
    if x.contains(e.0) && x.contains(e.1) {
      let x1 = x.at(e.0) + 44
      let y1 = y.at(e.0) + 30
      let x2 = x.at(e.1) + 44
      let y2 = y.at(e.1)
      sb.write_string(
        "<line x1=\"\{x1}\" y1=\"\{y1}\" x2=\"\{x2}\" y2=\"\{y2}\" stroke=\"#94a3b8\" stroke-width=\"1.2\" opacity=\"0.6\"/>",
      )
    }
  }
  for cell in nodes {
    let px = x.get_or_default(cell, 0)
    let py = y.get_or_default(cell, 0)
    let label = cell_name(cell % sheet.cols, cell / sheet.cols)
    let fill = why_color(why.get_or_default(cell, TInput))
    sb.write_string(
      "<g><rect x=\"\{px}\" y=\"\{py}\" width=\"88\" height=\"30\" rx=\"6\" fill=\"\{fill}\"/><text x=\"\{px + 44}\" y=\"\{py + 20}\" text-anchor=\"middle\" fill=\"#fff\" font-size=\"12\" font-family=\"ui-monospace,Menlo,Consolas,monospace\">\{html_escape(label)}</text></g>",
    )
  }
  sb.write_string("</svg></div>")
}

///|
/// One offline HTML page for a recalculation: counters, an inline SVG of the
/// traced dependency subgraph, and the same sorted trace rows `trace_csv`
/// exports. Text, values and addresses are HTML-escaped; the page loads no
/// scripts, fonts or styles from anywhere, so it opens from disk unchanged.
pub fn trace_html(sheet : Sheet, report : RecalcReport) -> String {
  let edges = trace_edges(sheet, report)
  let changed : Map[Int32, Bool] = Map([])
  for node in report.changed_cells {
    changed[node] = true
  }
  let stops = stoppers_with(edges, report, changed)
  let rows : Array[(Int32, TraceWhy, Int32)] = []
  for i in 0..<report.trace.length() {
    let entry = report.trace[i]
    rows.push((entry.cell, entry.why, i))
  }
  rows.sort_by((a, b) => a.0.compare(b.0))
  let out = StringBuilder(capacity=4096 + rows.length() * 180)
  let head_text =
    #|<!doctype html>
    #|<html lang="zh-CN">
    #|<head>
    #|<meta charset="utf-8"/>
    #|<meta name="viewport" content="width=device-width, initial-scale=1"/>
    #|<title>Cutoff 传播报告</title>
    #|<style>
    #|:root { color-scheme: dark; }
    #|body { margin: 0; background: #0b0f17; color: #e5e7eb; font: 14px/1.6 ui-sans-serif, system-ui, "Segoe UI", sans-serif; }
    #|main { max-width: 1120px; margin: 0 auto; padding: 28px 20px 48px; }
    #|h1 { font-size: 24px; margin: 0 0 4px; }
    #|h2 { font-size: 16px; margin: 28px 0 10px; color: #93c5fd; }
    #|.sub { color: #94a3b8; margin: 0 0 18px; }
    #|.cards { display: flex; flex-wrap: wrap; gap: 10px; margin: 18px 0; }
    #|.card { background: #111827; border: 1px solid #1f2937; border-radius: 10px; padding: 10px 14px; min-width: 104px; }
    #|.card span { display: block; color: #94a3b8; font-size: 12px; }
    #|.card strong { font-size: 20px; font-variant-numeric: tabular-nums; }
    #|.graph { overflow: auto; max-height: 560px; border: 1px solid #1f2937; border-radius: 10px; background: #0f172a; padding: 8px; }
    #|table { border-collapse: collapse; width: 100%; font-size: 13px; }
    #|th, td { border: 1px solid #1f2937; padding: 5px 8px; text-align: left; vertical-align: top; }
    #|th { background: #111827; color: #94a3b8; font-weight: 600; }
    #|td.mono { font-family: ui-monospace, Menlo, Consolas, monospace; }
    #|tr.stop td { background: #172554; }
    #|.note { color: #94a3b8; }
    #|footer { margin-top: 32px; color: #64748b; font-size: 12px; }
    #|</style>
    #|</head>
    #|<body>
  out.write_string(head_text)
  out.write_string("<main>\n<h1>Cutoff 传播报告</h1>\n")
  let mode = if report.full { "整表重算" } else { "增量重算" }
  out.write_string(
    "<p class=\"sub\">\{mode} · \{sheet.cols} × \{sheet.rows} 表 · \{sheet.n} 格</p>\n",
  )
  out.write_string("<div class=\"cards\">")
  out.write_string(
    "<div class=\"card\"><span>visited 访问</span><strong>\{report.visited}</strong></div>",
  )
  out.write_string(
    "<div class=\"card\"><span>recomputed 重算</span><strong>\{report.recomputed}</strong></div>",
  )
  out.write_string(
    "<div class=\"card\"><span>skipped 跳过</span><strong>\{report.skipped}</strong></div>",
  )
  out.write_string(
    "<div class=\"card\"><span>changed 值变化</span><strong>\{report.changed}</strong></div>",
  )
  out.write_string(
    "<div class=\"card\"><span>cycles 环</span><strong>\{report.cycles}</strong></div>",
  )
  out.write_string(
    "<div class=\"card\"><span>trace 行</span><strong>\{trace_rows(report)}</strong></div>",
  )
  out.write_string("</div>\n")
  if trace_truncated(report) {
    out.write_string(
      "<p class=\"note\">trace 只保留了前 \{trace_rows(report)} 格（visited \{report.visited}）：这是前缀，不是整次 sweep。</p>\n",
    )
  }
  out.write_string("<h2>传播子图</h2>\n")
  write_html_graph(out, sheet, report, edges)
  out.write_string("\n<h2>逐格 trace</h2>\n<table>\n")
  out.write_string(
    "<thead><tr><th>单元格</th><th>why</th><th>值</th><th>文本</th><th>changed</th><th>停点</th></tr></thead>\n<tbody>\n",
  )
  let mut previous = -1
  for row in rows {
    let node = row.0
    if node == previous {
      continue
    }
    previous = node
    let r = node / sheet.cols
    let c = node - r * sheet.cols
    let stop = stops[row.2]
    let changed_here = changed.get_or_default(node, false)
    let stop_name = if stop.0 >= 0 {
      cell_name(stop.1 % sheet.cols, stop.1 / sheet.cols)
    } else {
      ""
    }
    let row_class = if row.1 is TInput && !changed_here {
      " class=\"stop\""
    } else {
      ""
    }
    out.write_string("<tr\{row_class}>")
    out.write_string("<td class=\"mono\">\{html_escape(cell_name(c, r))}</td>")
    out.write_string("<td>\{trace_why_name(row.1)}</td>")
    out.write_string(
      "<td class=\"mono\">\{html_escape(to_text(value_at(sheet, c, r)))}</td>",
    )
    out.write_string(
      "<td class=\"mono\">\{html_escape(text_at(sheet, c, r))}</td>",
    )
    out.write_string("<td>\{if changed_here { "yes" } else { "no" }}</td>")
    out.write_string("<td class=\"mono\">\{html_escape(stop_name)}</td>")
    out.write_string("</tr>\n")
  }
  out.write_string("</tbody>\n</table>\n")
  out.write_string(
    "<footer>cutoff \{version()} · 同一份 RecalcReport 与 trace_edges，离线自包含；图例：root 蓝 / input_changed 橙 / cutoff 灰 / cycle 红。</footer>\n",
  )
  out.write_string("</main>\n</body>\n</html>\n")
  out.to_string()
}
