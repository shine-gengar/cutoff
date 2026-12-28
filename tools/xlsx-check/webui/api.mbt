// Browser entry point for the xlsx template checker.
//
// The page reads a dragged/dropped .xlsx as base64 and hands it to this
// function; the MoonBit core parses it with mbtexcel, recomputes with Cutoff
// and returns the Markdown report plus reviewable CSV/JSON artifacts as a
// JSON envelope. No upload, no server, no Node built-ins.

///|
fn json_quote(s : String) -> String {
  let sb = StringBuilder(capacity=s.length() + 8)
  json_quote_into(sb, s)
  sb.to_string()
}

///|
fn json_quote_into(sb : StringBuilder, s : String) -> Unit {
  sb.write_char('"')
  for i in 0..<s.length() {
    let c = s.get_char(i).unwrap_or(' ')
    if c == '"' {
      sb.write_string("\\\"")
    } else if c == '\\' {
      sb.write_string("\\\\")
    } else if c == '\n' {
      sb.write_string("\\n")
    } else if c == '\r' {
      sb.write_string("\\r")
    } else if c == '\t' {
      sb.write_string("\\t")
    } else if c < '\u{20}' {
      sb.write_char(' ')
    } else {
      sb.write_char(c)
    }
  }
  sb.write_char('"')
}

///|
fn error_json(message : String) -> String {
  "{\"ok\":false,\"error\":" + json_quote(message) + "}"
}

///|
/// The browser page sends one spec; the Node CLI joins repeated `--edit` /
/// `--slice` flags with U+001F. Both arrive here as one string.
fn split_specs(text : String) -> Array[String] {
  let out : Array[String] = []
  if text.length() == 0 {
    return out
  }
  for part in text.split("\u{1F}") {
    let item = "\{part}"
    if item.length() > 0 {
      out.push(item)
    }
  }
  out
}

///|
fn xlsx_check_impl(
  data_b64 : String,
  file_name : String,
  sheet : String,
  edit : String,
  slice : String,
  want_trace : Bool,
  all_sheets : Bool,
  soft : Bool,
  ignored_rules : Array[String],
  lint_mode : String,
) -> String {
  let bytes = @base64.decode(data_b64[:]) catch {
    _ => return error_json("无法解码文件内容（base64 无效）")
  }
  let edits = split_specs(edit)
  let slices = split_specs(slice)
  let mut opts = @core.CheckOptions::default()
    .with_edits(edits)
    .with_slices(slices)
  if sheet.length() > 0 {
    opts = opts.with_sheet(sheet)
  }
  if all_sheets {
    opts = opts.with_all_sheets()
  }
  if want_trace {
    opts = opts.with_trace()
  }
  if soft {
    opts = opts.with_soft()
  }
  let lint = @core.LintOptions::default()
    .with_mode(lint_mode)
    .with_ignore(ignored_rules)
  let result = @core.check_bytes_with_lint(bytes, file_name, opts, lint) catch {
    @core.Failure(msg) => return error_json(msg)
  }
  let sb = StringBuilder(
    capacity=result.report.length() +
      result.summary.length() +
      result.cells_csv.length() +
      512,
  )
  sb.write_string("{\"ok\":true,\"file\":")
  json_quote_into(sb, file_name)
  sb.write_string(",\"report\":")
  json_quote_into(sb, result.report)
  sb.write_string(",\"summary\":")
  json_quote_into(sb, result.summary)
  sb.write_string(",\"cells_csv\":")
  json_quote_into(sb, result.cells_csv)
  sb.write_string(",\"lint_csv\":")
  json_quote_into(sb, result.lint_csv)
  sb.write_string(",\"errors_csv\":")
  json_quote_into(sb, result.errors_csv)
  sb.write_string(",\"trace_csv\":")
  json_quote_into(sb, result.trace_csv)
  sb.write_string(",\"slices\":[")
  for i in 0..<result.slices.length() {
    if i > 0 {
      sb.write_char(',')
    }
    let (cell, csv) = result.slices[i]
    sb.write_string("{\"cell\":")
    json_quote_into(sb, cell)
    sb.write_string(",\"csv\":")
    json_quote_into(sb, csv)
    sb.write_char('}')
  }
  sb.write_string("]}")
  sb.to_string()
}

///|
/// Original bridge signature: default block-mode lint, no ignored rules.
#export_name("xlsx_check")
pub fn xlsx_check(
  data_b64 : String,
  file_name : String,
  sheet : String,
  edit : String,
  slice : String,
  want_trace : Bool,
  all_sheets : Bool,
  soft : Bool,
) -> String {
  xlsx_check_impl(
    data_b64,
    file_name,
    sheet,
    edit,
    slice,
    want_trace,
    all_sheets,
    soft,
    [],
    "block",
  )
}

///|
/// Extended bridge used by the Node CLI: `ignore_spec` is U+001F separated.
#export_name("xlsx_check_with_lint")
pub fn xlsx_check_with_lint(
  data_b64 : String,
  file_name : String,
  sheet : String,
  edit : String,
  slice : String,
  want_trace : Bool,
  all_sheets : Bool,
  soft : Bool,
  ignore_spec : String,
  lint_mode : String,
) -> String {
  let ignored = split_specs(ignore_spec)
  let mode = if lint_mode.length() == 0 { "block" } else { lint_mode }
  xlsx_check_impl(
    data_b64, file_name, sheet, edit, slice, want_trace, all_sheets, soft, ignored,
    mode,
  )
}
