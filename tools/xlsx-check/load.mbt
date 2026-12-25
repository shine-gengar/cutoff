// Reading an xlsx worksheet with mbtexcel and turning it into a Cutoff sheet.
//
// This is deliberately a separate, opt-in tool: the published engine has no
// xlsx dependency. Here mbtexcel owns the file format, Cutoff owns the
// recalculation and reporting, and the tool keeps every normalization it makes
// visible in the report.

///|
fn owned_trim(s : String) -> String {
  "\{s.trim()}"
}

///|
fn find_sheet_name(names : Array[String], requested : String) -> Int32? {
  let needle = lower_ascii(owned_trim(requested))
  for i in 0..<names.length() {
    if lower_ascii(names[i]) == needle {
      return Some(i)
    }
  }
  None
}

///|
fn unquote_sheet_name(s : String) -> String {
  if s.length() >= 2 && s.has_prefix("'") && s.has_suffix("'") {
    let inner = s[1:s.length() - 1].to_owned()
    let sb = StringBuilder(capacity=inner.length())
    let mut i = 0
    while i < inner.length() {
      let c = inner.get_char(i).unwrap_or(' ')
      if c == '\'' &&
        i + 1 < inner.length() &&
        inner.get_char(i + 1).unwrap_or(' ') == '\'' {
        sb.write_char('\'')
        i = i + 2
      } else {
        sb.write_char(c)
        i = i + 1
      }
    }
    sb.to_string()
  } else {
    s
  }
}

///|
/// Parses a workbook defined name that points at one A1 cell/rectangle on the
/// chosen sheet. Returns the parsed rectangle or a human-readable skip reason.
fn parse_defined_name_rect(
  refers_to : String,
  selected_lower : String,
) -> ((Int32, Int32, Int32, Int32)?, String) {
  let mut s = owned_trim(refers_to)
  if s.has_prefix("=") {
    s = owned_trim(s[1:].to_owned())
  }
  match s.find("!") {
    None => (None, "引用不是当前工作表的 A1 矩形：\{refers_to}")
    Some(bang) => {
      let sheet_part = owned_trim(s[:bang].to_owned())
      let cell_part = owned_trim(s[bang + 1:].to_owned())
      let target = unquote_sheet_name(sheet_part)
      if lower_ascii(target) != selected_lower {
        (None, "引用了其它工作表：\{target}")
      } else {
        // Normalize `$` anchors / lower-case coordinates, then split on ':'.
        let normalized = normalize_excel_formula("=\{cell_part}")
        let body = if normalized.has_prefix("=") {
          normalized[1:].to_owned()
        } else {
          normalized
        }
        match body.find(":") {
          None =>
            match @cutoff.parse_cell_name(body) {
              Some(p) => (Some((p.0, p.1, p.0, p.1)), "已载入")
              None =>
                (None, "不是单个单元格或矩形引用：\{refers_to}")
            }
          Some(colon) => {
            let a = owned_trim(body[:colon].to_owned())
            let b = owned_trim(body[colon + 1:].to_owned())
            match (@cutoff.parse_cell_name(a), @cutoff.parse_cell_name(b)) {
              (Some(p), Some(q)) => {
                let c1 = if p.0 < q.0 { p.0 } else { q.0 }
                let c2 = if p.0 < q.0 { q.0 } else { p.0 }
                let r1 = if p.1 < q.1 { p.1 } else { q.1 }
                let r2 = if p.1 < q.1 { q.1 } else { p.1 }
                (Some((c1, r1, c2, r2)), "已载入")
              }
              _ => (None, "不是单个单元格或矩形引用：\{refers_to}")
            }
          }
        }
      }
    }
  }
}

///|
/// Largest cell reference mentioned outside string literals in a formula.
fn formula_max_ref(text : String) -> (Int32, Int32) {
  let mut max_c = -1
  let mut max_r = -1
  let n = text.length()
  let mut i = 0
  while i < n {
    let c = ch_at(text, i)
    if c == '"' {
      i = i + 1
      while i < n {
        let ch = ch_at(text, i)
        i = i + 1
        if ch == '"' {
          break
        }
      }
    } else if c == '$' || is_ascii_letter(c) || c == '_' {
      let start = i
      while i < n &&
            (
              ch_at(text, i) == '$' ||
              ch_at(text, i) == '_' ||
              ch_at(text, i) == '.' ||
              is_ascii_digit(ch_at(text, i)) ||
              is_ascii_letter(ch_at(text, i))
            ) {
        i = i + 1
      }
      let token = text[start:i].to_owned()
      let is_call = i < n && ch_at(text, i) == '('
      if !is_call && parse_excel_ref_token(token) is Some(r) {
        if r.col > max_c {
          max_c = r.col
        }
        if r.row > max_r {
          max_r = r.row
        }
      }
    } else {
      i = i + 1
    }
  }
  (max_c, max_r)
}

///|
/// Converts a literal string cell so Cutoff reads it as text, not as a number,
/// boolean or formula. `None` means the text cannot be represented losslessly.
fn literal_string_to_cutoff(s : String) -> String? {
  let special = s.has_prefix("=") ||
    @cutoff.parse_num(s) is Some(_) ||
    upper_ascii(s) == "TRUE" ||
    upper_ascii(s) == "FALSE"
  if !special {
    return Some(s)
  }
  if s.contains("\"") {
    return None
  }
  Some("=\"" + s + "\"")
}

///|
fn xlsx_error_msg(e : @xlsx.XlsxError) -> String {
  @debug.to_string(e)
}

///|
/// Formatted cell text from workbook styles (for example an Excel date serial
/// rendered as a date). Cutoff still receives the raw numeric serial; this is
/// only a human-review column in `cells.csv`.
fn cell_display(
  wb : @xlsx.Workbook,
  sheet_name : String,
  row : Int32,
  col : Int32,
  fallback : String,
) -> String {
  let formatted = wb.get_cell_value_rc(sheet_name, row, col) catch { _ => None }
  match formatted {
    Some(value) => value
    None => fallback
  }
}

///|
fn read_cell_formula(
  ws : @xlsx.Worksheet,
  row : Int32,
  col : Int32,
  formula : @xlsx.CellFormulaInfo,
  address : String,
) -> String? raise ToolError {
  let raw_formula : String? = if formula.formula.length() > 0 {
    Some(formula.formula)
  } else {
    match formula.shared_index {
      Some(idx) => {
        let master_opt = ws.shared_formula_master(idx) catch {
          e =>
            raise Failure(
              "读取 \{address} 的共享公式失败：\{xlsx_error_msg(e)}",
            )
        }
        match master_opt {
          Some(master) => {
            let translated = master.translate_to(row, col) catch {
              e =>
                raise Failure(
                  "展开 \{address} 的共享公式失败：\{xlsx_error_msg(e)}",
                )
            }
            if translated.length() == 0 {
              None
            } else {
              Some(translated)
            }
          }
          None => None
        }
      }
      None => None
    }
  }
  match raw_formula {
    Some(f) => if f.has_prefix("=") { Some(f) } else { Some("=" + f) }
    None => None
  }
}

///|
/// Reads the chosen worksheet and builds a Cutoff sheet. Formula text is kept
/// in its original spelling on `CellInput.original` and normalized on
/// `CellInput.text`; every skipped item is recorded in `warnings`.
fn load_workbook(
  path : String,
  requested_sheet : String?,
) -> Prepared raise ToolError {
  let bytes = @xfs.read_file(path) catch {
    e =>
      raise Failure("读取文件失败：\{path}（\{@debug.to_string(e)}）")
  }
  load_workbook_bytes(bytes, requested_sheet, source_label=path)
}

///|
fn load_workbook_bytes(
  bytes : Bytes,
  requested_sheet : String?,
  source_label~ : String = "<memory>",
) -> Prepared raise ToolError {
  let wb = @mbtexcel.read(bytes) catch {
    e =>
      raise Failure(
        "解析 xlsx 失败：\{source_label}（\{@debug.to_string(e)}）",
      )
  }
  let sheet_names = wb.get_sheet_list()
  if sheet_names.length() == 0 {
    raise Failure("工作簿里没有工作表：\{source_label}")
  }
  let sheet_index = match requested_sheet {
    Some(name) =>
      match find_sheet_name(sheet_names, name) {
        Some(i) => i
        None =>
          raise Failure(
            "找不到工作表「\{name}」。可用工作表：\{sheet_names.join("、")}",
          )
      }
    None => {
      let active = wb.active_sheet_index()
      if active >= 0 && active < sheet_names.length() {
        active
      } else {
        0
      }
    }
  }
  let sheet_name = sheet_names[sheet_index]
  let selected_lower = lower_ascii(sheet_name)
  let ws = match wb.sheet(sheet_name) {
    Some(value) => value
    None => raise Failure("打开工作表失败：\{sheet_name}")
  }
  let warnings : Array[String] = []
  let unsupported : Array[String] = []
  let merged_cells = ws.merged_cells().length()
  let stored_cells = ws.stored_cell_count()

  // ---- defined names -------------------------------------------------------
  let parsed_names : Array[LoadedName] = []
  for dn in wb.get_defined_names() {
    let name = owned_trim(dn.name)
    let refers_to = owned_trim(dn.refers_to)
    let scope = owned_trim(dn.scope)
    let scope_lower = lower_ascii(scope)
    let name_lower = lower_ascii(name)
    if name_lower.has_prefix("_xlnm.") {
      parsed_names.push(LoadedName::{
        name,
        refers_to,
        rect: None,
        status: "跳过：Excel 内置名称",
      })
    } else if !(scope_lower == "" ||
      scope_lower == "workbook" ||
      scope_lower == selected_lower) {
      parsed_names.push(LoadedName::{
        name,
        refers_to,
        rect: None,
        status: "跳过：作用域为其它工作表（\{scope}）",
      })
    } else {
      let (rect, status) = parse_defined_name_rect(refers_to, selected_lower)
      parsed_names.push(LoadedName::{ name, refers_to, rect, status, })
    }
  }

  // ---- stored cells -------------------------------------------------------
  let cells : Array[CellInput] = []
  let rows = ws.rows()
  while rows.next() {
    let row_idx = match rows.row_index() {
      Some(r) => r
      None => continue
    }
    let columns = rows.columns() catch {
      e =>
        raise Failure(
          "读取工作表第 \{row_idx} 行失败：\{xlsx_error_msg(e)}",
        )
    }
    for ci in 0..<columns.length() {
      let col_idx = ci + 1
      let address = @cutoff.cell_name(col_idx - 1, row_idx - 1)
      let info = ws.get_cell_formula_info_rc(row_idx, col_idx) catch {
        e =>
          raise Failure(
            "读取 \{address} 的公式信息失败：\{xlsx_error_msg(e)}",
          )
      }
      let mut formula_loaded = false
      match info {
        Some(fi) => {
          let unsupported_kind = match fi.formula_type {
            Some(@xlsx.FormulaType::Array) => {
              if fi.formula.length() > 0 {
                let range = match fi.range_ref {
                  Some(r) => r
                  None => address
                }
                unsupported.push(
                  "单元格 \{address} 使用数组公式（范围 \{range}），Cutoff 不支持数组语义，已跳过该区域",
                )
              }
              true
            }
            Some(@xlsx.FormulaType::DataTable) => {
              if fi.formula.length() > 0 {
                let range = match fi.range_ref {
                  Some(r) => r
                  None => address
                }
                unsupported.push(
                  "单元格 \{address} 使用数据表公式（范围 \{range}），Cutoff 不支持，已跳过该区域",
                )
              }
              true
            }
            _ => false
          }
          if unsupported_kind {
            formula_loaded = true
          } else {
            match read_cell_formula(ws, row_idx, col_idx, fi, address) {
              Some(original_formula) => {
                let text = normalize_excel_formula(original_formula)
                let kind = if fi.shared_index is Some(_) {
                  "shared_formula"
                } else {
                  "formula"
                }
                cells.push(CellInput::{
                  col: col_idx - 1,
                  row: row_idx - 1,
                  kind,
                  original: original_formula,
                  text,
                  display: "",
                })
                formula_loaded = true
              }
              None =>
                if columns[ci].length() > 0 {
                  warnings.push(
                    "\{address} 有公式元数据但没有公式文本（可能是空共享公式），已按缓存值/跳过处理",
                  )
                }
            }
          }
        }
        None => ()
      }
      if !formula_loaded && columns[ci].length() > 0 {
        let raw = wb.get_cell_value_raw_rc(sheet_name, row_idx, col_idx) catch {
          e =>
            raise Failure(
              "读取 \{address} 的值失败：\{xlsx_error_msg(e)}",
            )
        }
        match raw {
          Some(@xlsx.CellValue::String(s)) =>
            if s.length() > 0 {
              match literal_string_to_cutoff(s) {
                Some(text) =>
                  cells.push(CellInput::{
                    col: col_idx - 1,
                    row: row_idx - 1,
                    kind: "literal",
                    original: s,
                    text,
                    display: cell_display(wb, sheet_name, row_idx, col_idx, s),
                  })
                None =>
                  warnings.push(
                    "\{address} 的文本字面量含双引号且看起来像数字/布尔/公式，无法无损表示，已跳过：\{s}",
                  )
              }
            }
          Some(@xlsx.CellValue::Numeric(d)) => {
            let text = d.to_string()
            if @cutoff.parse_num(text) is Some(_) {
              cells.push(CellInput::{
                col: col_idx - 1,
                row: row_idx - 1,
                kind: "literal",
                original: text,
                text,
                display: cell_display(wb, sheet_name, row_idx, col_idx, text),
              })
            } else {
              warnings.push(
                "\{address} 的数值无法表示为 Cutoff 文本（\{text}），已跳过",
              )
            }
          }
          Some(@xlsx.CellValue::Bool(b)) => {
            let text = if b { "TRUE" } else { "FALSE" }
            cells.push(CellInput::{
              col: col_idx - 1,
              row: row_idx - 1,
              kind: "literal",
              original: text,
              text,
              display: cell_display(wb, sheet_name, row_idx, col_idx, text),
            })
          }
          Some(@xlsx.CellValue::Error(err)) =>
            warnings.push(
              "\{address} 是字面错误值 \{err}，未作为公式/值载入（公式单元格会由 Cutoff 重算）",
            )
          None =>
            warnings.push(
              "\{address} 有显示值但无法读取原始值，已跳过",
            )
        }
      }
    }
  }

  // ---- dimensions: cells + names + formula references ----------------------
  let mut max_col = 0
  let mut max_row = 0
  let mut formula_count = 0
  let mut literal_count = 0
  for c in cells {
    if c.col > max_col {
      max_col = c.col
    }
    if c.row > max_row {
      max_row = c.row
    }
    if c.kind == "literal" {
      literal_count = literal_count + 1
    } else {
      formula_count = formula_count + 1
      let (fc, fr) = formula_max_ref(c.text)
      if fc > max_col {
        max_col = fc
      }
      if fr > max_row {
        max_row = fr
      }
    }
  }
  for n in parsed_names {
    match n.rect {
      Some(r) => {
        if r.2 > max_col {
          max_col = r.2
        }
        if r.3 > max_row {
          max_row = r.3
        }
      }
      None => ()
    }
  }
  let cols = max_col + 1
  let rows_n = max_row + 1
  if cols > 65535 ||
    rows_n > 65535 ||
    cols.to_double() * rows_n.to_double() > 262144.0 {
    raise Failure(
      "工作表「\{sheet_name}」需要的尺寸 \{cols}×\{rows_n} 超过 Cutoff 引擎上限（总格数 262144、单边 65535）",
    )
  }
  let sheet = @cutoff.new_sheet(cols, rows_n)

  // ---- install names, then cells ------------------------------------------
  let names : Array[LoadedName] = []
  for n in parsed_names {
    match n.rect {
      Some(r) => {
        let failure : @cutoff.NameError? = try {
          ignore(@cutoff.set_name(sheet, n.name, r.0, r.1, r.2, r.3))
          None
        } catch {
          e => Some(e)
        }
        match failure {
          Some(e) =>
            names.push(LoadedName::{
              name: n.name,
              refers_to: n.refers_to,
              rect: Some(r),
              status: "未载入：\{@cutoff.name_error_msg(e)}",
            })
          None =>
            names.push(LoadedName::{
              name: n.name,
              refers_to: n.refers_to,
              rect: Some(r),
              status: "已载入",
            })
        }
      }
      None =>
        names.push(LoadedName::{
          name: n.name,
          refers_to: n.refers_to,
          rect: None,
          status: n.status,
        })
    }
  }
  let pairs : Array[(Int32, Int32, String)] = []
  for c in cells {
    pairs.push((c.col, c.row, c.text))
  }
  ignore(@cutoff.load_cells(sheet, pairs))
  let info = LoadInfo::{
    sheet_names,
    sheet: sheet_name,
    used_default: requested_sheet is None,
    cols,
    rows: rows_n,
    stored_cells,
    merged_cells,
    cells,
    names,
    warnings,
    unsupported,
    formulas: formula_count,
    literals: literal_count,
  }
  Prepared::{ info, sheet, }
}
