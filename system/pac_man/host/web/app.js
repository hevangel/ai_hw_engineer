const BASE = '';
let running = false;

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
  post('RUNSW').then(s => { running = !!s.running; updateLed('led-run', running); });
}

function momentary(action, value) {
  post(action, value).then(() => setTimeout(() => post(action, 0), 60));
}

function holdOn(action, value, btn) {
  post(action, value);
  btn.classList.add('active');
}
function holdOff(action, btn) {
  post(action, 0);
  btn.classList.remove('active');
}

function updateLed(id, on) {
  const el = document.getElementById(id);
  if (el) el.classList.toggle('on', on);
}

function render(state) {
  const pre = document.getElementById('state');
  const lines = [
    `running: ${state.running}  halted: ${state.halted}  fault: ${state.fault}`,
    `frames: ${state.frame_count}  interrupts: ${state.interrupt_count}`,
    `cycles: ${state.cycle_count}  instructions: ${state.instruction_count}`,
    `watchdog resets: ${state.watchdog_reset_count}`,
    `PC: ${(state.pc >>> 0).toString(16).padStart(4,'0')}  SP: ${(state.sp >>> 0).toString(16).padStart(4,'0')}`,
    `audio: ${state.audio}`,
    '',
    `vram bytes: ${state.vram.length / 2}`,
  ];
  pre.textContent = lines.join('\n');

  const canvas = document.getElementById('screen');
  const ctx = canvas.getContext('2d');
  const vram = Buffer ? null : null;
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
  updateLed('led-irq', state.interrupt_count > 0);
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
    if (state.error) return;
    render(state);
  }).catch(() => {});
}

setInterval(poll, 40);

document.getElementById('btn-run').onclick = toggleRun;
document.getElementById('btn-reset').onclick = () => post('RESET');
document.getElementById('btn-coin').onclick = () => momentary('IN0', 0x20);
document.getElementById('btn-1p').onclick = () => momentary('IN1', 0x20);
document.getElementById('btn-2p').onclick = () => momentary('IN1', 0x40);
document.getElementById('btn-fire').onclick = () => momentary('IN1', 0x20);
document.getElementById('btn-capture').onclick = () => {
  post('CAPTURE', 4096).then(() => console.log('capture done'));
};

const dirs = [
  ['btn-up',    'IN0', 0x01],
  ['btn-left',  'IN0', 0x02],
  ['btn-right', 'IN0', 0x04],
  ['btn-down',  'IN0', 0x08],
];
for (const [id, action, value] of dirs) {
  const btn = document.getElementById(id);
  if (!btn) continue;
  btn.onmousedown = () => holdOn(action, value, btn);
  btn.onmouseup = () => holdOff(action, btn);
  btn.onmouseleave = () => holdOff(action, btn);
}
