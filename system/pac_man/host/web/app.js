function post(action, value) {
  const body = { action };
  if (value !== undefined) body.value = value;
  return fetch('/api/control', {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify(body)
  }).then(r => r.json()).catch(e => ({ error: String(e) }));
}

function toggleRun() {
  post('RUNSW');
}

const inputs = { IN0: 0xff, IN1: 0xff };

function setInput(port, mask, pressed) {
  inputs[port] = pressed ? inputs[port] & ~mask : inputs[port] | mask;
  return post(port, inputs[port]);
}

function momentary(port, mask) {
  setInput(port, mask, true).then(() => setTimeout(() => setInput(port, mask, false), 100));
}

function updateLed(id, on) {
  const el = document.getElementById(id);
  if (el) el.classList.toggle('on', on);
}

function render(state) {
  const pre = document.getElementById('state');
  const lines = [
    `running: ${state.running}  halted: ${state.halted}  fault: ${state.fault}`,
    `frames: ${state.frames}  interrupts: ${state.interrupts}`,
    `cycles: ${state.cycles}  instructions: ${state.instructions}`,
    `watchdog resets: ${state.watchdogResets}`,
    `PC: ${(state.pc >>> 0).toString(16).padStart(4,'0')}  SP: ${(state.sp >>> 0).toString(16).padStart(4,'0')}`,
    `audio: ${state.audio}`,
    '',
    `vram bytes: ${state.vram.length / 2}`,
  ];
  pre.textContent = lines.join('\n');

  const canvas = document.getElementById('screen');
  const ctx = canvas.getContext('2d');
  const vbytes = hexBytes(state.vram);
  const cbytes = hexBytes(state.colorram);
  const pal = [0x000000, 0x0000aa, 0x00aa00, 0x00aaaa, 0xaa0000, 0xaa00aa,
               0xaaaa00, 0xaaaaaa, 0x555555, 0x5555ff, 0x55ff55, 0x55ffff,
               0xff5555, 0xff55ff, 0xffff55, 0xffffff];
  ctx.fillStyle = '#000';
  ctx.fillRect(0, 0, 288, 224);
  // Tilemap: 36 columns x 28 rows, tile index = ty*36+tx.
  for (let ty = 0; ty < 28; ty++) {
    for (let tx = 0; tx < 36; tx++) {
      const i = ty * 36 + tx;
      if (i >= vbytes.length) break;
      const color = (i < cbytes.length ? cbytes[i] : 0) & 0x0f;
      ctx.fillStyle = '#' + pal[color].toString(16).padStart(6, '0');
      ctx.fillRect(tx * 8, ty * 8, 8, 8);
    }
  }
  updateLed('led-run', state.running);
  updateLed('led-irq', state.interrupts > 0);
}

function hexBytes(hex) {
  const out = [];
  for (let i = 0; i + 1 < hex.length; i += 2) {
    out.push(parseInt(hex.substr(i, 2), 16));
  }
  return out;
}

function poll() {
  fetch('/api/state').then(r => r.json()).then(state => {
    if (state.error) throw new Error(state.error);
    render(state);
  }).catch(error => {
    document.getElementById('state').textContent = String(error);
  }).finally(() => setTimeout(poll, 40));
}

poll();

document.getElementById('btn-run').onclick = toggleRun;
document.getElementById('btn-reset').onclick = () => post('RESET');
document.getElementById('btn-coin').onclick = () => momentary('IN0', 0x20);
document.getElementById('btn-1p').onclick = () => momentary('IN1', 0x20);
document.getElementById('btn-2p').onclick = () => momentary('IN1', 0x40);
const capture = document.getElementById('btn-capture');
const waveStatus = document.getElementById('wave-status');
const waveDownload = document.getElementById('wave-download');
const waveFrame = document.getElementById('wave-frame');

capture.onclick = async () => {
  capture.disabled = true;
  waveStatus.textContent = 'Capturing…';
  try {
    const response = await fetch('/api/control', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ action: 'CAPTURE', cycles: 4096 })
    });
    const state = await response.json();
    if (state.error) throw new Error(state.error);
    const waveform = new URL('/waveform.fst', location.origin);
    waveform.searchParams.set('capture', state.captureVersion);
    waveDownload.href = waveform.href;
    waveDownload.hidden = false;
    waveStatus.textContent = 'Captured 4,096 simulation steps';
    const viewer = new URL('/surfer/', location.origin);
    viewer.searchParams.set('load_url', waveform.href);
    viewer.hash = 'dev';
    waveFrame.hidden = false;
    waveFrame.src = viewer.href;
  } catch (error) {
    waveStatus.textContent = String(error);
  } finally {
    capture.disabled = false;
  }
};

waveFrame.addEventListener('load', () => {
  if (waveFrame.hidden) return;
  const source = waveFrame.src;
  const signals = ['clk', 'cpu_pc', 'bus_addr', 'bus_req', 'bus_write', 'retired'];
  const commands = signals.map(signal => 'variable_add TOP.pac_man.' + signal);
  commands.push('toggle_side_panel');
  const bytes = new TextEncoder().encode(commands.join('\n') + '\n');
  const message = JSON.stringify({ LoadCommandFromData: Array.from(bytes) });

  let attempts = 0;
  const ready = setInterval(() => {
    if (waveFrame.src !== source || ++attempts > 150) {
      clearInterval(ready);
    } else if (typeof waveFrame.contentWindow.inject_message === 'function') {
      clearInterval(ready);
      waveFrame.contentWindow.postMessage({ command: 'InjectMessage', message }, location.origin);
    }
  }, 100);
});

const dirs = [
  ['btn-up',    'IN0', 0x01],
  ['btn-left',  'IN0', 0x02],
  ['btn-right', 'IN0', 0x04],
  ['btn-down',  'IN0', 0x08],
];
for (const [id, action, value] of dirs) {
  const btn = document.getElementById(id);
  if (!btn) continue;
  btn.onpointerdown = event => {
    btn.setPointerCapture(event.pointerId);
    setInput(action, value, true);
  };
  btn.onlostpointercapture = () => setInput(action, value, false);
}
