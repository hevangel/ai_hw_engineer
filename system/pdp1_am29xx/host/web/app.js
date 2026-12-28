// PDP-1 Am29xx front panel.
//
// The panel is a thin client over /api/state and /api/command. It never
// interprets the guest instruction set: the RTL machine is the only source of
// architectural state, and display points come from the Type 30 IOT strobes.

const state = {
  tw: 0,
  ta: 0,
  extend: 0,
  ss: 0,
  running: false,
  timer: null,
  plots: 0,
  tty: '',
};

const el = (id) => document.getElementById(id);
const oct = (value, width) => value.toString(8).padStart(width, '0');

async function api(path) {
  const reply = await fetch(path);
  if (!reply.ok) throw new Error(`HTTP ${reply.status}`);
  return reply.json();
}

async function command(text) {
  return api(`/api/command?c=${encodeURIComponent(text)}`);
}

function buildBits(container, count, value, onToggle) {
  container.textContent = '';
  for (let bit = count - 1; bit >= 0; bit--) {
    const cell = document.createElement('div');
    cell.className = 'bit' + ((value >> bit) & 1 ? ' on' : '');
    cell.title = `bit ${bit}`;
    cell.addEventListener('click', () => onToggle(bit));
    container.appendChild(cell);
  }
}

function renderSwitches() {
  buildBits(el('tw-bits'), 18, state.tw, (bit) => {
    state.tw ^= 1 << bit;
    renderSwitches();
    command(`TW ${state.tw.toString(8)}`);
  });
  buildBits(el('ta-bits'), 16, state.ta, (bit) => {
    state.ta ^= 1 << bit;
    renderSwitches();
    command(`TA ${state.ta.toString(8)}`);
  });
  buildBits(el('ss-bits'), 6, state.ss, (bit) => {
    state.ss ^= 1 << bit;
    renderSwitches();
    command(`SS ${state.ss.toString(8)}`);
  });
  el('tw-value').textContent = oct(state.tw, 6);
  el('ta-value').textContent = oct(state.ta, 6);
  el('extend').classList.toggle('active', !!state.extend);
  el('ss-value').textContent = oct(state.ss, 2);
}

function drawPlots(plots) {
  const canvas = el('crt');
  const ctx = canvas.getContext('2d');
  // The server keeps the most recent points, so the canvas is repainted
  // from scratch; the point count is what is on the screen, not a delta.
  ctx.fillStyle = '#0b0f0d';
  ctx.fillRect(0, 0, canvas.width, canvas.height);
  state.plots = plots.length;
  for (const [x, y, intensity] of plots) {
    const px = (x / 1023) * (canvas.width - 8) + 4;
    const py = canvas.height - ((y / 1023) * (canvas.height - 8) + 4);
    ctx.fillStyle = `rgba(140, 255, 180, ${0.35 + Math.min(intensity, 7) / 10})`;
    ctx.fillRect(px, py, 2.2, 2.2);
  }
  el('point-count').textContent = `${state.plots} points`;
}

// PDP-1 typewriter: FIO-DEC (concise) codes to text. The typewriter holds
// the case (074 upper, 072 lower) and acts on carriage return (077), tab
// (036) and backspace (075, shown as nothing here); ribbon codes (034/035)
// print nothing. Same table as host/fiodec.py (SIMH's fiodec_to_ascii).
const TTY_LOWER = ' 1234567' + '89\0\f\0\0\0\0' + '0/stuvwx' + 'yz\0,\0\0\t\0' +
                  '@jklmnop' + 'qr\0\0-)\\(' + '\0abcdefg' + 'hi\0.\0\0\0\n';
const TTY_UPPER = ' "\'~#!&<' + '>^\0\0\0\0\0\0' + '`?STUVWX' + 'YZ\0=\0\0\t\0' +
                  '_JKLMNOP' + 'QR\0\0+]|[' + '\0ABCDEFG' + 'HI\0*\0\0\0\n';
function decodeTty(codes) {
  // The server sends the whole stream each time; decode it from lower case.
  let out = '';
  let ttyUpper = false;
  for (const raw of codes) {
    // The harness sends numeric PDP-1 concise codes; accept strings too so a
    // stale server cannot break the panel.
    const code = (typeof raw === 'number' ? raw : raw.charCodeAt(0)) & 0x3f;
    if (code === 0o74) { ttyUpper = true; continue; }
    if (code === 0o72) { ttyUpper = false; continue; }
    const ch = (ttyUpper ? TTY_UPPER : TTY_LOWER)[code];
    if (ch !== '\0') out += ch;
  }
  return out;
}

function update(stateData) {
  el('pc').textContent = oct(stateData.pc, 4);
  el('ma').textContent = oct(stateData.ma, 4);
  el('ac').textContent = oct(stateData.ac, 6);
  el('io').textContent = oct(stateData.io, 6);
  el('ir').textContent = oct(stateData.ir, 6);
  el('mb').textContent = oct(stateData.mb, 6);
  el('ov').textContent = stateData.ov ? '1' : '0';
  el('flags').textContent = oct(stateData.flags, 2);
  el('cycle-text').textContent = `${stateData.coreCycles * 5} µs · ${stateData.microcycles} microcycles`;
  const halted = !!stateData.halted;
  el('run-lamp').classList.toggle('on', state.running && !halted);
  el('status-text').textContent = halted ? (stateData.illegal ? 'halted: illegal instruction' : 'halted')
    : stateData.readin ? 'reading in' : (state.running ? 'running' : 'stopped');
  drawPlots(stateData.plots || []);
  if (stateData.tty) {
    state.tty = decodeTty(stateData.tty);
    if (state.tty.length > 4000) state.tty = state.tty.slice(-2000);
    el('terminal').textContent = state.tty;
    el('terminal').scrollTop = 1e9;
  }
}

async function poll() {
  try {
    update(await api('/api/state'));
  } catch (err) {
    el('status-text').textContent = `error: ${err.message}`;
  }
}

async function runBatch() {
  if (!state.running) return;
  try {
    const reply = await command('RUN 40000');
    if (reply.halted) {
      state.running = false;
    }
    await poll();
  } catch (err) {
    state.running = false;
    el('status-text').textContent = `error: ${err.message}`;
  }
  if (state.running) state.timer = setTimeout(runBatch, 30);
}

function setRunning(on) {
  state.running = on;
  clearTimeout(state.timer);
  if (on) runBatch(); else poll();
}

// Console keys. The RTL performs them; the page only presses them. The
// switches are sent again first, in case the server restarted meanwhile.
async function press(key, run) {
  setRunning(false);
  try {
    await command(`TA ${state.ta.toString(8)}`);
    await command(`TW ${state.tw.toString(8)}`);
    await command(`EXTEND ${state.extend}`);
    await command(`PRESS ${key}`);
    if (run) setRunning(true); else await poll();
  } catch (err) {
    el('status-text').textContent = `error: ${err.message}`;
  }
}
el('start').addEventListener('click', () => press('START', true));
el('start-up').addEventListener('click', () => press('START UP', true));
el('examine').addEventListener('click', () => press('EXAMINE', false));
el('deposit').addEventListener('click', () => press('DEPOSIT', false));
el('readin').addEventListener('click', () => press('READIN', true));
el('stop').addEventListener('click', async () => { setRunning(false); await command('STOP'); await poll(); });
el('extend').addEventListener('click', () => { state.extend ^= 1; renderSwitches(); });
el('step').addEventListener('click', async () => {
  setRunning(false);
  await command('RESUME');
  await command('STEP 1');
  await poll();
});
function mounted(name, reply) {
  el('tape-note').textContent = reply.frames
    ? `${name}: ${reply.frames} frames in the reader. READ IN loads and starts it.`
    : `${name}: not mounted (${reply.error || 'cannot read it'}).`;
}
el('mount-sw').addEventListener('click', async () => {
  mounted('Spacewar! 3.1', await command('TAPEBIN tests/data/spacewar.rim'));
});
el('tape-file').addEventListener('change', async (event) => {
  const file = event.target.files[0];
  if (!file) return;
  const reply = await fetch('/api/ptape', { method: 'POST', body: file });
  mounted(file.name, await reply.json());
  event.target.value = '';
});
el('reset').addEventListener('click', async () => { setRunning(false); state.plots = 0; state.tty = ''; el('terminal').textContent = ''; await command('RESET'); await poll(); });
el('resume').addEventListener('click', async () => { await command('RESUME'); setRunning(true); });
el('clear-crt').addEventListener('click', () => { state.plots = 0; drawPlots([]); });
el('demo').addEventListener('click', async () => {
  setRunning(false);
  state.plots = 0;
  state.tty = '';
  el('terminal').textContent = '';
  try {
    await command('RESET');
    await command('LOAD work/demo.hex');
    await command('RESET');
    setRunning(true);
  } catch (err) {
    el('status-text').textContent = `demo error: ${err.message}`;
  }
});
el('send-key').addEventListener('click', async () => {
  const value = parseInt(el('key-input').value || '0', 8);
  await command(`KEY ${value.toString(16)}`);
  el('key-input').value = '';
});
el('capture').addEventListener('click', async () => {
  el('wave-note').textContent = 'capturing…';
  await command('WAVE 4000');
  el('wave-wrap').classList.remove('hidden');
  el('wave').src = '/surfer/?load=/waveform.fst';
  el('wave-note').textContent = 'Surfer loaded 4000 microcycles from /waveform.fst.';
});

renderSwitches();

// The server embeds the current machine state in the page, so the first paint
// (and any headless capture) shows a populated panel before polling starts.
const bootstrap = JSON.parse(el('bootstrap').textContent || '{}');
if (Object.keys(bootstrap).length) update(bootstrap);

// ?demo=1 loads and runs the built-in demonstration, which is what the
// committed screenshot shows.
if (new URLSearchParams(location.search).get('demo') === '1') {
  el('demo').click();
}

poll();
setInterval(() => { if (!state.running) poll(); }, 1000);
