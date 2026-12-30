const $ = (id) => document.getElementById(id);
const put = (id, text) => {
  $(id).textContent = text;
};
const c = await (await fetch("/api/panel")).json();
const decimal = ["patch", "decimal", "drum"].includes(c.fmt);
const number = (hex) => BigInt("0x" + hex);
const bits = (hex, n) => number(hex).toString(2).padStart(n, "0").slice(-n);
const format = (hex) => (decimal ? hex : number(hex).toString());
document.title = c.title;
for (const field of [
  "year",
  "summary",
  "why",
  "instrument",
  "lesson",
  "task",
  "experiment",
])
  put(field, c[field]);
put("name", c.title);
put("guide", c.lesson);
put("scope", c.limits);
put(
  "kind",
  c.issue === 520
    ? "IBM manual · Figure 94"
    : c.issue === 517
      ? "MIT input routine"
      : c.issue === 519
        ? "One-card program"
        : c.issue === 518
          ? "Simulator example"
          : c.issue === 516
            ? "Phase One · plugboard"
            : c.issue === 522
              ? "Chilton loop · extended"
              : [504, 505, 509].includes(c.issue)
                ? c.issue === 509
                  ? "Adapted historical listing"
                  : "Historical listing"
                : "Practice program",
);
$("reference").href = c.listing || c.source;
$("issue").href = c.link;
$("address").max = Math.min(127, c.depth - 1);
$("address").value = c.watch > 127 ? c.start : c.watch;
$("watch").firstChild.data = "Line " + c.watch;
for (const tab of ["console", "tutorial"]) {
  $(tab + "Tab").onclick = () => {
    for (const name of ["console", "tutorial"]) {
      $(name).hidden = name !== tab;
      $(name + "Tab").setAttribute("aria-pressed", name === tab);
    }
  };
}

let memory = Array(Math.min(c.depth, 128)).fill("0"),
  running = false,
  timer;
function select() {
  $("word").value = memory[$("address").value] || "";
}
$("address").oninput = select;
function readPair() {
  const value = number(memory[$("location").value] || "0");
  for (const side of ["left", "right"]) {
    const half = Number((value >> (side === "left" ? 20n : 0n)) & 0xfffffn);
    $(side).value = String(half >> 12);
    $(side + "Address").value = half & 4095;
  }
}
if (c.orders) {
  $("pairs").hidden = false;
  $("depositHelp").hidden = true;
  for (const side of ["left", "right"]) {
    $(side).required = true;
    for (const [code, name] of Object.entries(c.orders))
      $(side).add(new Option(name, code));
  }
  $("location").oninput = readPair;
  $("pairForm").onsubmit = (e) => {
    e.preventDefault();
    const half = (side) =>
      BigInt($(side).value) * 4096n + BigInt($(side + "Address").value);
    request("PUT", {
      address: Number($("location").value),
      word: ((half("left") << 20n) | half("right")).toString(16),
    });
  };
}
if (c.deck) {
  $("punch").hidden = $("cardLesson").hidden = false;
  $("deck").onclick = () => request("DECK");
}
if (c.tape) {
  $("depositHelp").hidden = true;
  $("tape").hidden = $("paper").hidden = false;
  $("source").value = c.tape.join(" ");
  $("mount").onclick = () => request("MOUNT", { source: $("source").value });
}
if (c.cards) {
  $("hopper").hidden = false;
  $("records").value = c.cards.join("\n");
  put("cardCode", c.card);
  $("loadCards").onclick = () =>
    request("CARDS", { records: $("records").value.toUpperCase().split("\n") });
}
if (["listing", "writer"].includes(c.fmt)) {
  $("paper").hidden = false;
  $("paper").querySelector("summary").textContent = "Full printed output";
  $("watch").firstChild.data = "Lines";
}
if (c.fmt === "vector") {
  $("face").style.cursor = "crosshair";
  $("face").onclick = (e) => {
    const rect = $("face").getBoundingClientRect();
    const x = Math.round(
      (((e.clientX - rect.left) * 640) / rect.width - 192) / 0.87,
    );
    const y = Math.round(
      (147 - ((e.clientY - rect.top) * 295) / rect.height) / 0.87,
    );
    if (x * x + y * y > 143 * 143) return;
    const encode = (v) => (v < 0 ? v + 511 : v);
    request("PEN", { x: encode(x), y: encode(y) });
  };
}
function zNumber(raw) {
  const e = (raw >> 14) & 127;
  if (e === 64) return "0";
  const sign = raw & 0x200000 ? -1 : 1;
  if (e === 63) return sign < 0 ? "−∞" : "∞";
  return String(
    Number(
      (
        sign *
        (1 + (raw & 16383) / 16384) *
        2 ** (e >= 64 ? e - 128 : e)
      ).toPrecision(6),
    ),
  );
}
if (c.fmt === "film") {
  $("z3").hidden = $("filmLesson").hidden = false;
  put("kind", "Rojas · 1997 reconstruction");
  $("watch").firstChild.data = "Display";
  $("address").value = 5;
  $("strip").onsubmit = (event) => {
    event.preventDefault();
    request("FILM", { source: $("rows").value });
  };
  $("advance").onclick = () => request("PUT", { address: 127, word: "0" });
  $("keyboard").onsubmit = (event) => {
    event.preventDefault();
    const v = $("keyValue").valueAsNumber;
    const e = Math.floor(Math.log2(Math.abs(v)));
    if (v && (e < -63 || e > 62))
      return put("error", "Outside the Z3 exponent range");
    const raw =
      v === 0
        ? 0x100000
        : (v < 0 ? 0x200000 : 0) |
          ((e & 127) << 14) |
          Math.floor((Math.abs(v) / 2 ** e - 1) * 16384);
    request("PUT", { address: 126, word: raw.toString(16) });
  };
}
function multiplierActive(s) {
  return (number(memory[24 + s.pc]) & (1n << 34n)) !== 0n;
}
function productDigits(location) {
  const high = memory[location].padStart(11, "0");
  return (
    (high[0] === "1" ? "M" : "P") +
    " " +
    high.slice(1) +
    " " +
    memory[location + 1].padStart(10, "0")
  );
}
function printing(s) {
  const word = number(memory[24 + s.pc]);
  return Boolean(word & (1n << 40n)) && Boolean(word & (1n << 32n));
}
function punching(s) {
  return !printing(s) && Boolean(number(memory[24 + s.pc]) & (1n << 40n));
}
function referenceProduct(i) {
  const unit = 1111111111n,
    minus = unit - 10000000000n;
  if (i === 0) return 0n;
  if (i >= 82) return minus * (i === 84 ? minus : unit);
  return (
    BigInt(1 + Math.floor((i - 1) / 9)) *
    BigInt(1 + ((i - 1) % 9)) *
    unit *
    unit
  );
}
function showProducts(s) {
  const test = Number((number(s.acc) >> 78n) & 127n) === 85;
  const tray = $("productList");
  $("productTray").hidden = !test && !s.products.length;
  let matches = 0;
  const lines = s.products.map((v, i) => {
    const ok = test && BigInt(v) === referenceProduct(i);
    if (ok) matches++;
    return (
      String(i + 1).padStart(2, "0") +
      "  " +
      v.padStart(21) +
      (test ? (ok ? "  OK" : "  ERR") : "")
    );
  });
  put(
    "comparison",
    test
      ? matches + " of 85 products verified"
      : "Output cards · " + lines.length,
  );
  const content = lines.reverse().join("\n");
  if (tray.textContent !== content) {
    tray.textContent = content;
    tray.scrollTop = 0;
  }
}
function drawMultiplier(s) {
  const step = punching(s) ? 11 : Number(number(s.acc) >> 41n) & 127;
  const done = step === 11;
  for (let i = 0; i < 2; i++) {
    const x = 28 + i * 300;
    box(x, 18, 285, 76, "#414840");
    label(i ? "10   /   MULTIPLICAND" : "09   /   MULTIPLIER", x + 142, 41, 14);
    const field = memory[9 + i].padStart(11, "0");
    label(
      (field[0] === "1" ? "M" : "P") +
        " " +
        field.slice(1, 6) +
        " " +
        field.slice(6),
      x + 142,
      77,
      23,
      "#ffcc7e",
    );
  }
  for (let i = 0; i < 10; i++) {
    lamp(60 + 40 * i, 121, i < step, 7);
    label(i + 1, 60 + 40 * i, 147, 12);
  }
  label(done ? "COMBINED" : "DIGIT " + step + " / 10", 522, 129, 17, "#f4d388");
  for (let i = 0; i < 2; i++) {
    const y = 160 + 60 * i;
    box(28, y, 585, 54, "#343e39");
    label(i ? "13 + 14" : "11 + 12", 101, y + 23, 14);
    label(i ? "UNITS" : done ? "PRODUCT" : "TENS", 101, y + 41, 13, "#d2b887");
    box(176, y + 6, 429, 42, "#121c17");
    label(productDigits(11 + 2 * i), 391, y + 35, 24, "#ffca75");
  }
}
function dividerActive(s) {
  return (number(memory[24 + s.pc]) & (1n << 36n)) !== 0n;
}
function dividerState(s) {
  const settings = Number(number(memory[24 + s.pc]) & 63n);
  const root = !!(settings & 32);
  const word = Number(memory[root ? 5 : 2]);
  const scaled = word >= 1e10 ? word - 2e10 : word;
  const trace = number(s.acc);
  const digits = Number((trace >> 41n) & 127n);
  const busy = !!(trace & (1n << 68n));
  const places = settings & 15;
  const result =
    busy || s.halted ? (scaled / (root ? 2e9 : 1e9)).toFixed(places - 1) : "—";
  return {
    root,
    places,
    scaled,
    result,
    digits,
    trial: Number((trace >> 64n) & 15n),
    round: !!(settings & 16),
  };
}
function drawDivider(s) {
  const { root, places, result, digits, trial, round } = dividerState(s);
  box(26, 18, 588, 258, "#434943");
  label("DIVIDER   AND   SQUARE   ROOTER", 320, 46, 16);
  box(44, 62, 552, 84, "#17231e");
  label(root ? "SQUARE ROOT" : "QUOTIENT", 320, 84, 14, "#cac1a0");
  label(s.fault ? "CHECK INPUT" : result, 320, 126, 36, "#ffcf82");
  label("PLACES", 117, 173);
  label("TRIAL DIGIT", 320, 173);
  label("ROUND", 528, 173);
  for (let i = 0; i < 10; i++) {
    lamp(212 + i * 24, 200, i === trial, 6);
    label(i, 212 + i * 24, 223, 11);
  }
  for (const [x, val, angle] of [
    [117, places, places * 0.27 - 2],
    [528, round ? "RO" : "NRO", round ? 0.65 : -0.65],
  ]) {
    dot(x, 210, 26, "#131815");
    dot(x, 210, 22, "#686d60");
    g.save();
    g.translate(x, 210);
    g.rotate(angle);
    box(-3, -22, 6, 21, "#ffcf82");
    g.restore();
    label(val, x, 259, 15);
  }
  label("DIGITS   " + digits + " / " + (places - 1), 320, 251, 14);
}
function tableActive(s) {
  return (number(memory[24 + s.pc]) & (1n << 35n)) !== 0n;
}
function drawTableDeck(cards) {
  box(25, 18, 590, 258, "#424b43");
  label("FUNCTION TABLES    /    OUTPUT TRAY", 320, 49, 16);
  const recent = cards.slice(-3);
  for (let i = 0; i < 3; i++) {
    const left = 42 + 188 * i;
    box(left, 68, 178, 184, "#222c28");
    if (!recent[i]) continue;
    const [bank, row, value] = recent[i];
    const paper = "#f1e3be",
      ink = "#453920";
    box(left, 68, 178, 184, paper);
    label("TABLE " + bank, left + 89, 94, 16, ink);
    label("ROW " + row, left + 89, 114, 12, ink);
    box(left + 10, 124, 158, 1, "#bfaa83");
    const digits = String(Math.abs(value)).padStart(6, "0");
    label((value < 0 ? "M " : "P ") + digits, left + 89, 149, 21, ink);
    for (let k = 0; k < 6; k++) {
      const x = left + 27 + k * 25;
      for (let d = 0; d < 10; d++) {
        box(
          x - 6,
          162 + 8 * d,
          12,
          5,
          d === Number(digits[k]) ? "#242d28" : "#e1d1a9",
        );
      }
    }
  }
}
function drawTable(s) {
  const cards = s.cards;
  if (new Set(cards.map(([bank]) => bank[0])).size > 1)
    return drawTableDeck(cards);
  const last = cards.at(-1);
  const stage = number(memory[24 + s.pc]);
  const selection =
    String(1 + Number((stage >> 5n) & 3n)) + (stage & 1n ? "B" : "A");
  box(28, 17, 584, 261, "#414940");
  label("FUNCTION TABLE   /   " + (last?.[0] || selection), 165, 47, 17);
  label("CARDS   " + cards.length, 505, 47, 16, "#ffcd80");
  box(48, 67, 544, 182, "#eee1be");
  label("ROW", 101, 94, 14, "#473923");
  label(last ? last[1] : "—", 101, 138, 30, "#473923");
  label(last && last[2] < 0 ? "M" : "P", 101, 206, 31, "#473923");
  const digits = last ? String(Math.abs(last[2])).padStart(6, "0") : "";
  for (let k = 0; k < 6; k++) {
    const x = 193 + 68 * k;
    label(digits[k] || "·", x, 100, 25, "#3a352b");
    for (let d = 0; d <= 9; d++) {
      if (digits[k] === String(d)) box(x - 9, 111 + 13 * d, 18, 9, "#26332c");
      else label(d, x, 119 + 13 * d, 11, "#8b805f");
    }
  }
  label("LAST OUTPUT    /    SIX DECIMAL PLACES", 320, 268, 12);
}
const tableRows = [[], [], []];
function switchImage() {
  // Three signed bytes per switch keep the six banks inside the HTTP limit.
  const bytes = new Uint8Array(3 * 104 * 2 * 3);
  let k = 0;
  for (const value of tableRows.flat(2)) {
    if (!Number.isInteger(value) || Math.abs(value) > 999999) {
      const field = k / 3;
      $("switchPanel").open = true;
      $("switchUnit").selectedIndex = Math.floor(field / 208);
      $("switchRow").selectedIndex = Math.floor(field / 2) % 104;
      showSetting();
      $(field % 2 ? "bankB" : "bankA").focus();
      return null;
    }
    bytes[k++] = value >> 16;
    bytes[k++] = value >> 8;
    bytes[k++] = value;
  }
  return btoa(String.fromCharCode(...bytes));
}
function currentRow() {
  return tableRows[$("switchUnit").selectedIndex][$("switchRow").selectedIndex];
}
function showSetting() {
  const [a, b] = currentRow();
  const unit = $("switchUnit").selectedIndex;
  put("bankATitle", ["A · squares", "A · 2x + 1", "A · constant 2"][unit]);
  put("bankBTitle", ["B · triangular", "B · x + 1", "B · constant 1"][unit]);
  $("bankA").value = a;
  $("bankB").value = b;
}
function drawReader({ index, size, column, holes, groups }) {
  label(
    "CONSTANT TRANSMITTER    /    CARD " + (index + 1) + " OF " + size,
    320,
    25,
    15,
  );
  box(24, 38, 592, 144, "#e8d5a3");
  for (let i = 0; i < 8; i++) {
    const x = 40 + i * 70;
    label("ABCDEFGH"[i], x + 35, 53, 12, "#523f2a");
    if (i) box(x, 40, 1, 140, "#bda67d");
    const cx = 110 + (i % 4) * 140,
      y = 217 + Math.floor(i / 4) * 45;
    const digits = groups[i].padStart(11, "0");
    box(cx - 65, y - 16, 130, 32, "#131b19");
    lamp(cx - 48, y, column >= 10 * (i + 1), 5);
    label(
      "ABCDEFGH"[i] +
        "  " +
        (digits[0] === "1" ? "M" : "P") +
        " " +
        digits.slice(1),
      cx + 10,
      y + 4,
      11,
      "#ffc467",
    );
  }
  drawHoles(holes, column);
}
function drawHoles(holes, column) {
  for (let r = 0; r < 12; r++) {
    const row = r < 2 ? 12 - r : r - 2,
      y = 62 + 10 * r;
    label(row, 32, y + 3, 9, "#634e31");
    holes.forEach((mask, i) => {
      const x = 43.5 + i * 7;
      if (row !== 12 && mask & (1 << (row === 11 ? 10 : row)))
        box(x - 2, y - 4, 4, 8, "#15201e");
      else if (r >= 2) label(row, x, y + 3, 8, "#957e57");
    });
  }
  if (column < 80) box(40 + column * 7, 38, 6, 144, "#ab3f2877");
}
const printerSources = [
  "MP",
  "13H",
  "13L",
  "14H",
  "14L",
  "15H",
  "15L",
  "16L",
  "17H",
  "17L",
  "18H",
  "18L",
  "19H",
  "19L",
  "20H",
  "20L",
];
function printedGroup(card, i) {
  return card
    .slice(i * 5, i * 5 + 5)
    .map((mask) =>
      mask ? (mask & 1024 ? "−" : "") + Math.log2(mask & 1023) : "·",
    )
    .join("");
}
function drawPrinter(s) {
  const sent = Number((number(s.acc) >> 41n) & 127n);
  const card = s.halted && s.printed.length ? s.printed.at(-1) : s.partialCard;
  const setting = number(memory[24 + s.pc]);
  label("IBM GANG PUNCH    /    " + sent + " OF 80 COLUMNS", 320, 25, 15);
  box(24, 38, 592, 144, "#e8d5a3");
  for (let i = 0; i < 16; i++) {
    const x = 40 + i * 35;
    if (i) box(x, 40, 1, 140, "#bda67d");
    label(i + 1, x + 17, 52, 11, "#523f2a");
    label(printerSources[i], x + 17, 204, 12);
    lamp(x + 17, 224, Boolean(setting & (1n << BigInt(i))), 6);
    if (setting & (1n << BigInt(i + 16))) box(x + 27, 222, 15, 4, "#c69a52");
    label(printedGroup(card, i), x + 17, 253, 10, "#ffc467");
  }
  label("PRINT LAMPS    /    GOLD BARS JOIN GROUPS", 320, 280, 12);
  drawHoles(card, sent < 80 ? 79 - sent : 80);
}
function printerMask(name, count) {
  let mask = 0;
  for (let i = 0; i < count; i++) if ($(name + i).checked) mask |= 1 << i;
  return mask;
}
let patchState;
if (c.fmt === "patch") {
  $("address").max = 31;
  printerSources.forEach((source, i) => {
    const cell = document.createElement("div");
    cell.innerHTML = "<strong>" + (i + 1) + " · " + source + "</strong>";
    for (const name of ["Print", "Couple"]) {
      if (i === 15 && name === "Couple") continue;
      const key = document.createElement("input");
      key.type = "checkbox";
      key.id = name + i;
      key.defaultChecked = name === "Print" || Boolean(0x552a & (1 << i));
      const label = document.createElement("label");
      label.append(key, name);
      cell.append(label);
    }
    $("printerSwitches").append(cell);
  });
  $("printerExample").onclick = () => {
    for (const key of $("printerSwitches").querySelectorAll("input"))
      key.checked = key.defaultChecked;
    $("stages").value = "J R 13,15,17,19 1\nK R 14,16,18,20 1\nPRINT";
    $("passes").value = 1;
    $("card21").value = -1234500000;
    $("card22").value = 987654321;
    $("inspectAcc").value = "13";
    $("wireForm").requestSubmit();
  };
  $("applyPrinter").onclick = () => $("wireForm").requestSubmit();
  for (let x = -2; x <= 101; x++) {
    tableRows[0].push([x * x, (x * (x + 1)) / 2]);
    tableRows[1].push([2 * x + 1, x + 1]);
    tableRows[2].push([2, 1]);
    $("switchRow").add(new Option(x, x));
  }
  showSetting();
  $("switchRow").onchange = $("switchUnit").onchange = showSetting;
  for (const [i, id] of ["bankA", "bankB"].entries())
    $(id).oninput = () => {
      currentRow()[i] = $(id).valueAsNumber;
    };
  $("scanForm").onsubmit = (e) => {
    e.preventDefault();
    const source = "TABLE " + $("switchUnit").value + " " + $("scanBank").value;
    $("stages").value = source + " -2 96\n" + source + " PAIR 8";
    $("passes").value = 1;
    $("inspectAcc").value = "2";
    $("wireForm").requestSubmit();
  };
  $("compareTables").onclick = () => {
    if (!$("scanForm").reportValidity()) return;
    $("switchRow").value = "2";
    showSetting();
    $("stages").value = [1, 2, 3]
      .map(
        (unit) =>
          "TABLE " + unit + " " + $("scanBank").value + " " + (3 - unit) + " 1",
      )
      .join("\n");
    $("passes").value = 1;
    $("inspectAcc").value = "2";
    $("wireForm").requestSubmit();
  };
  $("eniac").hidden = $("patchLesson").hidden = false;
  for (let i = 1; i <= 20; i++) $("inspectAcc").add(new Option(i, i));
  $("inspectAcc").value = "2";
  $("inspectAcc").onchange = () => {
    if (patchState) updatePatch(patchState);
  };
  $("fullDeck").onclick = () => request("MULTIPLIER_DECK");
  $("multiplierForm").onsubmit = (e) => {
    e.preventDefault();
    request("MULTIPLIER", { card: $("multiplierCard").valueAsNumber });
  };
  $("divideOp").onchange = () => {
    const root = $("divideOp").value === "ROOT";
    $("denLabel").hidden = root;
    $("divD").disabled = root;
    put("divLabel", root ? "Radicand" : "Numerator");
  };
  $("divideForm").onsubmit = (e) => {
    e.preventDefault();
    request("DIVIDER", {
      operation: $("divideOp").value,
      numerator: Math.round($("divN").valueAsNumber * 1e9),
      denominator: Math.round($("divD").valueAsNumber * 1e9),
      places: Number($("divPlaces").value),
      rounding: $("divRound").value,
    });
  };
  $("testDeck").onclick = () => {
    $("eniacHopper").value = Array.from({ length: 8 }, (_, i) =>
      Array.from({ length: 8 }, (_, j) =>
        Math.floor(j / 2) === i % 4
          ? i < 4
            ? "9999999999"
            : "-9999999999"
          : "-",
      ).join(" "),
    ).join("\n");
    $("feedDeck").click();
  };
  $("feedDeck").onclick = () => {
    $("stages").value = "READ\nUNLOAD";
    $("passes").value = $("eniacHopper").value.trim().split(/\r?\n/).length;
    $("inspectAcc").value = "7";
    $("wireForm").requestSubmit();
  };
  $("firstCard").onclick = () => request("CHECKPOINT");
  $("wireForm").onsubmit = (e) => {
    e.preventDefault();
    const hasTable = /^\s*TABLE\s/im.test($("stages").value);
    const image = hasTable ? switchImage() : undefined;
    if (hasTable && !image)
      return put(
        "error",
        "Enter a signed integer of up to six digits in every table row.",
      );
    request("PATCH", {
      stages: $("stages").value,
      printMask: printerMask("Print", 16),
      coupling: printerMask("Couple", 15),
      hopper: /^\s*READ\s*$/im.test($("stages").value)
        ? $("eniacHopper").value
        : undefined,
      switchImage: image,
      passes: $("passes").valueAsNumber,
      card21: $("card21").valueAsNumber,
      card22: $("card22").valueAsNumber,
    });
  };
}
function updatePatch(s) {
  patchState = s;
  const index = Number($("inspectAcc").value);
  const value = Number(memory[index]);
  $("watch").firstChild.data = "Acc. " + index;
  put("answer", value >= 1e10 ? value - 2e10 : value);
  showProducts(s);
  $("cardTray").hidden = !s.printed.length;
  put("trayCount", "Output cards · " + s.printed.length);
  put(
    "cardRows",
    s.printed
      .map(
        (card, i) =>
          String(i + 1).padStart(3, "0") +
          "   " +
          printerSources.map((_, j) => printedGroup(card, j)).join(" "),
      )
      .reverse()
      .join("\n"),
  );
  const mul = multiplierActive(s) || punching(s);
  $("productPanel").hidden = !mul;
  $("tableDeck").hidden = !s.cards.length;
  put(
    "tableDeck",
    s.cards
      .map(
        ([bank, row, value], i) =>
          String(i + 1).padStart(3) +
          "   " +
          bank +
          "  " +
          String(row).padStart(4) +
          "   " +
          String(value).padStart(7),
      )
      .join("\n"),
  );
  put("divResult", "");
  if (printing(s)) {
    put("kind", "Printer · PX-12");
    put("task", "Read the punched result");
    put(
      "lesson",
      "Each lamp enables five columns. A gold bar couples neighbors. A hole above the digits marks minus. Step works from the units end so carries travel left.",
    );
    draw(s);
    return;
  }
  if (s.reader) {
    put(
      "kind",
      "Reader · " + s.reader.done + " of " + s.reader.size + " cards read",
    );
    put("task", "Inspect the transmitter");
    put(
      "lesson",
      "Step reads one column. Each lamp marks a complete group. UNLOAD copies A–H to counters 1–8. Select a counter below to see its signed value.",
    );
    if (s.fault)
      put("error", "Check the deck length, punches and order of READ stages.");
    draw(s);
    return;
  }
  if (dividerActive(s)) {
    const { root, result } = dividerState(s);
    put("kind", "Operating manual · §2.5");
    put("task", root ? "Extract a square root" : "Build the quotient");
    put(
      "lesson",
      root
        ? "Step to watch the trial digit grow. Run to finish. Accumulator 5 holds twice the root in billionths. The panel shows the root itself."
        : "Step through trial subtractions or Run to finish. Accumulator 2 stores billionths. Places includes the leading guard position.",
    );
    put("divResult", s.fault ? "Invalid inputs" : result);
    if (s.fault)
      put(
        "error",
        root
          ? "Choose a nonnegative fraction below one."
          : "Use a nonzero denominator and a smaller numerator in absolute value.",
      );
    draw(s);
    return;
  }
  if (tableActive(s)) {
    const scan = memory[24] && ((number(memory[24]) >> 26n) & 127n) === 96n;
    put("kind", scan ? "Operating manual · §2.4" : "Operator table program");
    put("task", "Read the switch settings");
    put(
      "lesson",
      "Each step reads one row into accumulator 2. The tray shows up to three recent cards. Open Function tables for the full sequence.",
    );
    if (s.fault) put("error", "Check the table stage settings.");
    draw(s);
    return;
  }
  if (mul) {
    put("kind", "Operating manual · §2.3");
    put("task", "Build a twenty-digit product");
    put(
      "lesson",
      "Step advances one multiplier digit. The upper pair collects tens and the lower pair collects units. After ten digits, one more step combines both pairs. Run finishes the calculation.",
    );
    if (punching(s)) {
      put("kind", "Output tray · " + s.products.length + " cards");
      put("task", "Inspect the product cards");
      put(
        "lesson",
        "Read the signed product across 11 and 12. Newest card first. Scroll down to compare earlier cards. The last two transfers send ten digits each.",
      );
    }
    const high = BigInt(memory[11]);
    const signed = high >= 10000000000n ? high - 20000000000n : high;
    const value = signed * 10000000000n + BigInt(memory[12]);
    put(
      "product",
      s.fault
        ? "Fault"
        : punching(s) || ((number(s.acc) >> 41n) & 127n) === 11n
          ? value.toString()
          : "In progress",
    );
    if (s.fault) put("error", "Check multiplier wiring and product range.");
    draw(s);
    return;
  }
  const original = Object.entries(c.image).every(([a, v]) => memory[a] === v);
  put("kind", original ? "Operating manual · §2.2" : "Operator wiring");
  put("task", original ? c.task : "Follow the broadcast");
  put(
    "lesson",
    original
      ? c.lesson
      : "Step sends one number to every lit socket. A adds and S subtracts. Select a receiving accumulator to watch its value. Reset restores the manual test.",
  );
  if (s.fault)
    put(
      "error",
      "Check the sender, receivers and repetition count for stage " + s.pc,
    );
  draw(s);
}
function render(s) {
  if (c.tape) {
    put("frames", s.frames + " / " + s.length);
    put("roll", s.paper || "No output yet");
    if (s.fault)
      put(
        "error",
        "Check the tape and order at line " +
          s.pc +
          ". Mount again to restart.",
      );
  }
  running = s.running;
  put(
    "status",
    s.fault ? "Fault" : s.halted ? "Stopped" : running ? "Running" : "Ready",
  );
  put("run", running ? "Pause" : "Run");
  $("run").disabled = !!(s.halted || s.fault);
  $("step").disabled = running || $("run").disabled;
  put("pc", s.pc);
  put("count", s.cycles.toLocaleString("en-US"));
  if (s.memory) {
    memory = s.memory;
    select();
    const deckLoaded = c.deck && memory[0] === "1000";
    const watch = deckLoaded ? 28 : c.watch;
    if (c.deck) {
      $("watch").firstChild.data = "Line " + watch;
      put("kind", deckLoaded ? "Adapted SOAP example" : "Practice program");
      put("task", deckLoaded ? "Punch a table" : c.task);
      put(
        "lesson",
        deckLoaded
          ? "Each card gives x and 2x² + 3x + 4. Read the two groups of ten columns. After 100 cards the last pair should be 100 and 20,304. Reset returns to drum scheduling."
          : c.lesson,
      );
    }
    let answer = format(s.watched ?? memory[watch]);
    if (c.fmt === "paging") {
      const original = memory[5] === c.image[8];
      $("watch").firstChild.data = original ? "B6" : "Line " + watch;
      if (original) answer = String(number(s.acc) & 0xffffffn);
      put("kind", original ? "Chilton loop" : "Chilton loop · extended");
      put(
        "lesson",
        original
          ? "Run the six orders. B3 counts down from five. Order 4 jumps back to 2 until B3 reaches zero. Read the sum in B6. Reset restores the two-page exercise."
          : c.lesson,
      );
    }
    if (c.fmt === "film") {
      const sample = memory
        .slice(64, 78)
        .every((v, i) => v === c.image[64 + i]);
      put("kind", sample ? "Rojas · 1997 reconstruction" : "Operator film");
      put("task", sample ? c.task : "Read your strip");
      put(
        "lesson",
        sample
          ? c.lesson
          : "Step through each punched row. At KEY enter a decimal number, then press Run. OUT displays R1 and stops the reader. Reset restores the polynomial.",
      );
      const input = !!(number(s.acc) & (1n << 45n));
      $("keyboard").hidden = !input;
      $("advance").hidden =
        !s.halted || input || s.pc >= 61 || memory[65 + s.pc] === "0";
      if (input) put("status", "Awaiting input");
      if (s.fault)
        put("error", "Invalid film row or undefined arithmetic at row " + s.pc);
      answer = zNumber(Number(number(memory[127])));
      $("rows").value = memory
        .slice(64, 126)
        .map((v) => v.padStart(2, "0"))
        .join(" ")
        .replace(/( 00)+$/, "")
        .toUpperCase();
    }
    if (["listing", "writer"].includes(c.fmt)) {
      put("roll", s.paper || "Awaiting output");
      answer = s.paper.split("\n").length - 1;
    }
    put("answer", answer);
    $("memory").replaceChildren(
      ...memory.map((word, i) => {
        const button = document.createElement("button");
        button.textContent = i + " · " + word.toUpperCase();
        button.onclick = () => {
          $("address").value = i;
          select();
          $("word").focus();
        };
        return button;
      }),
    );
  }
  if (c.deck) {
    put("cards", s.cards.length);
    put(
      "stack",
      s.cards.map((row) => row.join("   ")).join("\n") || "No cards yet",
    );
  }
  if (c.orders) {
    put("ac", BigInt.asIntN(40, number(s.acc)).toString());
    put("mq", BigInt.asIntN(40, number(s.acc) >> 40n).toString());
    if (s.memory) readPair();
  }
  if (c.fmt === "patch") updatePatch(s);
  else draw(s);
  trace(s.history);
  if (s.runnerError) throw Error(s.runnerError);
  if (running) timer = setTimeout(() => request("STATE"), 100);
}
async function request(action, fields = {}) {
  clearTimeout(timer);
  put("error", "");
  try {
    const r = await fetch("/api/control", {
      method: "POST",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ action, ...fields }),
    });
    const s = await r.json();
    if (!r.ok) throw Error(s.error);
    if (action === "DIVIDER") {
      $("inspectAcc").value = fields.operation === "ROOT" ? "5" : "2";
      $("address").value = 3;
    }
    if (action === "MULTIPLIER" || action === "MULTIPLIER_DECK") {
      $("inspectAcc").value = "11";
      $("address").value = 9;
    }
    if (c.fmt === "patch" && ["RESET", "CHECKPOINT"].includes(action)) {
      $("wireForm").reset();
      $("address").value = 2;
      $("inspectAcc").value = "2";
    }
    if (c.tape && action === "RESET") $("source").value = c.tape.join(" ");
    if (c.deck && ["RESET", "DECK"].includes(action))
      $("address").value = action === "DECK" ? 28 : c.watch;
    if (c.cards && action === "RESET") $("records").value = c.cards.join("\n");
    render(s);
  } catch (e) {
    put("error", e.message);
  }
}
$("run").onclick = () => request("RUN", { value: !running });
$("step").onclick = () => request("STEP");
$("reset").onclick = () => request("RESET");
$("edit").onsubmit = (e) => {
  e.preventDefault();
  request("PUT", {
    address: Number($("address").value),
    word: $("word").value,
  });
};

const g = $("face").getContext("2d");
g.scale(2, 2);
function box(x, y, w, h, color) {
  g.fillStyle = color;
  g.fillRect(x, y, w, h);
}
function dot(x, y, r, color, glow = 0) {
  g.shadowBlur = glow;
  g.shadowColor = color;
  g.fillStyle = color;
  g.beginPath();
  g.arc(x, y, r, 0, 2 * Math.PI);
  g.fill();
  g.shadowBlur = 0;
}
function label(text, x, y, size = 13, color = "#e0d8bb") {
  g.font = size + "px monospace";
  g.fillStyle = color;
  g.textAlign = "center";
  g.fillText(text, x, y);
}
function lamp(x, y, on, r = 7) {
  dot(x, y, r + 3, "#080d0c");
  dot(x, y, r + 1, "#776f59");
  dot(x, y, r, on ? "#ffb33c" : "#3d392f", on ? 18 : 0);
  dot(x - 2, y - 2, r * 0.4, on ? "#fff6be" : "#685e4c");
}
function bank(title, hex, y, n) {
  label(title, 320, y);
  const row = bits(hex, n);
  const pitch = Math.min(33, 555 / n);
  for (let i = 0; i < n; i++) {
    const x = 320 + (i - (n - 1) / 2) * pitch;
    lamp(x, y + 25, row[i] === "1", Math.min(8, pitch * 0.31));
    if ((n - 1 - i) % 4 === 0) label(n - 1 - i, x, y + 50, 11, "#bab8a6");
  }
}
function reels() {
  for (const x of [170, 470]) {
    dot(x, 79, 69, "#090e0d");
    dot(x, 79, 65, "#b8b8a9");
    dot(x, 79, 59, "#888c83");
    for (let i = 0; i < 6; i++) {
      const a = (i * Math.PI) / 3;
      dot(x + 39 * Math.cos(a), 79 + 39 * Math.sin(a), 14, "#392c21");
    }
    dot(x, 79, 20, "#dbd6c1");
    dot(x, 79, 9, "#242620");
  }
}
function wheels(hex, y, n) {
  const pitch = Math.min(40, 548 / n);
  [...hex.padStart(n, "0")].forEach((digit, j) => {
    const x = 320 + (j - (n - 1) / 2) * pitch;
    box(x - pitch / 2 + 1, y - 27, pitch - 2, 49, "#ebe2ca");
    label(digit, x, y + 8, Math.min(30, pitch * 1.1), "#222824");
  });
}
function tube(s) {
  dot(192, 147, 141, "#677268");
  dot(192, 147, 136, "#0a100e");
  dot(192, 147, 126, "#0e3229");
  if (c.fmt === "tube") {
    memory.forEach((word, y) =>
      [...bits(word, 32)].reverse().forEach((b, x) => {
        box(
          106 + x * 5.45,
          69 + y * 5,
          b === "1" ? 4 : 1.5,
          2,
          b === "1" ? "#acffb8" : "#55a782",
        );
      }),
    );
    label("STORE   /   32 × 32", 479, 72);
    label("LINE 27", 479, 135);
    label(format(memory[27]), 479, 184, 42, "#a8f4af");
    label("LOW BIT AT LEFT", 479, 244);
  } else {
    for (let j = -3; j <= 3; j++) {
      const span = Math.sqrt(125 ** 2 - (30 * j) ** 2);
      box(192 - span, 147 + 30 * j, 2 * span, 1, "#265140");
      box(192 + 30 * j, 147 - span, 1, span * 2, "#265140");
    }
    if (c.fmt === "vector") {
      const coord = (v) => (v > 255 ? v - 511 : v);
      for (const [x, y] of s.points)
        dot(192 + 0.87 * coord(x), 147 - 0.87 * coord(y), 1.9, "#adffad", 7);
      if (memory[127] === "1") {
        const pen = Number(number(memory[126]));
        const x = 192 + 0.87 * coord(pen >> 9),
          y = 147 - 0.87 * coord(pen & 511);
        box(x - 7, y, 15, 1, "#ffbc67");
        box(x, y - 7, 1, 15, "#ffbc67");
      }
      label("POINTS DRAWN", 476, 72);
      label(s.points.length, 476, 127, 36, "#adffad");
      label("LIGHT PEN", 476, 184);
      const hit = !!(number(s.acc) & (1n << 19n));
      lamp(476, 211, hit);
      label(hit ? "HIT" : memory[127] === "1" ? "ARMED" : "IDLE", 476, 248);
      return;
    }
    const signed = (w) => (w > 32767 ? w - 65535 : w);
    for (const [x, y] of s.points) {
      dot(192 + signed(x) / 390, 147 - signed(y) / 390, 1.1, "#afffb2", 3);
    }
    label("POINTS DRAWN", 477, 86);
    label(s.points.length, 477, 150, 40, "#a8f4af");
    label("± A × X²", 477, 208, 21);
  }
}
function draw(s) {
  box(0, 0, 640, 295, "#18231f");
  for (const x of [15, 625])
    for (const y of [15, 280]) {
      dot(x, y, 5, "#858776");
      box(x - 4, y, 8, 1, "#2a342e");
    }
  switch (c.fmt) {
    case "listing": {
      box(37, 0, 566, 295, "#fbf7e8");
      for (let y = 4; y < 295; y += 56) box(37, y, 566, 28, "#dce9d6");
      for (let y = 12; y < 295; y += 22)
        for (const x of [49, 591]) dot(x, y, 5, "#24332f");
      label("1403    /    CARD LISTING", 320, 48, 16, "#58765e");
      const lines = s.paper.trimEnd().split("\n").slice(-6);
      lines.forEach((line, i) => {
        g.font = "20px monospace";
        g.fillStyle = "#24332f";
        g.textAlign = "left";
        g.fillText(line, 88, 109 + i * 28, 463);
      });
      break;
    }
    case "writer":
      box(85, 0, 470, 244, "#f5ecd2");
      for (const x of [116, 524]) box(x, 0, 1, 244, "#bd937a");
      s.paper
        .trimEnd()
        .split("\n")
        .slice(-8)
        .forEach((line, i) => label(line, 320, 27 + i * 27, 19, "#36312b"));
      box(58, 233, 524, 14, "#0a0e0d");
      const index1 = Number((number(s.acc) >> 7n) & 0x3ffffn);
      label(
        "X1  " +
          (index1 > 131071 ? index1 - 262143 : index1) +
          "     /     SEQUENCE  66     /     " +
          (number(s.acc) >> 25n ? "CONNECTED" : "DISCONNECTED"),
        320,
        275,
      );
      break;
    case "serial": {
      const phase = Number((number(s.acc) >> 17n) & 15n);
      bank("CIRCULATING SUM", s.acc, 36, 16);
      label("CARRY", 79, 142);
      lamp(79, 177, !!(number(s.acc) & 65536n), 13);
      label("PULSE " + phase, 79, 223);
      // Five successive plugboard rows. The active row follows the counter.
      const start = Math.min(27, Math.max(0, s.pc - 4));
      for (let j = 0; j < 5; j++) {
        const row = start + j;
        const code = Number(number(memory[32 + row]));
        const x = 173 + 98 * j;
        const on = row === s.pc;
        box(x - 44, 118, 88, 133, on ? "#5c5034" : "#25352f");
        label("ROW " + (32 + row), x, 141, 13);
        for (let k = 0; k < 6; k++)
          lamp(x - 30 + k * 12, 163, k === code >> 8, 4);
        label(
          ["STOP", "LOAD", "ADD", "SUB", "STORE", "JNZ"][code >> 8] || "?",
          x,
          198,
          16,
          "#ffca7a",
        );
        if (code) label(String(code & 31), x, 229, 20);
      }
      break;
    }
    case "track": {
      const slot = Number(number(s.acc) >> 44n) & 63;
      dot(158, 147, 125, "#929988");
      dot(158, 147, 119, "#37423f");
      dot(158, 147, 84, "#14221f");
      for (let i = 0; i < 64; i++) {
        const t = ((i - slot) * Math.PI) / 32;
        dot(
          158 + 101 * Math.sin(t),
          147 - 101 * Math.cos(t),
          4,
          i === slot ? "#ffc251" : memory[i] !== "0" ? "#aee8bf" : "#14231e",
        );
      }
      label("SLOT", 158, 127);
      label(slot, 158, 175, 34);
      label("DRUM ACCUMULATOR", 453, 85);
      label(
        (number(s.acc) & ((1n << 44n) - 1n)).toString(),
        453,
        148,
        42,
        "#ffca7a",
      );
      label(number(s.acc) >> 50n ? "WAIT FOR DATA" : "ORDER FETCH", 453, 215);
      break;
    }
    case "paging": {
      const bus = number(s.acc) >> 48n;
      label("DRUM PAGES", 161, 43);
      label("CORE FRAMES", 477, 43);
      for (let i = 0; i < 4; i++) {
        box(69, 61 + 44 * i, 185, 33, "#45504b");
        label("PAGE   0" + i, 161, 83 + i * 44);
      }
      for (let i = 0; i < 2; i++) {
        const valid = bus & (16n << BigInt(i));
        const page = Number(bus >> BigInt(i * 2)) & 3;
        box(383, 61 + i * 82, 187, 70, "#334e45");
        label("FRAME " + i, 477, 85 + i * 82);
        label(
          valid ? "PAGE " + page : "EMPTY",
          477,
          115 + i * 82,
          20,
          "#adffad",
        );
        if (valid) {
          g.beginPath();
          g.moveTo(254, 77 + page * 44);
          g.lineTo(383, 95 + i * 82);
          g.lineWidth = 2;
          g.strokeStyle = "#adffad";
          g.stroke();
        }
      }
      label(
        "B3  " +
          ((number(s.acc) >> 24n) & 0xffffffn) +
          "    B6  " +
          (number(s.acc) & 0xffffffn) +
          "    TRANSFERS  " +
          (bus >> 16n) +
          "     /     WORD   " +
          ((bus >> 6n) & 511n),
        320,
        268,
        16,
      );
      break;
    }
    case "paired":
      bank("B1    /    INDEX", (number(s.acc) >> 48n).toString(16), 38, 15);
      bank("A    /    48 BITS", s.acc, 127, 48);
      label("UPPER ORDER", 168, 221);
      label("LOWER ORDER", 472, 221);
      [...bits(memory[s.pc >> 1] || "0", 48)].forEach((b, j) =>
        lamp(37 + j * 11 + (j >= 24 ? 42 : 0), 249, b === "1", 3),
      );
      break;
    case "vector":
    case "tube":
    case "scope":
      tube(s);
      break;
    case "film": {
      const start = Math.max(0, Math.min(48, s.pc - 13));
      box(26, 20, 588, 162, "#463828");
      for (let j = 0; j < 14; j++) {
        const i = start + j,
          x = 47 + j * 42;
        const code = Number(number(memory[64 + i]));
        box(x - 17, 27, 34, 9, "#c4b593");
        box(x - 17, 166, 34, 9, "#c4b593");
        box(x - 20, 42, 40, 118, i === s.pc ? "#f5cb79" : "#b2915b");
        for (let k = 0; k < 8; k++)
          if (code & (128 >> k)) dot(x, 50 + k * 12, 4.4, "#211f19");
        const name =
          code >= 128
            ? (code >= 192 ? "R" : "S") + (code & 63)
            : {
                72: "×",
                80: "÷",
                88: "√",
                96: "+",
                104: "−",
                112: "KEY",
                120: "OUT",
              }[code];
        label(name || "·", x, 154, 14, "#211f19");
      }
      const state = number(s.acc);
      for (const [x, name, v] of [
        [116, "R1", zNumber(Number(state & 0x3fffffn))],
        [320, "R2", zNumber(Number((state >> 22n) & 0x3fffffn))],
        [524, "DISPLAY", $("answer").textContent],
      ]) {
        box(x - 92, 197, 184, 77, "#19201c");
        label(name, x, 218, 14, "#c7ba99");
        label(v, x, 256, v.length > 9 ? 18 : 28, "#ffca7a");
      }
      break;
    }
    case "ledger":
      box(65, 0, 510, 295, "#e9dfc1");
      label("S H O P   O R D E R S", 320, 44, 19, "#753d2d");
      ["SHOP  01", "SHOP  02", "PACKED", "BALANCE"].forEach((item, i) => {
        box(93, 102 + i * 48, 454, 1, "#aba089");
        label(item, 190, 92 + i * 48, 18, "#343a33");
        label(format(memory[10 + i]), 465, 92 + i * 48, 20, "#343a33");
      });
      break;
    case "printer":
      box(79, 0, 482, 295, "#eee3c7");
      for (let i = 0; i < 15; i++)
        for (const x of [94, 546]) dot(x, 10 + i * 20, 5, "#202c24");
      label("N       SQUARE     DIFFERENCE", 320, 32, 17, "#8b442a");
      (s.paper || "   Awaiting first character")
        .split("\n")
        .slice(-8)
        .forEach((line, j) => label(line, 320, 64 + 29 * j, 21, "#2a3530"));
      break;
    case "tape":
      box(0, 54, 640, 150, "#dec486");
      memory.slice(0, 12).forEach((word, i) => {
        const x = 45 + 50 * i;
        label(i, x, 37);
        dot(x, 137, 4, "#332c20");
        [...bits(word, 5)].forEach((bit, j) => {
          if (bit === "1")
            dot(x, 72 + j * 24 + (j >= 3 ? 12 : 0), 9, "#18231f");
        });
      });
      box(42 + 50 * Math.min(11, s.pc), 46, 5, 166, "#b74229");
      label("FRAMES READ    " + format(s.acc), 320, 256, 21);
      break;
    case "patch": {
      if (printing(s)) {
        drawPrinter(s);
        break;
      }
      if (s.reader) {
        drawReader(s.reader);
        break;
      }
      if (dividerActive(s)) {
        drawDivider(s);
        break;
      }
      if (tableActive(s)) {
        drawTable(s);
        break;
      }
      if (multiplierActive(s) || punching(s)) {
        drawMultiplier(s);
        break;
      }
      const index = Number($("inspectAcc").value);
      const digits = memory[index].padStart(11, "0");
      const stage = Number(number(memory[24 + s.pc]));
      const source = (stage >> 20) & 31;
      const sender =
        source >= 23
          ? "GROUP " + "ABCDEFGH"[source - 23]
          : source > 20
            ? "CARD " + (source - 20)
            : "ACC. " + source;
      const sent = Number(number(s.acc) >> 41n) & 127;
      const pass = Number((number(s.acc) >> 48n) & 127n) + 1;
      box(28, 16, 356, 262, "#38423e");
      label("ACCUMULATOR   " + String(index).padStart(2, "0"), 206, 42, 16);
      box(43, 54, 326, 169, "#1b2422");
      for (let d = 0; d < 10; d++) {
        const y = 68 + 15.6 * (9 - d);
        label(d, 61, y + 4, 12);
        for (let k = 0; k < 10; k++) {
          const on = Number(digits[k + 1]) === d;
          const x = 86 + k * 28 + (k >= 5 ? 9 : 0);
          dot(x, y, 6.6, "#0a100d");
          dot(x, y, 4.5, on ? "#ffbb56" : "#54483b", on ? 10 : 0);
        }
      }
      label(
        (digits[0] === "1" ? "M" : "P") +
          "  " +
          digits.slice(1, 6) +
          "  " +
          digits.slice(6),
        206,
        259,
        25,
        "#ffcd80",
      );
      box(397, 16, 215, 262, "#45483f");
      label("PROGRAM   /   " + s.pc, 505, 42, 15);
      box(409, 55, 190, 39, "#202821");
      label(
        sender +
          "   " +
          (number(memory[24 + s.pc]) & (1n << 39n)
            ? "R"
            : stage & (1 << 25)
              ? "S"
              : "A"),
        504,
        81,
        19,
        "#ffcf82",
      );
      label(
        "PASS " +
          pass +
          "   " +
          sent +
          " / " +
          (Math.floor(stage / 2 ** 26) % 128),
        505,
        117,
        14,
      );
      label("RECEIVERS", 505, 148, 13);
      for (let j = 0; j < 20; j++) {
        const x = 428 + (j % 5) * 38,
          y = 170 + Math.floor(j / 5) * 28;
        const on = stage & (1 << j);
        dot(x, y, 12, j + 1 === index ? "#f9e2b1" : "#222924");
        dot(x, y, 10, on ? "#c2783e" : "#313932");
        label(j + 1, x, y + 4, 12, on ? "#fff8e7" : "#b7b4a9");
      }
      break;
    }
    case "decimal":
    case "drum":
      if (c.deck && s.cards.length) {
        const card = s.cards.at(-1);
        box(38, 26, 564, 243, "#e9d9ac");
        label(
          "CARD  " + s.cards.length + "    /    NUMERIC FIELDS  01 – 20",
          320,
          54,
          15,
          "#664931",
        );
        [...card.join("")].forEach((digit, i) => {
          const x = 67 + i * 25 + (i >= 10 ? 30 : 0);
          label(digit, x, 85, 20, "#382f22");
          for (let d = 0; d <= 9; d++) {
            const y = 108 + d * 15;
            if (d === Number(digit)) box(x - 5, y - 9, 10, 13, "#18231f");
            else label(d, x, y, 11, "#8c754c");
          }
        });
        break;
      }
      if (c.id === "univac_i") reels();
      else if (c.fmt === "drum") {
        label("DRUM   /   50 WORD TIMES", 320, 43);
        for (let i = 0; i < 50; i++)
          box(
            48 + 11 * i,
            74,
            7,
            i % 5 === 0 ? 53 : 36,
            i === s.cycles % 50 ? "#ffbb50" : "#858e78",
          );
      } else {
        label("SENDING COUNTERS   /   01 + 02", 320, 47);
        label(memory[65] + "      +      " + memory[66], 320, 106, 34);
      }
      label("DECIMAL REGISTER", 320, 178);
      wheels(s.acc.slice(-c.width / 4), 229, c.width / 4);
      break;
    case "bline":
      for (const [i, reg] of ["B", "A"].entries()) {
        const x = 166 + 308 * i;
        dot(x, 146, 126, "#6f7769");
        dot(x, 146, 120, "#0a100e");
        dot(x, 146, 109, "#0e3229");
        const raw = number(s.acc);
        const value = i ? raw & ((1n << 40n) - 1n) : raw >> 40n;
        label(reg + "  REGISTER", x, 95, 16, "#9dd88d");
        [...bits(value.toString(16), i ? 40 : 10)]
          .reverse()
          .forEach((bit, j) => {
            box(
              x - 79 + (j % 20) * 8,
              135 + Math.floor(j / 20) * 16,
              bit === "1" ? 6 : 2,
              4,
              "#9cfcac",
            );
          });
        label(value.toString(), x, 202, 25, "#9cfcac");
      }
      break;
    case "four":
      label("SOURCE I       SOURCE II       RESULT         NEXT", 320, 39, 16);
      [0, 3].forEach((loc, row) => {
        const value = number(memory[loc]);
        label(loc, 42, 84 + row * 56, 18, "#ffcf79");
        for (let j = 0; j < 4; j++) {
          const x = 75 + j * 141,
            y = 57 + row * 56;
          box(x, y, 127, 42, "#0c1511");
          label(
            String(Number((value >> BigInt(30 - 10 * j)) & 1023n)).padStart(
              4,
              "0",
            ),
            x + 64,
            y + 29,
            23,
          );
        }
      });
      bank("ARITHMETIC OUTPUT", s.acc, 201, 44);
      break;
    case "indexed":
      bank("INSTRUCTION COUNTER", s.pc.toString(16), 35, 15);
      bank("ACCUMULATOR", s.acc, 122, 36);
      [1, 2, 4].forEach((tag, j) => {
        const x = 120 + j * 200;
        label("INDEX " + tag, x, 207);
        const xr = number(s.acc) >> BigInt(36 + 15 * j);
        [...bits(xr.toString(16), 15)].forEach((b, i) =>
          lamp(x - 84 + i * 12, 237, b === "1", 3),
        );
      });
      break;
    default:
      if (c.orders)
        bank(
          "MULTIPLIER / QUOTIENT",
          (number(s.acc) >> 40n).toString(16),
          35,
          40,
        );
      else bank("ORDER", s.pc.toString(16), 35, 12);
      bank("ACCUMULATOR", s.acc, 122, c.width);
      if (c.id === "ias_machine") {
        label("INSTRUCTION PAIR   /   WORD " + (s.pc >> 1), 320, 210);
        const halves = bits(memory[s.pc >> 1] || "0", 40);
        for (let i = 0; i < 40; i++)
          lamp(50 + i * 13 + (i >= 20 ? 32 : 0), 238, halves[i] === "1", 4);
        label(
          s.pc % 2 ? "RIGHT" : "LEFT",
          s.pc % 2 ? 463 : 175,
          271,
          12,
          "#ffbe66",
        );
      } else bank("STORE   /   " + c.watch, memory[c.watch], 210, c.width);
  }
}
function trace(rows) {
  const ctx = $("wave").getContext("2d");
  const w = $("wave").clientWidth,
    h = $("wave").clientHeight;
  ctx.setTransform(2100 / w, 0, 0, 204 / h, 0, 0);
  ctx.clearRect(0, 0, w, h);
  put("length", rows.length + " steps captured");
  const dx = (w - 100) / Math.max(1, rows.length);
  const film = c.fmt === "film";
  const divider = c.fmt === "patch" && dividerActive(patchState);
  const labels = divider
    ? ["Busy", "Trial bit 0", "Trial bit 1", "Stop"]
    : film
      ? ["Row bit 0", "R1 held", "R2 ≠ 0", "Stop"]
      : ["Order 0", "Display 0", "Display 1", "Stop"];
  labels.forEach((name, j) => {
    const y = ((j + 1) * h) / 4 - 5;
    ctx.font = "12px monospace";
    ctx.fillStyle = "#eedfc3";
    ctx.fillText(name, 13, y - 2);
    ctx.beginPath();
    rows.forEach(([pc, word, stop], i) => {
      const bit = divider
        ? [68n, 64n, 65n]
            .map((shift) => Number((number(word) >> shift) & 1n))
            .concat(stop)[j]
        : [
            pc % 2,
            Number((number(word) >> (film ? 44n : 0n)) & 1n),
            film
              ? Number(((number(word) >> 36n) & 127n) !== 64n)
              : Number((number(word) >> 1n) & 1n),
            stop,
          ][j];
      const x = 90 + i * dx;
      ctx.fillStyle = "#ffffff16";
      ctx.fillRect(x, 0, 1, h);
      ctx.lineTo(x, y - bit * 13);
      ctx.lineTo(x + dx, y - bit * 13);
    });
    ctx.lineWidth = 1.8;
    ctx.strokeStyle = j === 3 ? "#ffbb63" : "#99dec2";
    ctx.stroke();
  });
}
await request("STATE");
