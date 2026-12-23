"use strict";
const $ = (id) => document.getElementById(id);

function hex(v, n = 4) {
  return "0".repeat(n).slice(String(v).length) + (v >>> 0).toString(16).padStart(n, "0").toUpperCase().slice(-n);
}

let health = { ok: false };
let last = null;

async function api(path, body) {
  const opts = { method: body ? "POST" : "GET" };
  if (body) {
    opts.headers = { "Content-Type": "application/json" };
    opts.body = JSON.stringify(body);
  }
  const r = await fetch(path, opts);
  return r.json();
}

async function control(action, value = 0, address = 0) {
  const r = await api("/api/control", { action, value, address });
  if (r.error) { console.error(r.error); return; }
  render(r);
}

async function refresh() {
  const r = await api("/api/state");
  render(r);
}

function render(r) {
  last = r;
  $("regPc").textContent = hex(r.pc, 4);
  $("regA").textContent = hex(r.a, 2);
  $("regF").textContent = hex(r.flags, 2);
  $("regCy").textContent = hex(r.cycles, 4);
  $("regIns").textContent = r.instructions;
  $("regBus").textContent = hex(r.busAddr, 4) + "/" + hex(r.busData, 2);
  $("ledHalt").classList.toggle("on", r.halted);
  $("ledPark").classList.toggle("on", r.parked);
  $("ledRun").classList.toggle("on", r.running);
  $("ledReader").classList.toggle("on", r.tapReader);
  $("ledRx").classList.toggle("on", r.ttyRxBusy);
  $("stateLine").textContent = `${r.running ? "RUNNING" : r.parked ? "STOPPED" : "running"} · ${r.instructions} ins · tape ${r.tapPos}/${r.tapLen}`;
  const outs = $("outputs");
  outs.innerHTML = "";
  r.outputs.forEach((v, i) => {
    const cell = document.createElement("div");
    cell.className = "output";
    cell.innerHTML = `<span class="lbl">${i}</span>`;
    for (let b = 7; b >= 0; b--) {
      const d = document.createElement("i");
      d.className = "led " + (((v >> b) & 1) ? "on" : "");
      cell.appendChild(d);
    }
    cell.title = `port ${i} = 0x${hex(v, 2)}`;
    outs.appendChild(cell);
  });
  const ram = $("ramdump");
  let s = "";
  for (let i = 0; i < 32; i += 8) {
    let line = `${hex(0x800 + i)} `;
    for (let j = 0; j < 8; j++) line += hex(r.ram[i + j], 2) + " ";
    s += line + "\n";
  }
  ram.textContent = s;
  if (r.tty) appendTty(r.tty);
}

function appendTty(hexStr) {
  const printer = $("printer");
  for (let i = 0; i + 1 < hexStr.length; i += 2) {
    const c = parseInt(hexStr.substr(i, 2), 16);
    if (c === 13) continue;
    if (c === 10) printer.textContent += "\n";
    else printer.textContent += String.fromCharCode(c);
  }
  printer.scrollTop = printer.scrollHeight;
}

async function boot() {
  await control("RESET");
  await control("JAM", 5);        // RST 0 through the interrupt port
  await control("AUTO");
  refresh();
}

$("btnReset").onclick = () => boot();
$("btnRun").onclick = () => { control("AUTO"); setInterval(() => refresh(), 250); };
$("btnPause").onclick = () => control("PAUSE");
$("btnStep").onclick = () => control("STEP");
$("btnCycle").onclick = () => control("CYCLE");
$("btnJam").onclick = () => control("JAM", parseInt($("jamSel").value, 16));
$("btnPoke").onclick = () => control("POKE", parseInt($("memVal").value, 16), parseInt($("memAddr").value, 16));
$("btnTtySend").onclick = async () => {
  await api("/api/tty", { text: $("ttyInput").value });
  $("ttyInput").value = "";
  refresh();
};
$("ttyInput").addEventListener("keydown", (e) => {
  if (e.key === "Enter") $("btnTtySend").click();
});
$("tapeFile").addEventListener("change", async (e) => {
  const file = e.target.files[0];
  if (!file) return;
  const buf = await file.arrayBuffer();
  let h = "";
  for (const b of new Uint8Array(buf)) h += ("0" + b.toString(16)).slice(-2);
  const r = await api("/api/tape", { data: h });
  $("tapeInfo").textContent = `${file.name}: ${buf.byteLength} chars loaded`;
  refresh();
});

(async function init() {
  try {
    health = await api("/api/health");
  } catch (e) { /* backend not up yet */ }
  $("health").textContent = health.ok ? "simulator online" : "simulator offline";
  $("health").classList.toggle("ok", health.ok);
  await boot();
  setInterval(async () => {
    if (last && last.running) await refresh();
  }, 400);
})();
