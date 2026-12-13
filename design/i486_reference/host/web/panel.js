const byId = (id) => document.getElementById(id);
const runButton = byId("run");
const stepButton = byId("step");
const resetButton = byId("reset");
const position = byId("position");
const speed = byId("speed");
const terminal = byId("terminal");
const tabs = [...document.querySelectorAll("[data-view]")];
const registerNames = ["EAX", "EBX", "ECX", "EDX", "ESI", "EDI", "EBP", "ESP"];
const flagBits = [["CF", 0], ["PF", 2], ["AF", 4], ["ZF", 6], ["SF", 7],
  ["IF", 9], ["DF", 10], ["OF", 11]];

let snapshots = [];
let transfers = [];
let cursor = 0;
let playing = false;
let interval;
let view = "instructions";

const hex = (value, digits = 8) => value.toString(16).toUpperCase().padStart(digits, "0");
const address = (value) => "0x" + hex(value);

function element(tag, content, className) {
  const node = document.createElement(tag);
  if (content !== undefined) node.textContent = content;
  if (className) node.className = className;
  return node;
}

const registerNodes = registerNames.map((name) => {
  const card = element("div");
  card.append(element("dt", name), element("dd", "—"));
  byId("registers").append(card);
  return card;
});

const flagNodes = flagBits.map(([name]) => {
  const node = element("span", name);
  byId("flags").append(node);
  return node;
});

function setStatus(state, label) {
  const status = byId("status");
  if (status.dataset.state !== state) {
    status.dataset.state = state;
    status.lastElementChild.textContent = label;
  }
}

function table(headers, rows) {
  const result = element("table", undefined, "log");
  const heading = result.createTHead().insertRow();
  for (const header of headers) {
    const cell = element("th", header);
    cell.scope = "col";
    heading.append(cell);
  }
  const body = result.createTBody();
  rows.forEach((values, index) => {
    const row = body.insertRow();
    row.classList.toggle("focus", index === rows.length - 1);
    for (const value of values) row.insertCell().textContent = value;
  });
  return result;
}

function renderTrace(state) {
  if (!state.step) {
    terminal.replaceChildren(
      element("div", "486 reference reset diagnostics", "terminal-title"),
      element("div", "> RESET released", "terminal-muted"),
      element("div", "> Reset vector FFFFFFF0 · CS:F000 / IP:FFF0", "terminal-muted"),
      element("div", "> Waiting to run the first instruction", "terminal-prompt"),
    );
    terminal.lastElementChild.append(element("span", undefined, "cursor"));
  } else if (view === "instructions") {
    const rows = snapshots.slice(Math.max(1, cursor - 7), cursor + 1).map((snapshot) => [
      String(snapshot.step).padStart(2, "0"), hex(snapshot.previousIp, 4),
      snapshot.instruction || "—", String(snapshot.clock),
    ]);
    terminal.replaceChildren(table(["#", "IP", "INSTRUCTION", "CLOCK"], rows));
  } else {
    const rows = transfers.slice(Math.max(0, state.busCount - 8), state.busCount).map((event) => [
      String(event.clock), event.kind + (event.locked ? " · LOCK" : ""),
      address(event.address), hex(event.data), event.lanes.toString(2).padStart(4, "0"),
    ]);
    terminal.replaceChildren(table(["CLOCK", "CYCLE", "ADDRESS", "DATA", "BE"], rows));
  }
  terminal.scrollTop = 0;
  byId("trace-count").textContent =
    state.busCount + " bus transfers · " + state.clock + " clocks";
}

function render() {
  if (!snapshots.length) return;
  const state = snapshots[cursor];
  const previous = snapshots[Math.max(0, cursor - 1)].registers;
  const regs = state.registers;
  const last = snapshots.length - 1;
  if (playing) setStatus("running", "Running");
  else if (state.halted) setStatus("halted", "Halted");
  else if (cursor) setStatus("paused", "Paused");
  else setStatus("reset", "At reset");

  runButton.replaceChildren(element("span", undefined, playing ? "pause-icon" : "play-icon"),
    document.createTextNode(playing ? " Pause" : state.halted ? " Replay" : " Run"));
  runButton.firstChild.setAttribute("aria-hidden", "true");
  runButton.disabled = false;
  stepButton.disabled = playing || cursor === last;
  resetButton.disabled = false;
  position.disabled = false;
  position.max = last;
  position.value = cursor;
  position.setAttribute("aria-valuetext", "Instruction " + cursor + " of " + last);
  byId("position-label").textContent = cursor + " / " + last;

  registerNodes.forEach((node, i) => {
    node.lastElementChild.textContent = hex(regs[i]);
    node.classList.toggle("changed", regs[i] !== previous[i]);
  });
  byId("eip").textContent = address(regs[8]);
  byId("eflags").textContent = hex(regs[9]);
  byId("cs").textContent = hex(regs[10], 4);
  byId("cr0").textContent = hex(regs[11]);
  byId("mode").textContent = regs[11] & 1 ? "Protected mode" : "Real mode";
  flagNodes.forEach((node, i) => {
    const on = Boolean(regs[9] & (1 << flagBits[i][1]));
    node.classList.toggle("on", on);
    node.setAttribute("aria-label", flagBits[i][0] + " " + (on ? "set" : "clear"));
    node.title = on ? "Set" : "Clear";
  });
  byId("unaligned").textContent = address(state.memory.unaligned);
  byId("a20").textContent = address(state.memory.a20);
  byId("x87").textContent = "0x" + hex(state.memory.x87High) + hex(state.memory.x87Low);
  renderTrace(state);
}

function pause() {
  clearInterval(interval);
  playing = false;
}

function advance() {
  if (cursor < snapshots.length - 1) cursor += 1;
  if (cursor === snapshots.length - 1) pause();
  render();
}

function toggleRun() {
  if (!snapshots.length) return;
  if (playing) pause();
  else {
    if (cursor === snapshots.length - 1) cursor = 0;
    playing = true;
    interval = setInterval(advance, Number(speed.value));
  }
  render();
}

function reset() {
  pause();
  cursor = 0;
  render();
}

runButton.addEventListener("click", toggleRun);
stepButton.addEventListener("click", advance);
resetButton.addEventListener("click", reset);
position.addEventListener("input", () => {
  pause();
  cursor = Number(position.value);
  render();
});
speed.addEventListener("change", () => {
  if (!playing) return;
  clearInterval(interval);
  interval = setInterval(advance, Number(speed.value));
});

tabs.forEach((tab) => tab.addEventListener("click", () => {
  view = tab.dataset.view;
  tabs.forEach((candidate) =>
    candidate.setAttribute("aria-pressed", String(candidate === tab)));
  if (snapshots.length) renderTrace(snapshots[cursor]);
}));

document.addEventListener("keydown", (event) => {
  if (!snapshots.length || event.repeat || event.altKey || event.ctrlKey ||
      event.metaKey || event.target.closest("button, input, select, a")) return;
  if (event.code === "Space") {
    event.preventDefault();
    toggleRun();
  } else if (event.code === "ArrowRight" && !playing) {
    event.preventDefault();
    advance();
  } else if (event.code === "KeyR") reset();
});

async function load() {
  byId("error").hidden = true;
  setStatus("loading", "Loading trace");
  try {
    const response = await fetch("./api/trace");
    if (!response.ok) throw new Error("Trace unavailable");
    const states = await response.json();
    if (!Array.isArray(states) || !states.at(-1)?.halted) throw new Error("Incomplete trace");
    transfers = states.flatMap((state) => state.bus);
    let count = 0;
    snapshots = states.map((state) => {
      count += state.bus.length;
      return { ...state, busCount: count };
    });
    reset();
  } catch {
    setStatus("error", "Trace unavailable");
    terminal.textContent = "No RTL trace loaded.";
    byId("error").hidden = false;
  }
}
byId("retry").addEventListener("click", load);
load();

function markCurrentSection() {
  const active = ["#boot-results", "#doom"].includes(location.hash) ? location.hash : "#front-panel";
  document.querySelectorAll("nav a").forEach((link) => {
    const current = link.hash === active;
    link.classList.toggle("active", current);
    if (current) link.setAttribute("aria-current", "location");
    else link.removeAttribute("aria-current");
  });
}
window.addEventListener("hashchange", markCurrentSection);
markCurrentSection();

const doom = byId("doom");
const doomCanvas = byId("doom-screen");
const doomContext = doomCanvas.getContext("2d", { alpha: false });
const doomPixels = doomContext.createImageData(doomCanvas.width, doomCanvas.height);
let doomFrame = null;

function drawDoomFrame(raw) {
  const planeSize = 65536;
  const paletteOffset = 64;
  const planeOffset = paletteOffset + 768;
  if (raw.length !== planeOffset + 4 * planeSize) throw new Error("Incomplete VGA frame");
  // Doom uses planar 256-color VGA and flips pages by changing the CRTC start.
  const start = (raw[44] << 8) | raw[45];
  const stride = 2 * raw[51];
  for (let y = 0; y < doomCanvas.height; y++) {
    for (let x = 0; x < doomCanvas.width; x++) {
      const address = (start + y * stride + (x >> 2)) & 0xffff;
      const color = raw[planeOffset + (x & 3) * planeSize + address];
      const pixel = (y * doomCanvas.width + x) * 4;
      for (let component = 0; component < 3; component++) {
        const dac = raw[paletteOffset + 3 * color + component] & 63;
        doomPixels.data[pixel + component] = Math.floor(dac * 255 / 63);
      }
      doomPixels.data[pixel + 3] = 255;
    }
  }
  doomContext.putImageData(doomPixels, 0, 0);
}

async function updateDoom() {
  try {
    const response = await fetch("./api/doom");
    if (response.status === 404 && doom.hidden) return;
    if (!response.ok) throw new Error("Doom run unavailable");
    const state = await response.json();
    if (doom.hidden) {
      doom.hidden = false;
      byId("doom-link").hidden = false;
      if (location.hash === "#doom") doom.scrollIntoView();
    }
    const status = byId("doom-status");
    status.textContent = state.failed ? "Simulation error" :
      state.running ? (state.frame ? "Live VGA" : "Starting Doom") : "Simulation stopped";
    status.dataset.state = state.failed ? "error" : state.running ? "running" : "halted";
    if (state.frame && state.frame !== doomFrame) {
      const frameResponse = await fetch(`./api/doom/${state.frame}`);
      if (!frameResponse.ok) throw new Error("VGA frame unavailable");
      drawDoomFrame(new Uint8Array(await frameResponse.arrayBuffer()));
      doomFrame = state.frame;
      byId("doom-wait").hidden = true;
    }
    const cycle = Number(doomFrame ?? state.cycle);
    byId("doom-cycle").textContent = `${doomFrame ? "VGA frame at" : "Simulation at"} cycle ${cycle.toLocaleString()}`;
    if (!state.running) return;
  } catch {
    if (!doom.hidden) byId("doom-status").textContent = "Reconnecting";
  }
  setTimeout(updateDoom, 1500);
}

updateDoom();
