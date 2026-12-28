///|
/// A user-facing tool failure (bad arguments, unreadable workbook, I/O error).
/// Usage/IO failures exit 2; template health issues exit 1 unless `--soft`.
pub(all) suberror ToolError {
  Failure(String)
}

///|
/// One `--edit CELL=TEXT`. `raw` is what the user typed; `text` is the Cutoff
/// cell text after Excel-dialect normalization.
priv struct Edit {
  col : Int32
  row : Int32
  raw : String
  text : String
}

///|
/// Parsed command line.
priv struct Options {
  edits : Array[Edit]
  slices : Array[(Int32, Int32)]
  want_trace : Bool
  out_dir : String?
  soft : Bool
}

///|
/// One non-empty cell read from the worksheet, before it is installed into
/// Cutoff. `original` keeps the workbook spelling; `text` is the normalized
/// text handed to Cutoff.
priv struct CellInput {
  col : Int32
  row : Int32
  kind : String
  original : String
  text : String
  display : String
}

///|
/// One defined name considered while loading the workbook. `scope_sheet` is
/// `None` for workbook-level names and `Some(index)` for sheet-scoped names;
/// `target_sheet` and `rect` describe the named rectangle in that sheet's local
/// coordinates (both `None` when the reference could not be loaded).
priv struct LoadedName {
  name : String
  refers_to : String
  rect : (Int32, Int32, Int32, Int32)?
  status : String
  scope_sheet : Int32?
  target_sheet : Int32?
}

///|
/// Everything the xlsx reader produced for one worksheet.
priv struct LoadInfo {
  sheet_names : Array[String]
  sheet : String
  used_default : Bool
  cols : Int32
  rows : Int32
  stored_cells : Int32
  merged_cells : Int32
  cells : Array[CellInput]
  names : Array[LoadedName]
  warnings : Array[String]
  unsupported : Array[String]
  formulas : Int32
  literals : Int32
}

///|
/// One worksheet's metadata plus its column offset in the flattened Cutoff
/// sheet. All worksheets share row 0 and are placed left to right with one
/// blank column between neighbours, so a local cell (c, r) lives at
/// (col_base + c, r) and cross-sheet references only change the column.
priv struct SheetBlock {
  info : LoadInfo
  col_base : Int32
  local_texts : Map[Int32, String]
}

///|
/// The whole workbook flattened into one Cutoff sheet plus the selected
/// worksheet's metadata (the single-sheet report keeps using `info`/`sheet`).
priv struct Prepared {
  sheet : @cutoff.Sheet
  blocks : Array[SheetBlock]
  selected : Int32
  flat_cols : Int32
  all_names : Array[LoadedName]
}

///|
/// One lint finding after the Excel-aware fill-pattern correction.
priv struct LintRow {
  col : Int32
  row : Int32
  rule : String
  msg : String
}

///|
/// One cell whose computed value is an error (including parse and cycle errors).
priv struct IssueError {
  col : Int32
  row : Int32
  value : String
  kind : String
  formula : String
  source : String
  detail : String
}

///|
/// One worksheet cell with its final template value, for `cells.csv` and the
/// Markdown value tables.
priv struct CellResult {
  col : Int32
  row : Int32
  kind : String
  original : String
  text : String
  value : String
  error_kind : String
  error_source : String
  display : String
}

///|
/// One dependency slice export.
priv struct SliceResult {
  col : Int32
  row : Int32
  count : Int32
  csv : String
}

///|
/// The trace of one sweep (the post-edit sweep, or the full recompute when
/// `--trace` is passed without `--edit`).
priv struct TraceInfo {
  rows : Int32
  truncated : Bool
  csv : String
}

///|
/// The incremental sweep produced by `--edit`.
priv struct EditResult {
  count : Int32
  visited : Int32
  recomputed : Int32
  skipped : Int32
  changed : Int32
  cycles : Int32
  parse_msg : String
  trace : TraceInfo
}

///|
/// Everything the Markdown report and CSV/JSON writers need.
priv struct Analysis {
  file : String
  load : LoadInfo
  full : @cutoff.RecalcReport
  lint : Array[LintRow]
  errors : Array[IssueError]
  parse_errors : Int32
  cells : Array[CellResult]
  slices : Array[SliceResult]
  edit : EditResult?
  full_trace : TraceInfo?
  cutoff_version : String
}
