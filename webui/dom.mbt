// Browser bindings.
//
// This is the only place in the project that contains JavaScript, and every entry
// is a single expression: everything above it — state, rendering, event routing,
// CSV, persistence — is MoonBit. The bindings avoid Option in their signatures:
// an FFI call returns an opaque value that may be JS null, and callers check it
// with `absent`, which keeps the representation obvious.

///|
#external
pub type Elem

///|
#external
pub type Event

///|
extern "js" fn by_id(id : String) -> Elem =
  #| (id) => document.getElementById(id)

///|
extern "js" fn doc() -> Elem =
  #| () => document

///|
extern "js" fn qs(sel : String) -> Elem =
  #| (sel) => document.querySelector(sel)

///|
extern "js" fn absent(el : Elem) -> Bool =
  #| (el) => el === null || el === undefined

///|
extern "js" fn set_html(el : Elem, html : String) -> Unit =
  #| (el, html) => { el.innerHTML = html; }

///|
/// Every `<td>` under `el`, in document order. Used once per structural rebuild,
/// so an incremental render can write into existing nodes instead of replacing
/// the table.
extern "js" fn qsa(el : Elem, sel : String) -> FixedArray[Elem] =
  #| (el, sel) => Array.from(el.querySelectorAll(sel))

///|
extern "js" fn set_text(el : Elem, t : String) -> Unit =
  #| (el, t) => { el.textContent = t; }

///|
extern "js" fn get_attr(el : Elem, name : String) -> String =
  #| (el, name) => { const v = el.getAttribute(name); return v === null ? "" : String(v); }

///|
extern "js" fn closest(el : Elem, sel : String) -> Elem =
  #| (el, sel) => el.closest(sel)

///|
extern "js" fn add_listener(
  target : Elem,
  event : String,
  cb : (Event) -> Unit,
) -> Unit =
  #| (target, event, cb) => { target.addEventListener(event, cb); }

///|
extern "js" fn on_window(event : String, cb : (Event) -> Unit) -> Unit =
  #| (event, cb) => { window.addEventListener(event, cb); }

///|
extern "js" fn on_timer(cb : () -> Unit, ms : Double) -> Unit =
  #| (cb, ms) => { setTimeout(cb, ms); }

///|
extern "js" fn ev_target(ev : Event) -> Elem =
  #| (ev) => (ev.target && ev.target.nodeType === 1 ? ev.target : null)

///|
extern "js" fn ev_key(ev : Event) -> String =
  #| (ev) => (ev.key === undefined ? "" : ev.key)

///|
extern "js" fn ev_ctrl(ev : Event) -> Bool =
  #| (ev) => Boolean(ev.ctrlKey || ev.metaKey)

///|
extern "js" fn ev_shift(ev : Event) -> Bool =
  #| (ev) => Boolean(ev.shiftKey)

///|
extern "js" fn prevent_default(ev : Event) -> Unit =
  #| (ev) => { ev.preventDefault(); }

///|
extern "js" fn el_value(el : Elem) -> String =
  #| (el) => (el.value === undefined ? "" : String(el.value))

///|
extern "js" fn set_value(el : Elem, v : String) -> Unit =
  #| (el, v) => { el.value = v; }

///|
extern "js" fn focus_end(el : Elem) -> Unit =
  #| (el) => { el.focus(); const n = el.value.length; el.setSelectionRange(n, n); }

///|
extern "js" fn blur_el(el : Elem) -> Unit =
  #| (el) => { el.blur(); }

///|
extern "js" fn click_el(el : Elem) -> Unit =
  #| (el) => { el.click(); }

///|
/// Runs `cb` before the browser's next paint. Used to sample how many frames a
/// scroll actually produces; a `setTimeout` loop would measure the timer, not the
/// paint.
extern "js" fn on_frame(cb : () -> Unit) -> Unit =
  #| (cb) => { requestAnimationFrame(() => cb()); }

///|
/// Writes text to the system clipboard. The async clipboard API needs a secure
/// context (localhost and https qualify) and can refuse; the textarea fallback is
/// what `document.execCommand("copy")` still offers when it does.
extern "js" fn write_clipboard(text : String) -> Bool =
  #| (text) => {
  #|   if (navigator.clipboard && navigator.clipboard.writeText) {
  #|     navigator.clipboard.writeText(text).catch(() => {});
  #|     return true;
  #|   }
  #|   const el = document.createElement("textarea");
  #|   el.value = text;
  #|   el.setAttribute("readonly", "");
  #|   el.style.position = "fixed";
  #|   el.style.opacity = "0";
  #|   document.body.appendChild(el);
  #|   el.select();
  #|   let ok = false;
  #|   try { ok = document.execCommand("copy"); } catch (e) { ok = false; }
  #|   el.remove();
  #|   return ok;
  #| }

///|
extern "js" fn add_class(el : Elem, c : String) -> Unit =
  #| (el, c) => { el.classList.add(c); }

///|
extern "js" fn toggle_class(el : Elem, c : String, on : Bool) -> Unit =
  #| (el, c, on) => { el.classList.toggle(c, on); }

///|
extern "js" fn client_width(el : Elem) -> Double =
  #| (el) => el.clientWidth

///|
extern "js" fn scroll_left(el : Elem) -> Double =
  #| (el) => el.scrollLeft

///|
extern "js" fn set_scroll_left(el : Elem, v : Double) -> Unit =
  #| (el, v) => { el.scrollLeft = v; }

///|
extern "js" fn set_width(el : Elem, px : Double) -> Unit =
  #| (el, px) => { el.style.width = px + "px"; }

///|
extern "js" fn now_ms() -> Double =
  #| () => performance.now()

///|
extern "js" fn store_get(key : String) -> String =
  #| (key) => { try { const v = localStorage.getItem(key); return v === null ? "" : String(v); } catch (e) { return ""; } }

///|
extern "js" fn store_set(key : String, value : String) -> Bool =
  #| (key, value) => { try { localStorage.setItem(key, value); return true; } catch (e) { return false; } }

///|
extern "js" fn store_remove(key : String) -> Unit =
  #| (key) => { try { localStorage.removeItem(key); } catch (e) {} }

///|
extern "js" fn download_text(
  name : String,
  mime : String,
  text : String,
) -> Unit =
  #| (name, mime, text) => { const a = document.createElement("a"); a.href = "data:" + mime + "," + encodeURIComponent(text); a.download = name; document.body.appendChild(a); a.click(); a.remove(); }

///|
extern "js" fn read_text_file(input : Elem, cb : (String) -> Unit) -> Unit =
  #| (input, cb) => { const f = input.files && input.files[0]; if (!f) { cb(""); return; } const r = new FileReader(); r.onload = () => cb(String(r.result || "")); r.readAsText(f); }

///|
extern "js" fn clear_input(el : Elem) -> Unit =
  #| (el) => { el.value = ""; }

///|
extern "js" fn search() -> String =
  #| () => location.search

///|
extern "js" fn decode_uri(s : String) -> String =
  #| (s) => { try { return decodeURIComponent(s); } catch (e) { return s; } }

///|
extern "js" fn today() -> String =
  #| () => new Date().toISOString().slice(0, 10)

///|
extern "js" fn set_attr(el : Elem, name : String, value : String) -> Unit =
  #| (el, name, value) => { el.setAttribute(name, value); }

///|
/// The text a paste carries. A real paste exposes `clipboardData`; the smoke test
/// assigns the same property to a synthetic event, so both paths read the same
/// place. An empty result means "this paste had no text", and the caller leaves
/// the event alone so an input can handle it.
extern "js" fn ev_clipboard_text(ev : Event) -> String =
  #| (ev) => {
  #|   const dt = ev.clipboardData;
  #|   if (!dt || !dt.getData) return "";
  #|   const v = dt.getData("text/plain");
  #|   return v === undefined || v === null ? "" : String(v);
  #| }

///|
extern "js" fn ev_client_x(ev : Event) -> Double =
  #| (ev) => (typeof ev.clientX === "number" ? ev.clientX : 0)

///|
extern "js" fn ev_client_y(ev : Event) -> Double =
  #| (ev) => (typeof ev.clientY === "number" ? ev.clientY : 0)

///|
extern "js" fn element_from_point(x : Double, y : Double) -> Elem =
  #| (x, y) => document.elementFromPoint(x, y)

///|
extern "js" fn rect_right(el : Elem) -> Double =
  #| (el) => el.getBoundingClientRect().right

///|
extern "js" fn rect_bottom(el : Elem) -> Double =
  #| (el) => el.getBoundingClientRect().bottom

///|
/// Pins an element to a viewport coordinate. The fill handle is `position: fixed`
/// so it can sit on the corner of a cell without becoming a child of the table:
/// the cells are patched by signature, and a handle inside one would have to be
/// part of that signature.
extern "js" fn set_fixed(el : Elem, x : Double, y : Double) -> Unit =
  #| (el, x, y) => { el.style.left = x + "px"; el.style.top = y + "px"; }
