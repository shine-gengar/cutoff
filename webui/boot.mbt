// Event wiring, URL query handling, and the exported page boot sequence.
// Split out of main.mbt with package-level visibility unchanged.

///|
fn wire_events() -> Unit {
  // Delegated on the document, not on #app: Focusout/keys can originate outside
  // the container, and clicks on the toast or footer still need to be ignored
  // gracefully rather than missed.
  let root = doc()
  add_listener(root, "click", on_click)
  add_listener(root, "dblclick", on_dblclick)
  add_listener(root, "keydown", on_keydown)
  add_listener(root, "focusout", on_focusout)
  // A drag across cells selects the rectangle between the two corners; the mouseup
  // is on the document because the pointer often leaves the table before it.
  add_listener(root, "mousedown", on_mousedown)
  add_listener(root, "mouseover", on_mouseover)
  add_listener(root, "mouseup", on_mouseup)
  // Paste is a document-level event like the rest: the clipboard block lands at
  // the selection, and the table itself is not focusable.
  add_listener(root, "paste", on_paste)
  let bar = by_id("hscroll")
  add_listener(bar, "scroll", on_hscroll)
  let file = by_id("csv-file")
  add_listener(file, "change", on_file_change)
  on_window("resize", on_resize)
}

// ---------------------------------------------------------------- query string

///|
fn query_value(query : String, key : String) -> String? {
  let n = query.length()
  let mut i = if n > 0 && ch_at(query, 0) == '?' { 1 } else { 0 }
  while i < n {
    let start = i
    while i < n && ch_at(query, i) != '&' {
      i = i + 1
    }
    let pair = query[start:i].to_owned()
    let eq = index_of(pair, '=')
    if eq >= 0 {
      let name = pair[0:eq.to_int()].to_owned()
      if name == key {
        return Some(decode_uri(pair[eq.to_int() + 1:].to_owned()))
      }
    }
    i = i + 1
  }
  None
}

///|
fn apply_edit_query(spec : String) -> Unit {
  let eq = index_of(spec, '=')
  if eq <= 0 {
    return
  }
  let name = spec[0:eq.to_int()].to_owned()
  let text = spec[eq.to_int() + 1:].to_owned()
  match @engine.parse_cell_name(name) {
    None => ()
    Some(pos) => {
      select_cell(pos.0, pos.1)
      let input = qs("#formula-input")
      if !absent(input) {
        set_value(input, text)
      }
      set_cell_ui(pos.0, pos.1, text)
    }
  }
}

// ---------------------------------------------------------------- boot

///|
/// Entry point imported by index.html: builds the shell once, wires delegated
/// events, then loads a scenario (or the saved workbook).
#export_name("boot")
pub fn boot() -> Unit {
  let t0 = now_ms()
  let root = by_id("app")
  if absent(root) {
    return
  }
  set_html(root, shell_html(@engine.version()))
  wire_events()
  let query = search()
  match query_value(query, "demo") {
    Some(name) =>
      // Let the shell paint before a 100k-cell sheet is built.
      on_timer(
        fn() {
          load_demo(name)
          match query_value(search(), "edit") {
            Some(spec) => apply_edit_query(spec)
            None => ()
          }
          finish_boot(t0)
        },
        0.0,
      )
    None =>
      if try_restore() {
        match query_value(query, "edit") {
          Some(spec) => apply_edit_query(spec)
          None => ()
        }
        finish_boot(t0)
      } else {
        // A first visit lands on the scenario that shows what the engine is for —
        // an edit whose propagation stops at B1 (recompute 2, skip 10) — rather
        // than on a table that looks like any other invoice. Returning visitors
        // still get their own workbook back.
        load_demo("chain")
        apply_edit_query("A1=42")
        finish_boot(t0)
      }
  }
}

///|
/// Stops the first-paint clock and rewrites the heading once, so the number in it
/// is measured rather than estimated.
fn finish_boot(t0 : Double) -> Unit {
  let a = app()
  a.boot_ms = now_ms() - t0
  render_status(a)
}

///|
fn is_demo(name : String) -> Bool {
  name == "invoice" || name == "chain" || name == "grid"
}

///|
/// The scenario buttons are static markup; the active one has to follow whatever
/// was loaded last, including a `?demo=` deep link.
fn sync_demo_buttons(name : String) -> Unit {
  for key in ["invoice", "chain", "grid"] {
    let btn = qs("[data-demo=\"{key}\"]")
    if !absent(btn) {
      toggle_class(btn, "active", key == name)
      set_attr(btn, "aria-pressed", if key == name { "true" } else { "false" })
    }
  }
}
