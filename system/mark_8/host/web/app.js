// Mark-8 front-panel presentation and input only.
//
// This file never executes 8008 instructions, decodes opcodes or emulates
// memory or peripherals. It renders the LED/switch state returned by the RTL
// simulation and forwards switch positions and momentary button presses.
"use strict";

const $ = (id) => document.getElementById(id);
const BIT_LABELS = ["D7", "D6", "D5", "D4", "D3", "D2", "D1", "D0"];

let state = null;
let busy = false;
let srLocal = null;

function oct(value, digits) {
  return (value >>> 0).toString(8).padStart(digits, "0");
}
function hex(value, digits) {
  return (value >>> 0).toString(16).toUpperCase().padStart(digits, "0");
}
function bit(value, index) {
  return (value >> index) & 1;
}

// ---------------------------------------------------------------- construction
const ledGroups = {};
for (const row of ["hi", "lo", "mem", "out"]) {
  const holder = $("led-" + row);
  ledGroups[row] = [];
  for (let i = 7; i >= 0; i--) {
    const led = document.createElement("div");
    led.className = "led";
    const label = document.createElement("span");
    label.textContent = BIT_LABELS[7 - i];
    led.appendChild(label);
    holder.appendChild(led);
    ledGroups[row].push(led);
  }
}

const srInputs = [];
for (let i = 7; i >= 0; i--) {
  const wrap = document.createElement("div");
  wrap.className = "switch-bit";
  const input = document.createElement("input");
  input.type = "checkbox";
  input.id = "sr" + i;
  const label = document.createElement("label");
  label.htmlFor = input.id;
  const name = document.createElement("span");
  name.textContent = BIT_LABELS[7 - i];
  wrap.append(input, label, name);
  $("sr-switches").appendChild(wrap);
  srInputs.push(input);
  input.addEventListener("change", () => {
    let value = 0;
    srInputs.forEach((box, n) => { if (box.checked) value |= 1 << (7 - n); });
    srLocal = value;
    $("sr-value").textContent = oct(value, 3);
    $("sr-hex").textContent = hex(value, 2);
    send({ action: "SR", value });
  });
}

function renderLedGroup(row, value) {
  ledGroups[row].forEach((led, n) => {
    led.classList.toggle("on", bit(value, 7 - n) === 1);
  });
}

function renderSwitches(value) {
  if (srLocal !== null) return;
  srInputs.forEach((box, n) => { box.checked = bit(value, 7 - n) === 1; });
  $("sr-value").textContent = oct(value, 3);
  $("sr-hex").textContent = hex(value, 2);
}

// ------------------------------------------------------------------ transport
async function request(path, body) {
  const options = body === undefined ? {} : {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify(body),
  };
  const response = await fetch(path, options);
  const data = await response.json();
  if (!response.ok || data.error) throw new Error(data.error || response.statusText);
  return data;
}

function send(body) {
  if (busy) return;
  busy = true;
  request("/api/control", body)
    .then((data) => { srLocal = null; applyState(data); })
    .catch((error) => log("ERROR " + error.message))
    .finally(() => { busy = false; });
}

async function poll() {
  if (busy) return;
  busy = true;
  try {
    const data = await request("/api/state");
    applyState(data);
  } catch (error) {
    log("ERROR " + error.message);
  } finally {
    busy = false;
  }
}

// ----------------------------------------------------------------------- state
function applyState(next) {
  state = next;
  renderSwitches(next.sr);
  renderLedGroup("hi", next.hi);
  renderLedGroup("lo", next.lo);
  renderLedGroup("mem", next.memoryData);
  renderLedGroup("out", next.out0);
  $("mode-jam").checked = next.jam;
  $("mode-run").checked = next.runMode;
  $("st-pc").textContent = oct(next.pc, 5);
  $("st-a").textContent = oct(next.a, 3);
  const f = next.flags;
  $("st-flags").textContent =
    (f & 8 ? "C" : "-") + (f & 4 ? "Z" : "-") + (f & 2 ? "S" : "-") + (f & 1 ? "P" : "-");
  $("st-cycles").textContent = next.cycles;
  $("st-instr").textContent = next.instructions;
  $("st-out").textContent = next.lastOutPort + " / " + oct(next.lastOutData, 3);
  const status = next.halted ? "HALTED"
    : next.running ? "RUNNING"
    : next.parked ? "PARKED / STEP MODE" : "READY";
  $("status").textContent = status;
  $("power-led").style.opacity = "1";
  $("btn-run").classList.toggle("active", next.running);
  $("mem-now").textContent =
    "AT " + oct(next.address, 5) + " OCT (" + hex(next.address, 4) + " HEX)  " +
    next.memory.map((v) => oct(v, 3)).join(" ");
  if (document.activeElement !== $("inport0")) $("inport0").value = oct(next.inport0, 3);
  if (document.activeElement !== $("inport1")) $("inport1").value = oct(next.inport1, 3);
}

function log(message) {
  const el = $("log");
  const line = new Date().toLocaleTimeString() + "  " + message;
  el.textContent = (line + "\n" + el.textContent).split("\n").slice(0, 80).join("\n");
}

// -------------------------------------------------------------------- controls
function mode(jam, run) {
  return request("/api/control", { action: "MODE", jam, run });
}

async function manual(name) {
  try {
    if (!state || !state.jam || state.runMode) await mode(true, false);
    srLocal = null;
    applyState(await request("/api/control", { action: name }));
    log(name + "  address " + oct(state.address, 5));
  } catch (error) { log("ERROR " + error.message); }
}

async function interrupt() {
  try {
    await mode(false, state ? state.runMode : false);
    applyState(await request("/api/control", { action: "INTERRUPT" }));
    log("INTERRUPT with switch register " + oct(state.sr, 3));
  } catch (error) { log("ERROR " + error.message); }
}

async function singleStep() {
  try {
    if (!state || state.runMode) await mode(state ? state.jam : false, false);
    applyState(await request("/api/control", { action: "STEP" }));
    log("SINGLE STEP  cycle " + state.cycles);
  } catch (error) { log("ERROR " + error.message); }
}

async function run() {
  try {
    await mode(state ? state.jam : false, true);
    applyState(await request("/api/control", { action: "RUN" }));
    log("RUN");
  } catch (error) { log("ERROR " + error.message); }
}

async function pause() {
  try {
    await mode(state ? state.jam : false, false);
    applyState(await request("/api/control", { action: "PAUSE" }));
    log("PAUSE");
  } catch (error) { log("ERROR " + error.message); }
}

async function init() {
  try {
    applyState(await request("/api/control", { action: "RESET" }));
    log("INIT / reset");
  } catch (error) { log("ERROR " + error.message); }
}

$("btn-lah").addEventListener("click", () => manual("LAH"));
$("btn-lal").addEventListener("click", () => manual("LAL"));
$("btn-deposit").addEventListener("click", () => manual("DEPOSIT"));
$("btn-examine").addEventListener("click", () => manual("EXAMINE"));
$("btn-interrupt").addEventListener("click", interrupt);
$("btn-step").addEventListener("click", singleStep);
$("btn-run").addEventListener("click", run);
$("btn-pause").addEventListener("click", pause);
$("btn-init").addEventListener("click", init);

$("mode-jam").addEventListener("change", (event) => {
  if (!state) return;
  send({ action: "MODE", jam: event.target.checked, run: state.runMode });
});
$("mode-run").addEventListener("change", (event) => {
  if (!state) return;
  send({ action: "MODE", jam: state.jam, run: event.target.checked });
});
for (const [id, port] of [["inport0", 0], ["inport1", 1]]) {
  $(id).addEventListener("change", (event) => {
    const value = parseInt(event.target.value || "0", 8);
    if (Number.isNaN(value) || value < 0 || value > 255) {
      log("ERROR input port value must be 0-377 octal");
      return;
    }
    send({ action: "INPORT", port, value });
  });
}

// -------------------------------------------------------------- program loader
function parseBlock(text, base) {
  const lines = [];
  for (const raw of text.split(/\r?\n/)) {
    const line = raw.replace(/[;/].*$/, "").trim();
    if (!line) continue;
    const match = line.match(/^([0-9A-Fa-f]+):\s*(.*)$/);
    const address = match ? parseInt(match[1], base) : null;
    const rest = match ? match[2] : line;
    const bytes = rest.split(/[\s,]+/).filter(Boolean).map((token) => {
      const value = parseInt(token, base);
      if (Number.isNaN(value) || value < 0 || value > 255) {
        throw new Error("bad byte: " + token);
      }
      return value;
    });
    if (bytes.length) lines.push({ address, bytes });
  }
  return lines;
}

async function loadProgram() {
  try {
    const base = parseInt($("load-base").value, 10);
    const defaultAddress = parseInt($("load-address").value || "0", base);
    const blocks = parseBlock($("load-text").value, base);
    if (!blocks.length) throw new Error("no bytes to load");
    let address = defaultAddress;
    for (const block of blocks) {
      if (block.address !== null) address = block.address;
      if (!Number.isInteger(address) || address < 0 || address > 0x3FFF)
        throw new Error("address out of range");
      await request("/api/load", { address, bytes: block.bytes });
      address += block.bytes.length;
    }
    srLocal = null;
    applyState(await request("/api/state"));
    log("LOADED " + blocks.reduce((n, b) => n + b.bytes.length, 0) + " bytes");
  } catch (error) { log("ERROR " + error.message); }
}

$("btn-load").addEventListener("click", loadProgram);
$("btn-example-io").addEventListener("click", () => {
  $("load-address").value = "0000";
  $("load-base").value = "8";
  $("load-text").value =
    "/ I/O and HALT demo: INP 0, OUT 8 (panel port 0), HLT, JMP 0\n" +
    "0000: 101 121 000 104 000 000\n";
});
$("btn-example-counter").addEventListener("click", () => {
  $("load-address").value = "0000";
  $("load-base").value = "8";
  $("load-text").value =
    "/ Binary counter on output port 0: INB, LAB, OUT 8, JMP 0\n" +
    "0000: 010 301 121 104 000 000\n";
});

// ------------------------------------------------------------- memory inspector
async function readMemory() {
  try {
    const start = parseInt($("mem-start").value || "0", 8);
    if (Number.isNaN(start) || start < 0 || start > 0x3FFF)
      throw new Error("address out of range");
    const data = await request(`/api/memory?start=${start}&count=256`);
    const rows = [];
    for (let row = 0; row < 16; row++) {
      const addr = start + row * 16;
      const cells = data.memory.slice(row * 16, row * 16 + 16).map((v) => oct(v, 3));
      rows.push(oct(addr & 0x3FFF, 5) + ": " + cells.join(" "));
    }
    $("mem-dump").textContent = rows.join("\n");
  } catch (error) { log("ERROR " + error.message); }
}
$("btn-mem").addEventListener("click", readMemory);

setInterval(poll, 250);
poll();
readMemory();
