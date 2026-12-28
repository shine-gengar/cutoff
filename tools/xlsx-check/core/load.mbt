// Reading an xlsx workbook with mbtexcel and turning it into Cutoff sheets.
//
// The published engine evaluates one sheet; this loader reads every worksheet
// once, lays them out side by side in one Cutoff sheet (`sheetmap.mbt`), and
// keeps each worksheet's local metadata so reports, CSVs, slices and traces can
// still speak in original `A1` / `Sheet2!A1` addresses. mbtexcel owns the file
// format and Cutoff owns recalculation; every normalization stays visible in
// the report.

///|
fn owned_trim(s : String) -> String {
  "\{s.trim()}"
}

///|
fn find_sheet_name(names : Array[String], requested : String) -> Int32? {
  sheet_lookup(names, requested)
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
/// Parses a workbook defined name that points at one A1 cell/rectangle on any
/// sheet of this workbook. Returns `(target sheet index, local rect, status)`.
fn parse_defined_name_target(
  refers_to : String,
  sheet_names : Array[String],
) -> (Int32?, (Int32, Int32, Int32, Int32)?, String) {
  let mut s = owned_trim(refers_to)
  if s.has_prefix("=") {
    s = owned_trim(s[1:].to_owned())
  }
  if s.contains("[") {
    return (None, None, "跳过：引用外部工作簿：\{refers_to}")
  }
  match s.find("!") {
    None => (None, None, "引用不是工作表的 A1 矩形：\{refers_to}")
    Some(bang) => {
      let sheet_part = owned_trim(s[:bang].to_owned())
      let cell_part = owned_trim(s[bang + 1:].to_owned())
      let target = unquote_sheet_name(sheet_part)
      match sheet_lookup(sheet_names, target) {
        None => (None, None, "引用了不存在的工作表：\{target}")
        Some(target_idx) => {
          let normalized = normalize_excel_formula("=\{cell_part}")
          let body = if normalized.has_prefix("=") {
            normalized[1:].to_owned()
          } else {
            normalized
          }
          match body.find(":") {
            None =>
              match @cutoff.parse_cell_name(body) {
                Some(p) =>
                  (Some(target_idx), Some((p.0, p.1, p.0, p.1)), "已载入")
                None =>
                  (
                    None,
                    None,
                    "不是单个单元格或矩形引用：\{refers_to}",
                  )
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
                  (Some(target_idx), Some((c1, r1, c2, r2)), "已载入")
                }
                _ =>
                  (
                    None,
                    None,
                    "不是单个单元格或矩形引用：\{refers_to}",
                  )
              }
            }
          }
        }
      }
    }
  }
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
/// Parses every workbook defined name once. `scope_sheet` records a
/// worksheet-scoped name; `target_sheet` + `rect` describe the referenced
/// rectangle in that sheet's local coordinates when it loaded cleanly.
fn parse_all_names(
  wb : @xlsx.Workbook,
  sheet_names : Array[String],
) -> Array[LoadedName] {
  let out : Array[LoadedName] = []
  for dn in wb.get_defined_names() {
    let name = owned_trim(dn.name)
    let refers_to = owned_trim(dn.refers_to)
    let scope = owned_trim(dn.scope)
    let scope_lower = lower_ascii(scope)
    let name_lower = lower_ascii(name)
    if name_lower.has_prefix("_xlnm.") {
      out.push(LoadedName::{
        name,
        refers_to,
        rect: None,
        status: "跳过：Excel 内置名称",
        scope_sheet: None,
        target_sheet: None,
      })
      continue
    }
    let scope_idx : Int32? = if scope_lower == "" || scope_lower == "workbook" {
      None
    } else {
      match sheet_lookup(sheet_names, scope) {
        Some(i) => Some(i)
        None => {
          out.push(LoadedName::{
            name,
            refers_to,
            rect: None,
            status: "跳过：作用域为其它工作表（\{scope}）",
            scope_sheet: None,
            target_sheet: None,
          })
          continue
        }
      }
    }
    let (target_sheet, rect, base_status) = parse_defined_name_target(
      refers_to, sheet_names,
    )
    let status = if base_status == "已载入" {
      let name_err : @cutoff.NameError? = try {
        ignore(@cutoff.check_name(name))
        None
      } catch {
        e => Some(e)
      }
      match name_err {
        Some(e) => "未载入：\{@cutoff.name_error_msg(e)}"
        None => "已载入"
      }
    } else {
      base_status
    }
    out.push(LoadedName::{
      name,
      refers_to,
      rect,
      status,
      scope_sheet: scope_idx,
      target_sheet,
    })
  }
  out
}

///|
fn names_for_block(
  all_names : Array[LoadedName],
  block_idx : Int32,
  sheet_names : Array[String],
) -> Array[LoadedName] {
  let out : Array[LoadedName] = []
  for nm in all_names {
    match nm.scope_sheet {
      Some(s) =>
        if s != block_idx {
          out.push(LoadedName::{
            name: nm.name,
            refers_to: nm.refers_to,
            rect: None,
            status: "跳过：作用域为其它工作表（\{sheet_names[s]}）",
            scope_sheet: nm.scope_sheet,
            target_sheet: nm.target_sheet,
          })
        } else {
          out.push(nm)
        }
      None => out.push(nm)
    }
  }
  out
}

///|
/// Reads one worksheet's stored cells, formulas and literals in row-major order.
fn read_sheet_cells(
  wb : @xlsx.Workbook,
  ws : @xlsx.Worksheet,
  sheet_name : String,
  warnings : Array[String],
  unsupported : Array[String],
) -> (Array[CellInput], Int32, Int32) raise ToolError {
  let cells : Array[CellInput] = []
  let merged_cells = ws.merged_cells().length()
  let stored_cells = ws.stored_cell_count()
  let rows = ws.rows()
  while rows.next() {
    let row_idx = match rows.row_index() {
      Some(r) => r
      None => continue
    }
    let columns = rows.columns() catch {
      e =>
        raise Failure(
          "读取工作表「\{sheet_name}」第 \{row_idx} 行失败：\{xlsx_error_msg(e)}",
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
                  text: normalize_excel_formula(original_formula),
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
  (cells, stored_cells, merged_cells)
}

///|
/// Parses workbook bytes from memory and builds the flattened multi-sheet
/// Cutoff sheet plus the selected worksheet's metadata. Formula text keeps its
/// original spelling on `CellInput.original` and its local Cutoff spelling on
/// `CellInput.text`; the flattened formula installed into Cutoff lives in the
/// parallel install list built here.
fn load_workbook_bytes(
  bytes : Bytes,
  requested_sheet : String?,
  source_label~ : String = "<memory>",
) -> Prepared raise ToolError {
  reject_oversized_input(bytes)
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
  let n = sheet_names.length()
  let selected = match requested_sheet {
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
      if active >= 0 && active < n {
        active
      } else {
        0
      }
    }
  }
  let all_names = parse_all_names(wb, sheet_names)
  let cells_by_sheet : Array[Array[CellInput]] = []
  let warnings_by_sheet : Array[Array[String]] = []
  let unsupported_by_sheet : Array[Array[String]] = []
  let stored_by_sheet : Array[Int32] = []
  let merged_by_sheet : Array[Int32] = []
  let max_cols : Array[Int32] = Array::make(n, 0)
  let max_rows : Array[Int32] = Array::make(n, 0)
  let mut total_stored = 0
  for si in 0..<n {
    let sheet_name = sheet_names[si]
    let ws = match wb.sheet(sheet_name) {
      Some(value) => value
      None => raise Failure("打开工作表失败：\{sheet_name}")
    }
    // Stored cell records are bounded by the same 262144-cell ceiling as the
    // merged Cutoff sheet; rejecting the count before iterating keeps a huge
    // (or zip-bombed) workbook from materialising cells that can never fit.
    total_stored = total_stored + ws.stored_cell_count()
    if total_stored > 262144 {
      raise Failure(
        "工作簿存储的单元格超过 Cutoff 引擎上限（262144），在读取公式前已停止：\{source_label}",
      )
    }
    let warnings : Array[String] = []
    let unsupported : Array[String] = []
    let (cells, stored, merged) = read_sheet_cells(
      wb, ws, sheet_name, warnings, unsupported,
    )
    for c in cells {
      if c.col > max_cols[si] {
        max_cols[si] = c.col
      }
      if c.row > max_rows[si] {
        max_rows[si] = c.row
      }
    }
    cells_by_sheet.push(cells)
    warnings_by_sheet.push(warnings)
    unsupported_by_sheet.push(unsupported)
    stored_by_sheet.push(stored)
    merged_by_sheet.push(merged)
  }
  // Defined name rectangles also extend their target sheet.
  for nm in all_names {
    match (nm.target_sheet, nm.rect) {
      (Some(t), Some(r)) => {
        if r.2 > max_cols[t] {
          max_cols[t] = r.2
        }
        if r.3 > max_rows[t] {
          max_rows[t] = r.3
        }
      }
      _ => ()
    }
  }
  // Scan every formula once (in local coordinates) to grow the referenced
  // sheets' bounds, including cells reached through `Sheet2!C10`.
  for si in 0..<n {
    for c in cells_by_sheet[si] {
      if c.kind != "literal" && c.original.length() > 0 {
        scan_formula_bounds(
          c.original,
          si,
          sheet_names,
          all_names,
          max_cols,
          max_rows,
        )
      }
    }
  }
  let local_cols : Array[Int32] = Array::make(n, 1)
  let local_rows : Array[Int32] = Array::make(n, 1)
  for si in 0..<n {
    let cols_i = max_cols[si] + 1
    let rows_i = max_rows[si] + 1
    if cols_i > 65535 || rows_i > 65535 {
      raise Failure(
        "工作表「\{sheet_names[si]}」需要的尺寸 \{cols_i}×\{rows_i} 超过 Cutoff 引擎上限（单边 65535）",
      )
    }
    local_cols[si] = cols_i
    local_rows[si] = rows_i
  }
  let col_bases : Array[Int32] = Array::make(n, 0)
  let mut total_cols = 0
  let mut flat_rows = 1
  for si in 0..<n {
    col_bases[si] = total_cols
    total_cols = total_cols + local_cols[si]
    if si + 1 < n {
      // One blank column between sheets; no reference can accidentally cross
      // from one sheet's block into a neighbour and look like a real cell.
      total_cols = total_cols + 1
    }
    if local_rows[si] > flat_rows {
      flat_rows = local_rows[si]
    }
  }
  if total_cols > 65535 ||
    flat_rows > 65535 ||
    total_cols.to_double() * flat_rows.to_double() > 262144.0 {
    raise Failure(
      "工作簿 \{n} 个工作表合并后需要 \{total_cols}×\{flat_rows}（共 \{total_cols * flat_rows} 格），超过 Cutoff 引擎上限（总格数 262144、单边 65535）；请先用 --sheet 分表检查",
    )
  }
  let flat_sheet = @cutoff.new_sheet(total_cols, flat_rows)
  let blocks : Array[SheetBlock] = []
  let pairs : Array[(Int32, Int32, String)] = []
  for si in 0..<n {
    let cols_i = local_cols[si]
    let new_cells : Array[CellInput] = []
    let local_texts : Map[Int32, String] = Map([])
    let mut formula_count = 0
    let mut literal_count = 0
    for c in cells_by_sheet[si] {
      let local_text = c.text
      let flat_text = if c.kind == "literal" {
        local_text
      } else {
        flatten_formula(c.original, si, sheet_names, col_bases, all_names)
      }
      new_cells.push(CellInput::{
        col: c.col,
        row: c.row,
        kind: c.kind,
        original: c.original,
        text: local_text,
        display: c.display,
      })
      local_texts[c.row * cols_i + c.col] = local_text
      pairs.push((c.col + col_bases[si], c.row, flat_text))
      if c.kind == "literal" {
        literal_count = literal_count + 1
      } else {
        formula_count = formula_count + 1
      }
    }
    let info = LoadInfo::{
      sheet_names,
      sheet: sheet_names[si],
      used_default: requested_sheet is None && si == selected,
      cols: cols_i,
      rows: local_rows[si],
      stored_cells: stored_by_sheet[si],
      merged_cells: merged_by_sheet[si],
      cells: new_cells,
      names: names_for_block(all_names, si, sheet_names),
      warnings: warnings_by_sheet[si],
      unsupported: unsupported_by_sheet[si],
      formulas: formula_count,
      literals: literal_count,
    }
    blocks.push(SheetBlock::{ info, col_base: col_bases[si], local_texts, })
  }
  ignore(@cutoff.load_cells(flat_sheet, pairs))
  let _ = flat_rows
  Prepared::{
    sheet: flat_sheet,
    blocks,
    selected,
    flat_cols: total_cols,
    all_names,
  }
}
