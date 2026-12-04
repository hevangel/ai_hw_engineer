// IBM System/360 Model 30 Web Front Panel & Host Media Bridge client
let lastCaptureVersion = 0;
let writeRingState = true;

async function api(path, body = null) {
  const opts = body
    ? { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(body) }
    : { method: 'GET' };
  const res = await fetch(path, opts);
  const data = await res.json();
  if (!res.ok) throw new Error(data.error || `HTTP ${res.status}`);
  return data;
}

function setLamp(id, on) {
  const el = document.getElementById(id);
  if (el) el.classList.toggle('on', Boolean(on));
}

function renderState(s) {
  setLamp('lamp-system', s.lamps.system);
  setLamp('lamp-manual', s.lamps.manual);
  setLamp('lamp-wait', s.lamps.wait);
  setLamp('lamp-load', s.lamps.load);
  document.getElementById('cycles').textContent = s.cycles.toLocaleString();

  // PSW decode
  const p = s.psw.padStart(16, '0');
  document.getElementById('psw-hex').textContent = p;
  document.getElementById('psw-mask').textContent = p.slice(0, 2);
  document.getElementById('psw-key').textContent = p.slice(2, 3);
  document.getElementById('psw-amwp').textContent = p.slice(3, 4);
  document.getElementById('psw-int').textContent = p.slice(4, 8);
  document.getElementById('psw-cc').textContent = p.slice(8, 10);
  document.getElementById('psw-ia').textContent = p.slice(10, 16);

  // GPRs
  const gprGrid = document.getElementById('gpr-grid');
  if (!gprGrid.children.length) {
    for (let i = 0; i < 16; i++) {
      const cell = document.createElement('div');
      cell.className = 'gpr-cell';
      cell.innerHTML = `<span>R${i}</span><span id="gpr-${i}">00000000</span>`;
      gprGrid.appendChild(cell);
    }
  }
  s.gprs.forEach((v, i) => {
    const el = document.getElementById(`gpr-${i}`);
    if (el) el.textContent = v;
  });

  // Peripherals & media
  document.getElementById('console-out').textContent = s.console || '';
  document.getElementById('printer-out').textContent = s.printer || '';
  document.getElementById('punch-out').textContent = s.punch || '';
  document.getElementById('badge-proceed').textContent = s.lamps.proceed ? 'PROCEED' : 'IDLE';
  document.getElementById('badge-ff').textContent = `FF: ${s.media.formFeeds}`;
  document.getElementById('badge-cards').textContent = `HOPPER: ${s.media.cardsQueued}`;
  document.getElementById('tape-pos').textContent = s.media.tapePos;
  document.getElementById('tape-bot').textContent = s.lamps.loadPt ? 'YES' : 'NO';
  document.getElementById('punched-cnt').textContent = s.media.punchedCards;
  writeRingState = Boolean(s.media.writeRing);
  document.getElementById('btn-ring').textContent = writeRingState ? 'INSTALLED' : 'PROTECTED';

  if (s.captureVersion > 0 && s.captureVersion !== lastCaptureVersion) {
    lastCaptureVersion = s.captureVersion;
    document.getElementById('cap-status').textContent =
      `Capture #${s.captureVersion} (${s.captureCycles} cycles)`;
    const url = `${window.location.origin}/waveform.fst?v=${s.captureVersion}`;
    const cmds = [
      'variable_add TOP.clk',
      'variable_add TOP.lamp_system',
      'variable_add TOP.retire',
      'variable_add TOP.retire_ia',
      'variable_add TOP.psw',
      'variable_add TOP.prt_valid',
      'zoom_fit',
    ].join(';');
    document.getElementById('surfer-frame').src =
      `/surfer/?load_url=${encodeURIComponent(url)}&startup_commands=${encodeURIComponent(cmds)}`;
  }
}

async function panelAction(action, extra = {}) {
  const state = await api('/api/panel', { action, ...extra });
  renderState(state);
  if (action === 'DISPLAY') {
    document.getElementById('panel-data').value = state.panelData;
  }
}

document.getElementById('btn-load').addEventListener('click', () =>
  panelAction('LOAD', { unit: document.getElementById('load-unit').value })
);
document.getElementById('btn-start').addEventListener('click', () => panelAction('START'));
document.getElementById('btn-stop').addEventListener('click', () => panelAction('STOP'));
document.getElementById('btn-reset').addEventListener('click', () => panelAction('SYSRESET'));
document.getElementById('btn-int').addEventListener('click', () => panelAction('INTERRUPT'));
document.getElementById('btn-clear-out').addEventListener('click', () => panelAction('CLEAR_OUT'));

document.getElementById('btn-display').addEventListener('click', () =>
  panelAction('DISPLAY', { addr: document.getElementById('panel-addr').value })
);
document.getElementById('btn-alter').addEventListener('click', () =>
  panelAction('ALTER', {
    addr: document.getElementById('panel-addr').value,
    data: document.getElementById('panel-data').value,
  })
);

document.getElementById('btn-demo-card').addEventListener('click', async () => {
  await api('/api/panel', { action: 'SYSRESET' });
  await api('/api/panel', { action: 'CLEAR_OUT' });
  await api('/api/media', { kind: 'DEMO_CARD' });
  document.getElementById('load-unit').value = '00C';
  renderState(await api('/api/panel', { action: 'LOAD', unit: '00C' }));
});

document.getElementById('btn-demo-disk').addEventListener('click', async () => {
  await api('/api/panel', { action: 'SYSRESET' });
  await api('/api/panel', { action: 'CLEAR_OUT' });
  await api('/api/media', { kind: 'DEMO_DISK' });
  document.getElementById('load-unit').value = '190';
  renderState(await api('/api/panel', { action: 'LOAD', unit: '190' }));
});

document.getElementById('btn-demo-tape').addEventListener('click', async () => {
  await api('/api/panel', { action: 'SYSRESET' });
  await api('/api/panel', { action: 'CLEAR_OUT' });
  await api('/api/media', { kind: 'DEMO_TAPE' });
  document.getElementById('load-unit').value = '180';
  renderState(await api('/api/panel', { action: 'LOAD', unit: '180' }));
});

document.getElementById('btn-con-send').addEventListener('click', async () => {
  const input = document.getElementById('console-in');
  const state = await api('/api/console', { text: input.value });
  input.value = '';
  renderState(state);
});

document.getElementById('btn-card-push').addEventListener('click', async () => {
  const input = document.getElementById('card-in');
  const state = await api('/api/media', { kind: 'CARD_TEXT', text: input.value });
  input.value = '';
  renderState(state);
});

document.getElementById('btn-ring').addEventListener('click', async () => {
  renderState(await api('/api/media', { kind: 'RING', enabled: !writeRingState }));
});

document.getElementById('btn-capture').addEventListener('click', async () => {
  const cycles = parseInt(document.getElementById('cap-cycles').value, 10) || 400;
  renderState(await api('/api/capture', { cycles }));
});

async function poll() {
  try {
    renderState(await api('/api/state'));
  } catch (err) {
    console.error(err);
  }
}

poll();
setInterval(poll, 750);
