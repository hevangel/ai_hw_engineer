// PDP-7 Am29xx front panel: a thin client over /api/state and /api/command.
const el = (id) => document.getElementById(id);
const oct = (v, w) => v.toString(8).padStart(w, '0');
const ui = { addr: 0o100, sr: 0, running: false, timer: null };

async function api(path) {
  const r = await fetch(path);
  if (!r.ok) throw new Error(`HTTP ${r.status}`);
  return r.json();
}
const command = (text) => api(`/api/command?c=${encodeURIComponent(text)}`);

function switches(container, count, value, onToggle) {
  container.textContent = '';
  for (let bit = count - 1; bit >= 0; bit--) {
    const b = document.createElement('button');
    b.className = 'sw' + ((value >> bit) & 1 ? ' on' : '');
    b.title = `bit ${count - 1 - bit}`;
    b.addEventListener('click', () => onToggle(bit));
    container.appendChild(b);
  }
}
function renderSwitches() {
  switches(el('addr-bits'), 15, ui.addr, (bit) => { ui.addr ^= 1 << bit; renderSwitches(); });
  switches(el('sr-bits'), 18, ui.sr, (bit) => { ui.sr ^= 1 << bit; renderSwitches(); command(`SR ${ui.sr.toString(8)}`); });
  el('addr-value').textContent = oct(ui.addr, 5);
  el('sr-value').textContent = oct(ui.sr, 6);
}

const REGS = [['PC', 'pc', 15], ['MA', 'ma', 15], ['MB', 'mb', 18], ['AC', 'ac', 18], ['L', 'l', 1],
  ['MQ', 'mq', 18], ['IR', 'ir', 18], ['SC', 'sc', 6], ['ION', 'ion', 1], ['EM', 'em', 1]];
function lamps(s) {
  const box = el('lamps');
  box.textContent = '';
  for (const [name, key, width] of REGS) {
    const row = document.createElement('div');
    row.className = 'reg';
    const n = document.createElement('span'); n.className = 'name'; n.textContent = name; row.appendChild(n);
    const bits = document.createElement('span'); bits.className = 'bits';
    for (let bit = width - 1; bit >= 0; bit--) {
      const l = document.createElement('span');
      l.className = 'lamp' + ((s[key] >> bit) & 1 ? ' on' : '');
      bits.appendChild(l);
    }
    row.appendChild(bits);
    const v = document.createElement('span'); v.className = 'val'; v.textContent = oct(s[key], Math.ceil(width / 3)); row.appendChild(v);
    box.appendChild(row);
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
    const r = await command('RUN 20000');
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
  el('memline').textContent = `${oct(r.addr, 5)}: ${oct(r.word, 6)}`;
  ui.addr = (ui.addr + 1) & 0o77777; renderSwitches();
});
el('dep').addEventListener('click', async () => {
  await command(`DEPOSIT ${ui.addr.toString(8)} ${ui.sr.toString(8)}`);
  el('memline').textContent = `${oct(ui.addr, 5)} <- ${oct(ui.sr, 6)}`;
  ui.addr = (ui.addr + 1) & 0o77777; renderSwitches();
});
el('demo').addEventListener('click', async () => {
  setRunning(false); await command('LOAD DEMO'); await command('RESET 100'); setRunning(true);
});
el('tape-file').addEventListener('change', async (event) => {
  const file = event.target.files[0];
  if (!file) return;
  const reply = await (await fetch('/api/tape', { method: 'POST', body: file })).json();
  el('tape-note').textContent = reply.frames ? `${file.name}: ${reply.frames} frames in the reader.`
    : `${file.name}: not mounted (${reply.error}).`;
  event.target.value = '';
});
el('rim').addEventListener('click', async () => {
  setRunning(false);
  await command('LOAD RIM');
  ui.addr = 0o17770;
  renderSwitches();
  el('memline').textContent = 'RIM loader in 17762-17776. START at 17770 reads the tape.';
  await poll();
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
