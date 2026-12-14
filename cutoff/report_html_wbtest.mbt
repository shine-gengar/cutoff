// The single-file HTML report: offline, self-contained, escaped.

///|
test "trace_html is one self-contained escaped page" {
  let sheet = new_sheet(4, 3)
  ignore(set_cell(sheet, 0, 0, "1"))
  ignore(set_cell(sheet, 1, 0, "=A1+1"))
  ignore(set_cell(sheet, 2, 0, "=A1-A1+5"))
  ignore(set_cell(sheet, 3, 0, "=C1+1"))
  ignore(recompute_all(sheet))
  let report = set_cell(sheet, 0, 0, "2")
  let html = trace_html(sheet, report)
  assert_true(html.has_prefix("<!doctype html>"))
  assert_true(html.contains("<svg"))
  assert_true(html.contains("传播报告"))
  assert_true(html.contains(">B1<"))
  assert_true(html.contains(">input_changed<"))
  assert_true(html.contains("<strong>3</strong>")) // visited: A1, B1, C1
  assert_true(html.contains(">yes<"))
  // No remote assets or scripts: the page opens from disk as-is.
  assert_true(!html.contains("http://"))
  assert_true(!html.contains("https://"))
  assert_true(!html.contains("<script"))
  // Cell text is data, not markup.
  let sheet2 = new_sheet(2, 1)
  ignore(set_cell(sheet2, 0, 0, "<b>&\"x"))
  let report2 = set_cell(sheet2, 1, 0, "=A1")
  let html2 = trace_html(sheet2, report2)
  assert_true(html2.contains("&lt;b&gt;&amp;&quot;x"))
  assert_true(!html2.contains("<b>&"))
}
