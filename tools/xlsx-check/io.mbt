// CLI-side file-system helpers. Kept in the executable package so the core
// package (and its browser bundle) never imports Node built-ins.

///|
fn slash_path(s : String) -> String {
  let sb = StringBuilder(capacity=s.length())
  for c in s {
    sb.write_char(if c == '\\' { '/' } else { c })
  }
  sb.to_string()
}

///|
/// The directories that must exist for `dir`, in creation order. Pure path
/// arithmetic: backslashes are normalized to `/`, a Windows drive component
/// such as `D:` is kept as a prefix but not emitted as a directory to create,
/// and Unix absolute paths keep their leading `/`.
fn out_path_steps(dir : String) -> Array[String] {
  let norm = slash_path(dir)
  let parts : Array[String] = norm.split("/").collect().map(p => p.to_owned())
  let steps : Array[String] = []
  let mut built = if norm.has_prefix("/") { "/" } else { "" }
  for part in parts {
    if part.length() == 0 || part == "." {
      continue
    }
    if built.length() == 0 {
      built = part
    } else if built == "/" {
      built = built + part
    } else {
      built = built + "/" + part
    }
    if !built.has_suffix(":") {
      steps.push(built)
    }
  }
  steps
}

///|
fn mkdir_p_checked(dir : String) -> String? {
  if dir.length() == 0 {
    return Some("--out 目录不能为空")
  }
  for built in out_path_steps(dir) {
    if !@xfs.path_exists(built) {
      @xfs.create_dir(built) catch {
        e =>
          return Some(
            "创建输出目录失败：\{built}（\{@debug.to_string(e)}）",
          )
      }
    } else {
      let is_dir = @xfs.is_dir(built) catch { _ => false }
      if !is_dir {
        return Some("输出路径已存在但不是目录：\{built}")
      }
    }
  }
  None
}

///|
fn write_text_file_checked(path : String, content : String) -> String? {
  @xfs.write_string_to_file(path, content) catch {
    e => return Some("写入文件失败：\{path}（\{@debug.to_string(e)}）")
  }
  None
}

///|
/// Output files are written under `--out`; core generates fixed names plus
/// `slice_<CELL>.csv`, but keep the writer honest about path separators and
/// Windows drive/ADS colons so a future name cannot escape the directory.
fn safe_output_name(name : String) -> Bool {
  if name.length() == 0 || name == "." || name == ".." {
    return false
  }
  for c in name {
    if c == '/' || c == '\\' || c == ':' || c == '\u{0}' {
      return false
    }
  }
  true
}

///|
fn write_result_files(
  out_dir : String,
  files : Array[(String, String)],
) -> String? {
  let out = slash_path(out_dir)
  match mkdir_p_checked(out) {
    Some(err) => return Some(err)
    None => ()
  }
  for item in files {
    let (name, content) = item
    if !safe_output_name(name) {
      return Some("拒绝写出不安全的文件名：\{name}")
    }
    match write_text_file_checked(out + "/" + name, content) {
      Some(err) => return Some(err)
      None => ()
    }
  }
  None
}
