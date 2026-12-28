///|
test "parse_options collects raw specs and rejects unknown options" {
  let args : Array[String] = [
    "template.xlsx", "--sheet=Sheet2", "--edit", "B1==$A$1*2", "--slice", "$D$1",
    "--trace", "--soft", "--out", "out-dir", "--lint-mode=pair", "--ignore=fill-break,name-unused",
  ]
  let opts = parse_options(args[:])
  assert_eq(opts.input, "template.xlsx")
  assert_eq(opts.sheet, Some("Sheet2"))
  assert_false(opts.all_sheets)
  let all_args : Array[String] = ["template.xlsx", "--all-sheets"]
  let all_opts = parse_options(all_args[:])
  assert_true(all_opts.all_sheets)
  assert_eq(opts.edits.length(), 1)
  assert_eq(opts.edits[0], "B1==$A$1*2")
  assert_eq(opts.slices.length(), 1)
  assert_eq(opts.slices[0], "$D$1")
  assert_true(opts.want_trace)
  assert_true(opts.soft)
  assert_eq(opts.out_dir, Some("out-dir"))
  assert_eq(opts.lint_mode, "pair")
  assert_eq(opts.ignored_rules, ["fill-break", "name-unused"])
  let failed = try {
    let bad_args : Array[String] = ["template.xlsx", "--nope"]
    ignore(parse_options(bad_args[:]))
    false
  } catch {
    @core.ToolError::Failure(_) => true
  }
  assert_true(failed)
}

///|
test "Windows-style output paths normalize and write reports" {
  assert_eq(slash_path("a\\b\\c"), "a/b/c")
  assert_eq(out_path_steps("D:\\work\\out"), ["D:/work", "D:/work/out"])
  assert_eq(out_path_steps("out\\nested"), ["out", "out/nested"])
  assert_eq(out_path_steps("/tmp/xlsx-out"), ["/tmp", "/tmp/xlsx-out"])
  assert_true(safe_output_name("report.md"))
  assert_false(safe_output_name("../escape.txt"))
  assert_false(safe_output_name("sub/report.md"))
  assert_false(safe_output_name("C:report.md"))
  let fixture = if @xfs.path_exists("fixtures/sample.xlsx") {
    "fixtures/sample.xlsx"
  } else {
    "tools/xlsx-check/fixtures/sample.xlsx"
  }
  let bytes = @xfs.read_file(fixture)
  let opts = @core.CheckOptions::default().with_out()
  let result = @core.check_bytes(bytes, "fixtures/sample.xlsx", opts)
  assert_false(result.report.contains("已指定 `--soft`"))
  let soft_result = @core.check_bytes(
    bytes,
    "fixtures/sample.xlsx",
    @core.CheckOptions::default().with_soft(),
  )
  assert_true(
    soft_result.report.contains("（已指定 `--soft`，仍以 0 退出）"),
  )
  let out = "_build\\xlsx-check-test-out\\nested"
  match write_result_files(out, result.files) {
    Some(err) => fail(err)
    None => ()
  }
  assert_true(@xfs.path_exists("_build/xlsx-check-test-out/nested/report.md"))
  assert_true(
    @xfs.path_exists("_build/xlsx-check-test-out/nested/summary.json"),
  )
  assert_true(
    @xfs.read_file_to_string("_build/xlsx-check-test-out/nested/summary.json").contains(
      "\"status\": \"fail\"",
    ),
  )
}
