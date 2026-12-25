///|
/// A user-facing tool failure (bad arguments, unreadable workbook, I/O error).
/// Usage/IO failures exit 2; template health issues exit 1 unless `--soft`.
suberror ToolError {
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
  input : String
  sheet : String?
  edits : Array[Edit]
  slices : Array[(Int32, Int32)]
  want_trace : Bool
  out_dir : String?
  soft : Bool
  help : Bool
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
/// One defined name considered while loading the workbook.
priv struct LoadedName {
  name : String
  refers_to : String
  rect : (Int32, Int32, Int32, Int32)?
  status : String
}

///|
/// Everything the xlsx reader produced for the chosen worksheet.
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
/// A worksheet plus the Cutoff sheet built from it.
priv struct Prepared {
  info : LoadInfo
  sheet : @cutoff.Sheet
}

///|
/// One lint finding after the Excel-aware fill-pattern correction.
priv struct LintRow {
  col : Int32
  row : Int32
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
