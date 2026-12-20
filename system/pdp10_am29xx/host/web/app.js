// KA10 Am29xx front panel: a thin client over /api/state and /api/command.
// Words are 36 bits, so bit tests use arithmetic rather than JS bitwise ops.
const el = (id) => document.getElementById(id);
const oct = (v, w) => v.toString(8).padStart(w, '0');
const bit = (v, k) => Math.floor(v / 2 ** k) % 2;
const ui = { addr: 0o1000, sw: 0, running: false, timer: null };

async function api(path) {
  const r = await fetch(path);
  if (!r.ok) throw new Error(`HTTP ${r.status}`);
  return r.json();
}
const command = (text) => api(`/api/command?c=${encodeURIComponent(text)}`);

function switches(container, count, value, onToggle) {
  container.textContent = '';
  for (let k = count - 1; k >= 0; k--) {
    const b = document.createElement('button');
    b.className = 'sw' + (bit(value, k) ? ' on' : '');
    b.title = `bit ${count - 1 - k}`;
    b.addEventListener('click', () => onToggle(k));
    container.appendChild(b);
  }
}
function renderSwitches() {
  switches(el('addr-bits'), 18, ui.addr, (k) => { ui.addr ^= 1 << k; renderSwitches(); });
  switches(el('sw-bits'), 36, ui.sw, (k) => {
    ui.sw += bit(ui.sw, k) ? -(2 ** k) : 2 ** k;
    renderSwitches();
    command(`SW ${ui.sw.toString(8)}`);
  });
  el('addr-value').textContent = oct(ui.addr, 6);
  el('sw-value').textContent = oct(ui.sw, 12);
}

// Flags as the RTL packs them: OV CRY0 CRY1 FOV BYTI USER USERIO - - - - FXU DCK.
const REGS = [['PC', 'pc', 18], ['IR', 'ir', 13], ['MA', 'ma', 18], ['FLAGS', 'flags', 13],
  ['PIH', 'pih', 7], ['PIE', 'pie', 7], ['PI ON', 'pion', 1]];
function lamps(s) {
  const box = el('lamps');
  box.textContent = '';
  for (const [name, key, width] of REGS) {
    const row = document.createElement('div');
    row.className = 'reg';
    const n = document.createElement('span'); n.className = 'name'; n.textContent = name; row.appendChild(n);
    const bits = document.createElement('span'); bits.className = 'bits';
    for (let k = width - 1; k >= 0; k--) {
      const l = document.createElement('span');
      l.className = 'lamp' + (bit(s[key], k) ? ' on' : '');
      bits.appendChild(l);
    }
    row.appendChild(bits);
    const v = document.createElement('span'); v.className = 'val'; v.textContent = oct(s[key], Math.ceil(width / 3)); row.appendChild(v);
    box.appendChild(row);
  }
  const t = el('acs');
  t.textContent = '';
  for (let r = 0; r < 8; r++) {
    const tr = document.createElement('tr');
    for (const a of [r, r + 8]) {
      const n = document.createElement('td'); n.className = 'n'; n.textContent = oct(a, 2);
      const v = document.createElement('td'); v.textContent = oct(s.ac[a], 12);
      tr.append(n, v);
    }
    t.appendChild(tr);
  }
}
function update(s) {
  if (s.pc === undefined) return;
  lamps(s);
  const halted = !!s.halted;
  el('run-lamp').classList.toggle('on', ui.running && !halted);
  el('status-text').textContent = halted ? 'halted' : (ui.running ? 'running' : 'stopped');
  el('cycle-text').textContent = `${s.instructions} instructions · ${s.microcycles} microcycles`;
  if (s.tty !== undefined) {
    const t = el('terminal');
    t.textContent = s.tty.replace(/\r/g, '');
    t.scrollTop = 1e9;
  }
}
async function poll() {
  try { update(await api('/api/state')); } catch (e) { el('status-text').textContent = `error: ${e.message}`; }
}
async function runBatch() {
  if (!ui.running) return;
  try {
    const r = await command('RUN 40000');
    if (r.halted) setRunning(false);
    await poll();
  } catch (e) { setRunning(false); el('status-text').textContent = `error: ${e.message}`; }
  if (ui.running) ui.timer = setTimeout(runBatch, 20);
}
function setRunning(on) {
  ui.running = on;
  clearTimeout(ui.timer);
  if (on) runBatch(); else poll();
}
el('start').addEventListener('click', async () => { setRunning(false); await command(`RESET ${ui.addr.toString(8)}`); setRunning(true); });
el('stop').addEventListener('click', () => setRunning(false));
el('cont').addEventListener('click', async () => { await command('CONT'); setRunning(true); });
el('step').addEventListener('click', async () => { setRunning(false); await command('CONT'); await command('STEP 1'); await poll(); });
el('exam').addEventListener('click', async () => {
  const r = await command(`EXAMINE ${ui.addr.toString(8)}`);
  el('memline').textContent = `${oct(r.addr, 6)}: ${oct(r.word, 12)}`;
  ui.addr = (ui.addr + 1) % 0o1000000; renderSwitches();
});
el('dep').addEventListener('click', async () => {
  await command(`DEPOSIT ${ui.addr.toString(8)} ${ui.sw.toString(8)}`);
  el('memline').textContent = `${oct(ui.addr, 6)} <- ${oct(ui.sw, 12)}`;
  ui.addr = (ui.addr + 1) % 0o1000000; renderSwitches();
});
el('demo').addEventListener('click', async () => {
  setRunning(false); await command('LOAD DEMO'); await command('RESET 1000'); setRunning(true);
});
async function sendKeys() {
  const text = el('key-input').value + '\r';
  const hex = Array.from(text).map((c) => (c.charCodeAt(0) & 0x7f).toString(16).padStart(2, '0')).join('');
  el('key-input').value = '';
  await command(`KEY ${hex.slice(0, 64)}`);
  if (!ui.running) setRunning(true);
}
el('send').addEventListener('click', sendKeys);
el('key-input').addEventListener('keydown', (e) => { if (e.key === 'Enter') sendKeys(); });

renderSwitches();
const boot = JSON.parse(el('bootstrap').textContent || '{}');
update(boot);
poll();
setInterval(() => { if (!ui.running) poll(); }, 1500);
