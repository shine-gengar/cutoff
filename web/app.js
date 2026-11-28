// Cutoff visual console.
//
// Everything on this page comes from the MoonBit engine: the grid values, the
// counters, the propagation graph and the provenance chain are all fields of a
// single JSON response. The page never invents a number, which is the whole
// point of the "verification console" framing.

const TS = "\t";

// The rendered window is a fixed number of columns; the pixel width of those
// columns is derived from the container so the table never overflows and spawns
// a second scrollbar. The bar underneath maps pixels back to whole columns.
const ROWHEAD_W = 44;
const VISIBLE_COLS = 12;
const STORE_KEY = "cutoff.workbook.v1";
const STORE_LIMIT = 4000;

const state = {
  cols: 12,
  rows: 14,
  cells: new Map(),
  sel: { col: 0, row: 0 },
  colOffset: 0,
  cw: 80,
  editing: false,
  report: null,
  compare: null,
  log: [],
  playing: false,
  lastMs: null,
  persistNote: "",
};

let api = null;
let engineVersion = null;

const el = (id) => document.getElementById(id);
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

/* ---------------------------------------------------------------- protocol */

function call(...fields) {
  const raw = api(fields.join(TS));
  return JSON.parse(raw);
}

function colLetter(c) {
  let s = "";
  let n = c + 1;
  while (n > 0) {
    const r = (n - 1) % 26;
    s = String.fromCharCode(65 + r) + s;
    n = Math.floor((n - 1) / 26);
  }
  return s;
}

const cellName = (c, r) => colLetter(c) + (r + 1);

function parseCell(ref) {
  const m = /^([A-Z]+)(\d+)$/.exec(ref);
  if (!m) return { col: 0, row: 0 };
  let col = 0;
  for (const ch of m[1]) col = col * 26 + (ch.charCodeAt(0) - 64);
  return { col: col - 1, row: parseInt(m[2], 10) - 1 };
}

/* ---------------------------------------------------------------- formatting */

function formatNum(n) {
  if (n === null || n === undefined) return "NaN";
  if (typeof n !== "number" || Number.isNaN(n)) return "NaN";
  if (!Number.isFinite(n)) return n > 0 ? "inf" : "-inf";
  const a = Math.abs(n);
  if (a >= 1e9 || (a > 0 && a < 1e-6)) {
    return n.toExponential(4).replace(/e\+?(-?)(\d+)/, "e$1$2");
  }
  return String(Number(n.toFixed(6)));
}

function fmtValue(v) {
  if (!v) return "";
  switch (v.t) {
    case "num":
      return formatNum(v.v);
    case "str":
      return v.s;
    case "bool":
      return v.v ? "TRUE" : "FALSE";
    case "err":
      return v.code;
    default:
      return "";
  }
}

function valueClass(v) {
  if (!v) return "";
  if (v.t === "err") return "err";
  if (v.t === "str") return "str";
  if (v.t === "num") return "num";
  return "";
}

function escapeHtml(s) {
  return String(s).replace(/[&<>"]/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;" })[c]);
}

function truncate(s, n = 26) {
  const t = String(s);
  return t.length > n ? t.slice(0, n - 1) + "…" : t;
}

/* ---------------------------------------------------------------- grid */

function visibleCols() {
  return Math.min(state.cols, VISIBLE_COLS);
}

// 64 is about where a cell stops being readable, 96 is wider than anything the
// demos need. Between those bounds the table fills the panel exactly, which keeps
// the vertical scrollbar as the only scrollbar inside the grid.
function colWidth() {
  const avail = el("grid-scroll").clientWidth - ROWHEAD_W;
  const w = Math.floor(avail / VISIBLE_COLS);
  return Math.max(64, Math.min(96, w || 80));
}

function renderGrid() {
  const width = visibleCols();
  const first = Math.max(0, Math.min(state.colOffset, state.cols - width));
  state.colOffset = first;
  const cw = colWidth();
  state.cw = cw;
  const parts = [`<colgroup><col style="width:${ROWHEAD_W}px">`];
  for (let i = 0; i < width; i++) parts.push(`<col style="width:${cw}px">`);
  parts.push("</colgroup><thead><tr><th class=\"corner\"></th>");
  for (let i = 0; i < width; i++) parts.push(`<th>${colLetter(first + i)}</th>`);
  parts.push("</tr></thead><tbody>");
  for (let r = 0; r < state.rows; r++) {
    parts.push(`<tr><th>${r + 1}</th>`);
    for (let i = 0; i < width; i++) {
      const c = first + i;
      const key = cellName(c, r);
      const cell = state.cells.get(key);
      const v = cell ? cell.v : null;
      const text = cell && cell.text ? cell.text : "";
      parts.push(
        `<td class="${valueClass(v)}" data-c="${c}" data-r="${r}" title="${escapeHtml(text)}">${escapeHtml(fmtValue(v))}</td>`,
      );
    }
    parts.push("</tr>");
  }
  parts.push("</tbody>");
  const grid = el("grid");
  grid.style.width = `${ROWHEAD_W + width * cw}px`;
  grid.innerHTML = parts.join("");
  syncHScroll();
  updateSelectionUI();
}

// The table only renders VISIBLE_COLS columns. The scrollbar underneath spans the
// whole sheet, so dragging still behaves like a spreadsheet with 400 columns.
function syncHScroll() {
  const bar = el("hscroll");
  const width = visibleCols();
  const need = state.cols > width;
  bar.classList.toggle("hidden", !need);
  if (!need) return;
  el("hscroll-inner").style.width = `${ROWHEAD_W + state.cols * state.cw}px`;
  const want = state.colOffset * state.cw;
  if (Math.abs(bar.scrollLeft - want) > 1) bar.scrollLeft = want;
}

function ensureColVisible(col) {
  const width = visibleCols();
  if (col < state.colOffset) {
    state.colOffset = col;
  } else if (col >= state.colOffset + width) {
    state.colOffset = col - width + 1;
  } else {
    return;
  }
  renderGrid();
}

function beginEdit(col, row) {
  if (state.editing) return;
  const td = findTd(col, row);
  if (!td) return;
  const cell = state.cells.get(cellName(col, row));
  const original = cell && cell.text ? cell.text : "";
  state.editing = true;
  td.classList.add("editing");
  td.innerHTML = '<input class="cell-edit" spellcheck="false" autocomplete="off" />';
  const input = td.firstElementChild;
  input.value = original;
  input.focus();
  input.setSelectionRange(input.value.length, input.value.length);

  const finish = (commit, move) => {
    if (!state.editing) return;
    state.editing = false;
    td.classList.remove("editing");
    const next = input.value;
    if (commit && next !== original) {
      setCell(col, row, next);
    } else {
      renderGrid();
    }
    if (move) selectCell(col + move[0], row + move[1]);
  };

  input.addEventListener("keydown", (ev) => {
    if (ev.key === "Enter") {
      ev.preventDefault();
      finish(true, null);
    } else if (ev.key === "Escape") {
      ev.preventDefault();
      finish(false, null);
    } else if (ev.key === "Tab") {
      ev.preventDefault();
      finish(true, [1, 0]);
    }
  });
  input.addEventListener("blur", () => finish(true, null));
}

function findTd(col, row) {
  return el("grid").querySelector(`td[data-c="${col}"][data-r="${row}"]`);
}

function clearMarks() {
  el("grid")
    .querySelectorAll("td")
    .forEach((td) => td.classList.remove("changed", "recompiled", "skipped"));
}

function updateSelectionUI() {
  el("grid").querySelectorAll("td.sel").forEach((td) => td.classList.remove("sel"));
  const td = findTd(state.sel.col, state.sel.row);
  if (td) td.classList.add("sel");
  el("cell-addr").textContent = cellName(state.sel.col, state.sel.row);
  const cell = state.cells.get(cellName(state.sel.col, state.sel.row));
  const input = el("formula-input");
  if (document.activeElement !== input) {
    input.value = cell && cell.text ? cell.text : "";
  }
}

function selectCell(col, row) {
  if (col < 0 || row < 0 || col >= state.cols || row >= state.rows) return;
  state.sel = { col, row };
  ensureColVisible(col);
  updateSelectionUI();
  loadProvenance();
}

/* ---------------------------------------------------------------- reports */

function applyReport(rep) {
  clearMarks();
  for (const item of rep.values || []) {
    const { col, row } = parseCell(item.cell);
    const prev = state.cells.get(item.cell) || { text: "", v: null };
    prev.v = item.v;
    state.cells.set(item.cell, prev);
    const td = findTd(col, row);
    if (td) {
      td.textContent = fmtValue(item.v);
      td.className = `${valueClass(item.v)} changed`;
    }
  }
  for (const node of rep.nodes || []) {
    const { col, row } = parseCell(node.cell);
    const td = findTd(col, row);
    if (!td) continue;
    if (node.why === "cutoff") td.classList.add("skipped");
    else td.classList.add("recompiled");
  }
  state.report = rep;
  renderCounters(rep);
  if (rep.full) {
    el("graph").innerHTML =
      `<text x="170" y="108" fill="#5f6f8d" font-size="11" text-anchor="middle">全量首算：${rep.recomputed} 个单元格</text>` +
      `<text x="170" y="128" fill="#46536b" font-size="10" text-anchor="middle">编辑任意格子后，这里显示本次增量传播子图</text>`;
  } else {
    drawGraph(rep);
  }
  renderTiming();
  el("gen").textContent = `generation ${rep.gen}`;
  if (rep.parse && rep.parse.msg) {
    toast(`解析错误：${rep.parse.msg}`);
  }
}

function renderCounters(rep) {
  const items = [
    { k: "重算 recomputed", v: rep.recomputed, cls: "hot" },
    { k: "跳过 cutoff", v: rep.skipped, cls: "cool" },
    { k: "受影响 visited", v: rep.visited, cls: "" },
    { k: "值变化 changed", v: rep.changed, cls: rep.cycles > 0 ? "warn" : "" },
  ];
  el("counters").innerHTML = items
    .map(
      (i) =>
        `<div class="counter ${i.cls}"><span class="k">${i.k}</span><span class="v">${i.v}</span></div>`,
    )
    .join("");
  const total = Math.max(rep.visited, 1);
  const rw = Math.round((rep.recomputed / total) * 100);
  const sw = rep.cycles > 0 ? 0 : Math.max(0, 100 - rw);
  el("bar").innerHTML = `<i class="r" style="width:${rw}%"></i><i class="s" style="width:${sw}%"></i>`;
}

function renderTiming() {
  const rows = [];
  if (state.lastMs !== null) {
    rows.push(
      `<div class="row"><span>本次增量</span><span>${state.lastMs.toFixed(2)} ms</span></div>`,
    );
  }
  if (state.compare) {
    const { incMs, fullMs, inc, full } = state.compare;
    const ratio = fullMs / Math.max(incMs, 0.01);
    rows.push(
      `<div class="row"><span>全量重算</span><span>${fullMs.toFixed(2)} ms · ${full.recomputed} 格</span></div>`,
    );
    rows.push(
      `<div class="row"><span>本次编辑</span><span>${incMs.toFixed(2)} ms · ${inc.recomputed} 格</span></div>`,
    );
    rows.push(
      `<div class="row"><span>倍率</span><span class="win">×${ratio.toFixed(1)}</span></div>`,
    );
  }
  if (!rows.length) rows.push(`<div class="row"><span>等待一次编辑…</span><span></span></div>`);
  el("timing").innerHTML = rows.join("");
}

/* ---------------------------------------------------------------- graph */

function drawGraph(rep) {
  const svg = el("graph");
  let all = rep.nodes || [];
  const edges = rep.edges || [];
  if (!all.length) {
    svg.innerHTML =
      '<text x="170" y="118" fill="#5f6f8d" font-size="11" text-anchor="middle">本次没有重算节点</text>';
    return;
  }
  const NODE_CAP = 24;
  const truncated = all.length > NODE_CAP;
  let nodes = truncated ? all.slice(0, NODE_CAP) : all;

  const W = 340;
  const H = 230;
  const P = 22;
  const ids = new Set(nodes.map((n) => n.cell));
  const adj = new Map();
  const indeg = new Map();
  nodes.forEach((n) => {
    adj.set(n.cell, []);
    indeg.set(n.cell, 0);
  });
  for (const [a, b] of edges) {
    if (ids.has(a) && ids.has(b)) {
      adj.get(a).push(b);
      indeg.set(b, indeg.get(b) + 1);
    }
  }

  const level = new Map();
  const queue = nodes.filter((n) => indeg.get(n.cell) === 0).map((n) => n.cell);
  if (!queue.length) queue.push(nodes[0].cell);
  queue.forEach((c) => level.set(c, 0));
  let guard = 0;
  while (queue.length && guard++ < 4000) {
    const c = queue.shift();
    for (const d of adj.get(c) || []) {
      const lv = Math.max(level.get(d) || 0, (level.get(c) || 0) + 1);
      if (lv !== level.get(d)) {
        level.set(d, lv);
        queue.push(d);
      }
    }
  }
  nodes.forEach((n) => {
    if (!level.has(n.cell)) level.set(n.cell, 0);
  });

  const byLevel = new Map();
  for (const n of nodes) {
    const lv = level.get(n.cell);
    if (!byLevel.has(lv)) byLevel.set(lv, []);
    byLevel.get(lv).push(n.cell);
  }
  const maxLevel = Math.max(...byLevel.keys());
  // Deep chains read much better left-to-right than as a tall, cramped column.
  const horizontal = maxLevel >= 5;
  const R = horizontal ? (maxLevel >= 8 ? 9 : 11) : maxLevel > 6 ? 9 : 12;
  const pos = new Map();
  const PER_LEVEL = 6;
  const stepX = maxLevel > 0 ? (W - 2 * P) / maxLevel : 0;
  const stepY = maxLevel > 0 ? (H - 2 * P) / maxLevel : 0;
  byLevel.forEach((cells, lv) => {
    cells.sort((a, b) => a.localeCompare(b, undefined, { numeric: true }));
    const shown = cells.slice(0, PER_LEVEL);
    shown.forEach((c, i) => {
      if (horizontal) {
        const x = maxLevel > 0 ? P + lv * stepX : W / 2;
        const spread = Math.min(30, (H - 2 * P) / Math.max(shown.length, 1));
        const y = H / 2 + (i - (shown.length - 1) / 2) * spread;
        pos.set(c, { x, y });
      } else {
        const x = P + ((i + 0.5) * (W - 2 * P)) / shown.length;
        const y = maxLevel > 0 ? P + lv * stepY : H / 2;
        pos.set(c, { x, y });
      }
    });
  });

  const whyOf = new Map(nodes.map((n) => [n.cell, n.why]));
  const parts = [
    '<defs><marker id="arrow" viewBox="0 0 6 6" refX="5.2" refY="3" markerWidth="4.6" markerHeight="4.6" orient="auto"><path d="M0,0 L6,3 L0,6 z" fill="#33445f"/></marker></defs>',
  ];
  for (const [a, b] of edges) {
    if (!pos.has(a) || !pos.has(b)) continue;
    const p1 = pos.get(a);
    const p2 = pos.get(b);
    const dx = p2.x - p1.x;
    const dy = p2.y - p1.y;
    const len = Math.hypot(dx, dy) || 1;
    const rad = R + 1;
    const x1 = p1.x + (dx / len) * rad;
    const y1 = p1.y + (dy / len) * rad;
    const x2 = p2.x - (dx / len) * rad;
    const y2 = p2.y - (dy / len) * rad;
    const cut = whyOf.get(b) === "cutoff" ? " cut" : "";
    parts.push(
      `<line class="edge${cut}" x1="${x1.toFixed(1)}" y1="${y1.toFixed(1)}" x2="${x2.toFixed(1)}" y2="${y2.toFixed(1)}" marker-end="url(#arrow)"/>`,
    );
  }
  for (const n of nodes) {
    const p = pos.get(n.cell);
    if (!p) continue;
    const color =
      n.why === "root"
        ? "#ffd166"
        : n.why === "cycle"
          ? "#ef476f"
          : n.why === "cutoff"
            ? "#6b7a99"
            : "#4cc9f0";
    const opacity = n.why === "cutoff" ? 0.45 : 0.92;
    parts.push(
      `<g class="node"><circle cx="${p.x.toFixed(1)}" cy="${p.y.toFixed(1)}" r="${R}" fill="${color}" fill-opacity="${opacity}" stroke="${color}"/><text x="${p.x.toFixed(1)}" y="${p.y.toFixed(1)}">${n.cell}</text></g>`,
    );
  }
  svg.innerHTML = parts.join("");
  if (truncated) {
    svg.insertAdjacentHTML(
      "beforeend",
      `<text x="${W - 8}" y="16" fill="#5f6f8d" font-size="9" text-anchor="end">+${all.length - NODE_CAP} 节点</text>`,
    );
  }
}

/* ---------------------------------------------------------------- provenance */

function loadProvenance() {
  const { col, row } = state.sel;
  const res = call("prov", col, row);
  const head = `<div class="item"><span>${res.cell}</span><span class="val">${escapeHtml(fmtValue(res.v))}</span></div>`;
  const formulaRow = (res.text || "").startsWith("=")
    ? `<div class="item"><span>公式</span><span class="val">${escapeHtml(truncate(res.text, 34))}</span></div>`
    : "";
  const items = (res.chain || [])
    .slice(0, 14)
    .map(
      (c) =>
        `<div class="item"><span>${c.from} → ${c.to}</span><span class="val">L${c.level}</span></div>`,
    )
    .join("");
  el("prov").innerHTML =
    head +
    formulaRow +
    (items ||
      `<div class="item"><span>没有上游依赖</span><span class="val">字面量 / 空</span></div>`);
  el("prov-cell").textContent = res.cell;
}

/* ---------------------------------------------------------------- log */

function pushLog(entry) {
  state.log.unshift(entry);
  state.log = state.log.slice(0, 8);
  el("log").innerHTML = state.log
    .map(
      (e) =>
        `<li><span class="op">${escapeHtml(e.op)}</span><span>${escapeHtml(e.detail)}</span><span class="n">${e.ms}</span></li>`,
    )
    .join("");
}

/* ---------------------------------------------------------------- persistence */

// The sheet is small (a few thousand cells at most), so the browser's local
// storage is enough. Oversized sheets are skipped rather than silently truncated,
// and the hint line says so.
function setStatus() {
  const node = el("persist-note");
  if (node) node.textContent = state.persistNote;
}

function scheduleSave() {
  clearTimeout(scheduleSave._t);
  scheduleSave._t = setTimeout(saveNow, 250);
}

function saveNow() {
  const pairs = [];
  for (const [ref, cell] of state.cells) {
    if (cell.text && cell.text.length > 0) pairs.push([ref, cell.text]);
  }
  if (pairs.length > STORE_LIMIT) {
    state.persistNote = `工作表较大（${pairs.length} 格），本次未自动保存`;
    setStatus();
    return;
  }
  try {
    localStorage.setItem(
      STORE_KEY,
      JSON.stringify({ v: 1, cols: state.cols, rows: state.rows, cells: pairs, at: Date.now() }),
    );
    state.persistNote = `${pairs.length} 格已存到本地`;
  } catch (err) {
    state.persistNote = "本地存储写入失败";
  }
  setStatus();
}

function loadSaved() {
  try {
    const raw = localStorage.getItem(STORE_KEY);
    if (!raw) return null;
    const data = JSON.parse(raw);
    if (!data || data.v !== 1 || !Array.isArray(data.cells) || !data.cells.length) return null;
    return data;
  } catch (err) {
    return null;
  }
}

function clearSaved() {
  try {
    localStorage.removeItem(STORE_KEY);
  } catch (err) {
    /* private mode, ignore */
  }
  state.persistNote = "";
  setStatus();
}

/* ---------------------------------------------------------------- csv */

function csvEscape(s) {
  const t = String(s);
  return /[",\r\n]/.test(t) ? `"${t.replace(/"/g, '""')}"` : t;
}

function exportCsv() {
  const res = call("cells");
  const byCell = new Map(res.cells.map((c) => [c.cell, c.text]));
  let maxCol = 0;
  let maxRow = 0;
  for (const item of res.cells) {
    const p = parseCell(item.cell);
    if (p.col > maxCol) maxCol = p.col;
    if (p.row > maxRow) maxRow = p.row;
  }
  // Trim to the used bounding box so a 400-column demo does not export 388 empty
  // columns; keep at least a 12x14 sheet.
  const cols = Math.min(res.cols, Math.max(12, maxCol + 1));
  const rows = Math.min(res.rows, Math.max(14, maxRow + 1));
  const lines = [];
  for (let r = 0; r < rows; r++) {
    const line = [];
    for (let c = 0; c < cols; c++) line.push(csvEscape(byCell.get(cellName(c, r)) || ""));
    lines.push(line.join(","));
  }
  const blob = new Blob(["\ufeff" + lines.join("\r\n")], { type: "text/csv;charset=utf-8" });
  const url = URL.createObjectURL(blob);
  const a = document.createElement("a");
  a.href = url;
  a.download = `cutoff-${new Date().toISOString().slice(0, 10)}.csv`;
  document.body.appendChild(a);
  a.click();
  a.remove();
  URL.revokeObjectURL(url);
  pushLog({ op: "导出 CSV", detail: `${res.cells.length} 格`, ms: "—" });
  toast("已导出 CSV");
}

// Small RFC-4180-ish reader: quoted fields, doubled quotes, CRLF and LF.
function parseCsv(text) {
  const rows = [];
  let row = [];
  let field = "";
  let inQuotes = false;
  let i = 0;
  while (i < text.length) {
    const ch = text[i];
    if (inQuotes) {
      if (ch === '"') {
        if (text[i + 1] === '"') {
          field += '"';
          i += 2;
          continue;
        }
        inQuotes = false;
        i += 1;
        continue;
      }
      field += ch;
      i += 1;
      continue;
    }
    if (ch === '"') {
      inQuotes = true;
      i += 1;
      continue;
    }
    if (ch === ",") {
      row.push(field);
      field = "";
      i += 1;
      continue;
    }
    if (ch === "\n") {
      row.push(field);
      rows.push(row);
      row = [];
      field = "";
      i += 1;
      continue;
    }
    if (ch === "\r") {
      i += 1;
      continue;
    }
    field += ch;
    i += 1;
  }
  if (field.length > 0 || row.length > 0) {
    row.push(field);
    rows.push(row);
  }
  return rows;
}

function importCsv(file) {
  const reader = new FileReader();
  reader.onload = () => {
    let rows;
    try {
      rows = parseCsv(String(reader.result).replace(/^\ufeff/, ""));
    } catch (err) {
      toast("CSV 解析失败");
      return;
    }
    const pairs = [];
    let maxCol = 0;
    let maxRow = 0;
    rows.forEach((cols, r) => {
      cols.forEach((raw, c) => {
        const text = raw.trim();
        if (!text) return;
        if (pairs.length >= 40000) return;
        pairs.push(cellName(c, r), text);
        if (c > maxCol) maxCol = c;
        if (r > maxRow) maxRow = r;
      });
    });
    if (!pairs.length) {
      toast("这个 CSV 里没有内容");
      return;
    }
    const cols = Math.min(512, Math.max(12, maxCol + 1));
    const rowsCount = Math.min(512, Math.max(14, maxRow + 1));
    const res = call("bulk", cols, rowsCount, ...pairs);
    applyWorkbook(res, `从 CSV 导入 ${pairs.length / 2} 格`);
  };
  reader.onerror = () => toast("读取文件失败");
  reader.readAsText(file);
}

/* ---------------------------------------------------------------- actions */

function setCell(col, row, text, label) {
  const t0 = performance.now();
  const rep = call("set", col, row, text);
  const ms = performance.now() - t0;
  state.lastMs = ms;
  const key = cellName(col, row);
  const cur = state.cells.get(key) || {};
  cur.text = text;
  state.cells.set(key, cur);
  state.compare = null;
  applyReport(rep);
  pushLog({
    op: `${key} ← ${truncate(text || "（清空）", 18)}`,
    detail: `重算 ${rep.recomputed} · 跳过 ${rep.skipped} · 变化 ${rep.changed}`,
    ms: `${ms.toFixed(2)}ms`,
  });
  updateSelectionUI();
  loadProvenance();
  scheduleSave();
  if (label) toast(label);
  return rep;
}

// Shared by the demo loader, the CSV importer and the restore path: everything
// that replaces the whole workbook goes through here.
function applyWorkbook(res, note) {
  state.cols = res.cols;
  state.rows = res.rows;
  state.cells = new Map();
  for (const c of res.cells) state.cells.set(c.cell, { text: c.text, v: c.v });
  state.sel = { col: 0, row: 0 };
  state.colOffset = 0;
  state.compare = null;
  state.lastMs = null;
  el("hscroll").scrollLeft = 0;
  renderGrid();
  applyReport(res.report);
  el("sheet-meta").textContent = `${res.cols} × ${res.rows} = ${(res.cols * res.rows).toLocaleString("en-US")} 单元格 · ${res.cells.length} 个有内容`;
  el("log").innerHTML = "";
  state.log = [];
  if (note) toast(note);
  loadProvenance();
  scheduleSave();
}

async function loadDemo(name) {
  const res = call("demo", name);
  document.querySelectorAll("[data-demo]").forEach((b) => b.classList.toggle("active", b.dataset.demo === name));
  const labels = {
    invoice: "发票场景：试试双击 B2 直接改，看哪些格子被重算",
    chain: "B1 = A1-A1+5 恒为 5：改 A1 之后，下游应该全部被 cutoff",
    grid: "10 万格：编辑任意一格，再点「全量重算 vs 增量」对比耗时",
  };
  applyWorkbook(res, labels[name] || "");
}

function compare() {
  const { col, row } = state.sel;
  const key = cellName(col, row);
  const text = (state.cells.get(key) || {}).text || "";
  const t0 = performance.now();
  const inc = call("set", col, row, text);
  const incMs = performance.now() - t0;
  const t1 = performance.now();
  const full = call("full");
  const fullMs = performance.now() - t1;
  state.compare = { incMs, fullMs, inc, full };
  state.lastMs = incMs;
  applyReport(inc);
  pushLog({
    op: "对照实验",
    detail: `增量 ${inc.recomputed} 格 / 全量 ${full.recomputed} 格`,
    ms: `×${(fullMs / Math.max(incMs, 0.01)).toFixed(1)}`,
  });
  toast(`增量 ${incMs.toFixed(2)}ms（${inc.recomputed} 格） · 全量 ${fullMs.toFixed(2)}ms（${full.recomputed} 格）`);
}

async function autoplay() {
  if (state.playing) return;
  state.playing = true;
  el("autoplay").disabled = true;
  await loadDemo("chain");
  await sleep(800);
  for (const v of ["10", "42", "7"]) {
    const rep = setCell(0, 0, v, null);
    pushLog({
      op: `A1 ← ${v}`,
      detail: `重算 ${rep.recomputed} · 跳过 ${rep.skipped}`,
      ms: "auto",
    });
    await sleep(1000);
  }
  toast("B1 恒为 5，所以 C1..J1 与 B4 全部被 cutoff：这就是 early cutoff");
  await sleep(400);
  compare();
  state.playing = false;
  el("autoplay").disabled = false;
}

function inject(kind) {
  const { col, row } = state.sel;
  if (kind === "cycle") {
    setCell(1, 1, "=C2");
    setCell(2, 1, "=B2", "B2 ↔ C2 形成环，相关格子显示 #CYCLE!");
  } else if (kind === "ref") {
    setCell(col, row, "=ZZZ999", "越界引用 → #REF!");
  } else if (kind === "div0") {
    setCell(col, row, "=A1/0", "除以零 → #DIV/0!");
  } else if (kind === "parse") {
    setCell(col, row, "=1+", "解析失败 → #PARSE!");
  }
}

/* ---------------------------------------------------------------- wiring */

function toast(msg) {
  if (!msg) return;
  let t = document.querySelector(".toast");
  if (!t) {
    t = document.createElement("div");
    t.className = "toast";
    document.body.appendChild(t);
  }
  t.textContent = msg;
  t.classList.add("show");
  clearTimeout(t._timer);
  t._timer = setTimeout(() => t.classList.remove("show"), 2600);
}

function wire() {
  el("grid").addEventListener("click", (ev) => {
    const td = ev.target.closest("td");
    if (!td) return;
    selectCell(Number(td.dataset.c), Number(td.dataset.r));
  });

  el("grid").addEventListener("dblclick", (ev) => {
    const td = ev.target.closest("td");
    if (!td) return;
    beginEdit(Number(td.dataset.c), Number(td.dataset.r));
  });

  el("hscroll").addEventListener("scroll", () => {
    if (state.editing) return;
    const width = visibleCols();
    const next = Math.round(el("hscroll").scrollLeft / state.cw);
    const clamped = Math.max(0, Math.min(next, Math.max(0, state.cols - width)));
    if (clamped !== state.colOffset) {
      state.colOffset = clamped;
      renderGrid();
    }
  });

  el("export").addEventListener("click", exportCsv);
  el("import").addEventListener("click", () => el("csv-file").click());
  el("csv-file").addEventListener("change", (ev) => {
    const file = ev.target.files && ev.target.files[0];
    ev.target.value = "";
    if (file) importCsv(file);
  });
  el("reset").addEventListener("click", () => {
    clearSaved();
    loadDemo("invoice");
  });

  el("commit").addEventListener("click", () => {
    const { col, row } = state.sel;
    setCell(col, row, el("formula-input").value);
    el("formula-input").blur();
  });

  el("formula-input").addEventListener("keydown", (ev) => {
    if (ev.key === "Enter") {
      ev.preventDefault();
      const { col, row } = state.sel;
      setCell(col, row, el("formula-input").value);
      el("formula-input").blur();
    }
  });

  document.addEventListener("keydown", (ev) => {
    if (state.editing) return;
    if (document.activeElement === el("formula-input")) return;
    if (ev.key === "Delete") {
      ev.preventDefault();
      setCell(state.sel.col, state.sel.row, "");
      return;
    }
    const map = { ArrowUp: [0, -1], ArrowDown: [0, 1], ArrowLeft: [-1, 0], ArrowRight: [1, 0] };
    const d = map[ev.key];
    if (d) {
      ev.preventDefault();
      selectCell(state.sel.col + d[0], state.sel.row + d[1]);
    }
  });

  document.querySelectorAll("[data-demo]").forEach((b) =>
    b.addEventListener("click", () => {
      document.querySelectorAll("[data-demo]").forEach((x) => x.classList.remove("active"));
      b.classList.add("active");
      loadDemo(b.dataset.demo);
    }),
  );

  document.querySelectorAll("[data-inject]").forEach((b) =>
    b.addEventListener("click", () => inject(b.dataset.inject)),
  );

  el("compare").addEventListener("click", compare);
  el("autoplay").addEventListener("click", autoplay);
}

async function boot() {
  try {
    const mod = await import("./vendor/cutoff.mjs");
    api = mod.cutoff_api;
    engineVersion = mod.cutoff_version ? mod.cutoff_version() : "—";
  } catch (err) {
    document.body.insertAdjacentHTML(
      "afterbegin",
      '<div style="padding:16px 28px;background:#2a1624;color:#f5a3b8;font-family:monospace">' +
        "未找到 web/vendor/cutoff.mjs。先运行 <b>node scripts/build-web.mjs</b>，再用 <b>node scripts/serve.mjs</b> 打开页面。" +
        "</div>",
    );
    console.error(err);
    return;
  }
  el("version-badge").textContent = "v" + engineVersion;
  wire();

  // Deep links win over the saved sheet: ?demo=chain&edit=A1=42 must always show
  // that scenario, even if the visitor had a different workbook open.
  const params = new URLSearchParams(location.search);
  const demo = params.get("demo");
  if (demo) {
    await loadDemo(demo);
  } else {
    const saved = loadSaved();
    if (saved) {
      const flat = [];
      for (const pair of saved.cells) flat.push(pair[0], pair[1]);
      try {
        const res = call("bulk", saved.cols, saved.rows, ...flat);
        applyWorkbook(res, `已恢复上次的工作表（${saved.cells.length} 格）`);
      } catch (err) {
        await loadDemo("invoice");
      }
    } else {
      await loadDemo("invoice");
    }
  }
  const edit = params.get("edit");
  if (edit && edit.includes("=")) {
    const idx = edit.indexOf("=");
    const ref = edit.slice(0, idx);
    const text = edit.slice(idx + 1);
    const { col, row } = parseCell(ref.toUpperCase());
    selectCell(col, row);
    el("formula-input").value = text;
    setCell(col, row, text);
  }
}

boot();

// Surface runtime errors instead of leaving a half-rendered page behind: this is
// a verification console, so a silent failure would be the worst outcome.
function showFatal(prefix, message) {
  const box = document.createElement("div");
  box.style.cssText =
    "position:fixed;left:16px;bottom:16px;max-width:70ch;padding:10px 14px;border-radius:10px;background:#2a1624;border:1px solid #46263a;color:#f5a3b8;font-family:monospace;font-size:12px;z-index:99;white-space:pre-wrap";
  box.textContent = `${prefix}：${message}`;
  document.body.appendChild(box);
}

window.addEventListener("error", (ev) => showFatal("页面脚本错误", ev.message));
window.addEventListener("unhandledrejection", (ev) => {
  const reason = ev.reason;
  showFatal("页面异步错误", reason && reason.stack ? reason.stack : String(reason));
});
