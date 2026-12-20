const $ = id => document.getElementById(id);
const hex = (n, w = 2) => Number(n).toString(16).toUpperCase().padStart(w, '0');

let current = null;
let switchData = 0;
let panelInput = 0;
let substitution = false;
let trap = false;
let busy = false;
let ttyShown = '';
let inspectAddr = 0x1000;
let inspectBytes = null;

function buildBitRow(container, highBit, lowBit, interactive, onChange, markBit = -1) {
  for (let bit = highBit; bit >= lowBit; bit--) {
    const cell = document.createElement('div');
    cell.className = 'bit';
    const item = document.createElement(interactive ? 'button' : 'span');
    item.className = interactive ? 'switch' : 'led';
    if (interactive && bit === markBit) item.classList.add('demo-bit');
    item.dataset.bit = String(bit);
    if (interactive) {
      item.type = 'button';
      item.setAttribute('aria-label', `Bit ${bit}`);
      item.onclick = () => onChange(bit);
    }
    cell.append(item, document.createTextNode(String(bit)));
    container.append(cell);
  }
}

buildBitRow($('addressPageLamps'), 13, 8, false);
buildBitRow($('addressByteLamps'), 7, 0, false);
buildBitRow($('dataHiLamps'), 7, 4, false);
buildBitRow($('dataLoLamps'), 3, 0, false);

const toggleSubBit = bit => {
  switchData ^= 1 << bit;
  renderSwitches();
  send('SUB', { enabled: substitution, value: switchData });
};
buildBitRow($('subSwitchesHi'), 7, 4, true, toggleSubBit);
buildBitRow($('subSwitchesLo'), 3, 0, true, toggleSubBit);

const toggleInputBit = bit => {
  panelInput ^= 1 << bit;
  renderSwitches();
  send('INPUT', { value: panelInput });
};
buildBitRow($('inSwitchesHi'), 7, 4, true, toggleInputBit, 7);
buildBitRow($('inSwitchesLo'), 3, 0, true, toggleInputBit);

function renderSwitches() {
  const syncGroup = (ids, val) => {
    for (const id of ids) {
      for (const el of $(id).querySelectorAll('.switch')) {
        const on = !!(val & (1 << Number(el.dataset.bit)));
        el.classList.toggle('on', on);
        el.setAttribute('aria-pressed', String(on));
      }
    }
  };
  syncGroup(['subSwitchesHi', 'subSwitchesLo'], switchData);
  syncGroup(['inSwitchesHi', 'inSwitchesLo'], panelInput);
  $('switchValue').textContent = hex(switchData);
  $('inputValue').textContent = hex(panelInput);
}

function setLamps(ids, val) {
  for (const id of ids) {
    for (const el of $(id).querySelectorAll('.led')) {
      el.classList.toggle('on', !!(val & (1 << Number(el.dataset.bit))));
    }
  }
}

function renderBytes(container, values, baseAddr, pcAddr = -1) {
  container.replaceChildren(...values.map((v, idx) => {
    const cell = document.createElement('span');
    cell.textContent = hex(v);
    const addr = (baseAddr + idx) & 0x3fff;
    cell.title = `${hex(addr, 4)}: ${hex(v)}`;
    if (addr === pcAddr) cell.classList.add('pc-byte');
    return cell;
  }));
}

function render(s) {
  current = s;
  switchData = s.switchData;
  panelInput = s.panelInput;
  substitution = s.substitution;
  trap = s.trapEnabled;
  renderSwitches();

  $('pc').textContent = hex(s.pc, 4);
  $('a').textContent = hex(s.a);
  $('cyclesCount').textContent = Number(s.cycles).toLocaleString();
  $('instructions').textContent = Number(s.instructions).toLocaleString();

  $('flagC').classList.toggle('on', !!(s.flags & 8));
  $('flagZ').classList.toggle('on', !!(s.flags & 4));
  $('flagS').classList.toggle('on', !!(s.flags & 2));
  $('flagP').classList.toggle('on', !!(s.flags & 1));

  setLamps(['addressPageLamps', 'addressByteLamps'], s.address);
  setLamps(['dataHiLamps', 'dataLoLamps'], s.data);
  $('addressValue').textContent = hex(s.address, 4);
  $('addressSplit').textContent = `P:${hex((s.address >> 8) & 0x3f)} B:${hex(s.address & 0xff)}`;
  $('dataValue').textContent = hex(s.data);

  const isRun = !!s.running && !s.halted;
  const isStop = !!s.halted;
  const isWait = !isRun && !isStop;
  $('statusRun').className = 'state-lamp' + (isRun ? ' on-run' : '');
  $('statusWait').className = 'state-lamp' + (isWait ? ' on-wait' : '');
  $('statusStop').className = 'state-lamp' + (isStop ? ' on-stop' : '');
  $('statusText').textContent = isStop ? 'STOPPED (HLT)' : isRun ? 'AUTO RUN' : 'WAIT / STEP';

  for (const el of $('cycles').children) {
    el.classList.toggle('active', !!s[el.dataset.key]);
  }

  $('outputPort').textContent = s.lastOutputPort ? `PORT ${s.lastOutputPort}` : 'PORT —';
  $('outputData').textContent = hex(s.lastOutputData);
  $('portGrid').replaceChildren(...s.outputs.map((v, i) => {
    const el = document.createElement('span');
    el.textContent = hex(v);
    el.title = `Output Port ${i + 8}`;
    el.className = i + 8 === s.lastOutputPort ? 'changed' : '';
    return el;
  }));

  const memBase = Number.isInteger(s.memoryBase) ? s.memoryBase : (s.pc & 0x3ff0);
  $('memoryPcLabel').textContent = `${hex(memBase, 4)}–${hex((memBase + 15) & 0x3fff, 4)}`;
  renderBytes($('memory'), s.memory, memBase, s.pc);

  if (inspectAddr === 0x1000) {
    $('memInspectLabel').textContent = 'RAM · 1000–100F';
    renderBytes($('memInspectGrid'), s.ram, 0x1000);
  } else if (inspectBytes) {
    $('memInspectLabel').textContent = `MEM · ${hex(inspectAddr, 4)}–${hex((inspectAddr + 15) & 0x3fff, 4)}`;
    renderBytes($('memInspectGrid'), inspectBytes, inspectAddr, s.pc);
  }

  $('auto').classList.toggle('selected', s.running);
  $('trap').textContent = s.trapEnabled ? 'TRAP ON' : 'TRAP OFF';
  $('trap').classList.toggle('selected', s.trapEnabled);
  $('sub').textContent = s.substitution ? 'SUB ON' : 'SUB OFF';
  $('sub').classList.toggle('selected', s.substitution);

  renderTty(s.tty || '');
  window.dispatchEvent(new CustomEvent('micral:state', { detail: s }));
}

function renderTty(t) {
  if (t === ttyShown) return;
  ttyShown = t;
  const text = [...t.matchAll(/../g)]
    .map(pair => String.fromCharCode(parseInt(pair[0], 16) & 0x7f))
    .join('');
  const printable = text.replace(/\r\n?/g, '\n').replace(/[^\x20-\x7e\n]/g, '·');
  $('ttyOut').textContent = printable;
  $('ttyOut').scrollTop = $('ttyOut').scrollHeight;
}

async function fetchMemoryWindow(addr) {
  const response = await fetch(`/api/memory?addr=${addr}&len=16`, { cache: 'no-store' });
  const payload = await response.json();
  if (!response.ok) throw Error(payload.error || response.status);
  inspectAddr = payload.address;
  inspectBytes = payload.bytes;
  $('memInspectLabel').textContent = `MEM · ${hex(inspectAddr, 4)}–${hex((inspectAddr + 15) & 0x3fff, 4)}`;
  renderBytes($('memInspectGrid'), inspectBytes, inspectAddr, current ? current.pc : -1);
}

async function ttySendText(text) {
  if (!text) return;
  try {
    const response = await fetch('/api/tty', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ text }),
    });
    const s = await response.json();
    if (!response.ok) throw Error(s.error || response.status);
    render(s);
    $('error').textContent = '';
  } catch (err) {
    $('error').textContent = String(err);
  }
}

async function ttySend() {
  const input = $('ttyIn');
  const text = input.value;
  input.value = '';
  await ttySendText(text);
}

async function send(action, extra = {}) {
  if (busy) return null;
  busy = true;
  try {
    const response = await fetch('/api/control', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ action, ...extra }),
    });
    const s = await response.json();
    if (!response.ok) throw Error(s.error || response.status);
    render(s);
    $('error').textContent = '';
    return s;
  } catch (err) {
    $('error').textContent = String(err);
    return null;
  } finally {
    busy = false;
  }
}

async function bootMic01() {
  if (busy) return;
  busy = true;
  try {
    const post = async body => {
      const r = await fetch('/api/control', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify(body),
      });
      const data = await r.json();
      if (!r.ok) throw Error(data.error || r.status);
      return data;
    };
    await post({ action: 'RESET' });
    for (const value of [0x44, 0x30, 0x3b]) {
      await post({ action: 'SUB', enabled: true, value });
      await post({ action: 'CYCLE' });
    }
    await post({ action: 'SUB', enabled: false, value: 0 });
    const s = await post({ action: 'AUTO' });
    render(s);
    $('error').textContent = '';
  } catch (err) {
    $('error').textContent = String(err);
  } finally {
    busy = false;
  }
}

async function poll() {
  if (busy) return;
  try {
    const response = await fetch('/api/state', { cache: 'no-store' });
    const s = await response.json();
    if (!response.ok) throw Error(s.error || response.status);
    render(s);
    if (inspectAddr !== 0x1000 && s.running) {
      await fetchMemoryWindow(inspectAddr);
    }
    $('error').textContent = '';
  } catch (err) {
    $('error').textContent = String(err);
  }
}

async function loadHealth() {
  try {
    const response = await fetch('/api/health', { cache: 'no-store' });
    if (!response.ok) return;
    const info = await response.json();
    if (info.image) $('imageBadge').textContent = `IMAGE: ${info.image}`;
    window.micralHealth = info;
    window.dispatchEvent(new CustomEvent('micral:health', { detail: info }));
  } catch (_) {
    /* ignore transient startup error */
  }
}

$('auto').onclick = () => send('AUTO');
$('pause').onclick = () => send('PAUSE');
$('init').onclick = () => send('RESET');
$('step').onclick = () => {
  const mode = document.querySelector('input[name=stepMode]:checked').value;
  send(mode === 'cycle' ? 'CYCLE' : 'STEP');
};

$('trapUsePc').onclick = () => {
  if (current) $('trapAddress').value = hex(current.pc, 4);
};

$('trap').onclick = () => {
  const addr = parseInt($('trapAddress').value, 16);
  if (!Number.isInteger(addr) || addr < 0 || addr > 0x3fff) {
    $('error').textContent = 'Trap address must be hex 0000–3FFF';
    return;
  }
  trap = !trap;
  send('TRAP', { enabled: trap, address: addr });
};

$('sub').onclick = () => {
  substitution = !substitution;
  send('SUB', { enabled: substitution, value: switchData });
};

$('memInspectBtn').onclick = async () => {
  const addr = parseInt($('memInspectAddr').value, 16);
  if (!Number.isInteger(addr) || addr < 0 || addr > 0x3fff) {
    $('error').textContent = 'Inspect address must be hex 0000–3FFF';
    return;
  }
  try {
    await fetchMemoryWindow(addr);
    $('error').textContent = '';
  } catch (err) {
    $('error').textContent = String(err);
  }
};

$('pokeBtn').onclick = async () => {
  const addr = parseInt($('pokeAddr').value, 16);
  const val = parseInt($('pokeVal').value, 16);
  if (!Number.isInteger(addr) || addr < 0 || addr > 0x3fff) {
    $('error').textContent = 'POKE address must be hex 0000–3FFF';
    return;
  }
  if (!Number.isInteger(val) || val < 0 || val > 0xff) {
    $('error').textContent = 'POKE value must be hex 00–FF';
    return;
  }
  const s = await send('POKE', { address: addr, value: val });
  if (s && inspectAddr !== 0x1000) {
    await fetchMemoryWindow(inspectAddr);
  }
};

$('ttySend').onclick = ttySend;
$('ttyCr').onclick = () => ttySendText('\r');
$('ttyIn').addEventListener('keydown', e => {
  if (e.key === 'Enter') ttySend();
});
$('bootMonitorBtn').onclick = bootMic01;

$('helpOpen').onclick = () => $('helpDialog').showModal();
$('helpClose').onclick = () => $('helpDialog').close();

renderSwitches();
loadHealth();
poll();
setInterval(poll, 180);
