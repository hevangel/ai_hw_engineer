// PDP-11/20 Am29xx front panel: a thin client over /api/state and
// /api/command. The RTL is the only source of machine state; the
// disassembler below only labels the trace.
const el = (id) => document.getElementById(id);
const oct = (v, w) => (v >>> 0).toString(8).padStart(w, '0');
const ui = { addr: 0o1000, sw: 0, halt: false, running: false, timer: null, examined: false };

async function api(path) {
  const r = await fetch(path);
  if (!r.ok) throw new Error(`HTTP ${r.status}`);
  return r.json();
}
const command = (text) => api(`/api/command?c=${encodeURIComponent(text)}`);

// ------------------------------------------------------------ disassembler
const REG = ['R0', 'R1', 'R2', 'R3', 'R4', 'R5', 'SP', 'PC'];
function mode(m) {
  const md = (m >> 3) & 7, r = REG[m & 7];
  if ((m & 7) === 7 && md === 2) return '#n';
  if ((m & 7) === 7 && md === 3) return '@#a';
  if ((m & 7) === 7 && md === 6) return 'a';
  if ((m & 7) === 7 && md === 7) return '@a';
  return [r, `(${r})`, `(${r})+`, `@(${r})+`, `-(${r})`, `@-(${r})`, `X(${r})`, `@X(${r})`][md];
}
const DOUBLE = { 1: 'MOV', 2: 'CMP', 3: 'BIT', 4: 'BIC', 5: 'BIS', 6: 'ADD', 9: 'MOVB', 10: 'CMPB', 11: 'BITB', 12: 'BICB', 13: 'BISB', 14: 'SUB' };
const SINGLE = ['CLR', 'COM', 'INC', 'DEC', 'NEG', 'ADC', 'SBC', 'TST', 'ROR', 'ROL', 'ASR', 'ASL'];
const BR = { 0o0004: 'BR', 0o0010: 'BNE', 0o0014: 'BEQ', 0o0020: 'BGE', 0o0024: 'BLT', 0o0030: 'BGT', 0o0034: 'BLE',
  0o1000: 'BPL', 0o1004: 'BMI', 0o1010: 'BHI', 0o1014: 'BLOS', 0o1020: 'BVC', 0o1024: 'BVS', 0o1030: 'BCC', 0o1034: 'BCS' };
function disasm(w, pc) {
  const top = w >> 12;
  if (DOUBLE[top]) return `${DOUBLE[top]} ${mode((w >> 6) & 63)},${mode(w & 63)}`;
  const hi = w >> 6;
  const br = BR[(w >> 8) << 2];
  if (br) {
    const off = (w & 0o377) >= 0o200 ? (w & 0o377) - 0o400 : (w & 0o377);
    return `${br} ${oct((pc + 2 + 2 * off) & 0o177777, 6)}`;
  }
  if ((hi & 0o777) >= 0o050 && (hi & 0o777) <= 0o063) {
    const name = SINGLE[(hi & 0o777) - 0o050];
    return `${name}${w & 0o100000 ? 'B' : ''} ${mode(w & 63)}`;
  }
  if (hi === 0o0001) return `JMP ${mode(w & 63)}`;
  if (hi === 0o0003) return `SWAB ${mode(w & 63)}`;
  if ((w & 0o177000) === 0o004000) return `JSR ${REG[(w >> 6) & 7]},${mode(w & 63)}`;
  if ((w & 0o177770) === 0o000200) return `RTS ${REG[w & 7]}`;
  if ((w & 0o177400) === 0o104000) return `EMT ${oct(w & 0o377, 3)}`;
  if ((w & 0o177400) === 0o104400) return `TRAP ${oct(w & 0o377, 3)}`;
  if ((w & 0o177740) === 0o000240) {
    if (w === 0o240) return 'NOP';
    return (w & 0o20 ? 'SE' : 'CL') + ['', 'C', 'V', 'VC', 'Z', 'ZC', 'ZV', 'ZVC', 'N', 'NC', 'NV', 'NVC', 'NZ', 'NZC', 'NZV', 'CC'][w & 15];
  }
  return ['HALT', 'WAIT', 'RTI', 'BPT', 'IOT', 'RESET'][w] || `.WORD ${oct(w, 6)} (reserved)`;
}

// ------------------------------------------------------------ switches and lamps
function renderSwitches() {
  const box = el('sw-bits');
  box.textContent = '';
  for (let k = 15; k >= 0; k--) {
    const b = document.createElement('button');
    b.className = 'sw' + ((ui.sw >> k) & 1 ? ' on' : '');
    b.title = `bit ${k}`;
    b.addEventListener('click', () => {
      ui.sw ^= 1 << k;
      renderSwitches();
      command(`SW ${ui.sw.toString(8)}`);
    });
    box.appendChild(b);
  }
  el('sw-value').textContent = oct(ui.sw, 6);
  el('halt').textContent = ui.halt ? 'HALT' : 'ENABLE';
  el('halt').classList.toggle('active', ui.halt);
}
function lampRow(name, value, width) {
  const row = document.createElement('div');
  row.className = 'reg';
  const n = document.createElement('span'); n.className = 'name'; n.textContent = name; row.appendChild(n);
  const bits = document.createElement('span'); bits.className = 'bits';
  for (let k = width - 1; k >= 0; k--) {
    const l = document.createElement('span');
    l.className = 'lamp' + ((value >> k) & 1 ? ' on' : '');
    bits.appendChild(l);
  }
  row.appendChild(bits);
  const v = document.createElement('span'); v.className = 'val'; v.textContent = oct(value, Math.ceil(width / 3)); row.appendChild(v);
  return row;
}
function render(s) {
  const box = el('lamps');
  box.textContent = '';
  box.append(lampRow('ADDR', s.mar, 16), lampRow('DATA', s.dr, 16), lampRow('IR', s.ir, 16), lampRow('PSW', s.psw, 8));
  const psw = el('regs');
  psw.textContent = '';
  for (let r = 0; r < 4; r++) {
    const tr = document.createElement('tr');
    for (const k of [r, r + 4]) {
      const n = document.createElement('td'); n.className = 'n'; n.textContent = REG[k];
      const v = document.createElement('td'); v.textContent = oct(s.r[k], 6);
      tr.append(n, v);
    }
    psw.appendChild(tr);
  }
  const f = document.createElement('tr');
  const cc = ['C', 'V', 'Z', 'N', 'T'].map((c, i) => ((s.psw >> i) & 1 ? c : '-')).reverse().join('');
  const td = document.createElement('td'); td.colSpan = 4;
  td.textContent = `PSW ${oct(s.psw, 3)}  priority ${s.psw >> 5}  ${cc}`;
  f.appendChild(td); psw.appendChild(f);
  if (s.inst) renderTrace(s.inst);
  if (s.micro) renderWave(s.micro);
}

// ------------------------------------------------------------ trace and waveform
function renderTrace(rows) {
  const t = el('trace');
  t.textContent = '';
  const head = document.createElement('tr');
  for (const h of ['#', 'PC', 'SP', 'PSW', 'IR', 'instruction']) {
    const th = document.createElement('th'); th.textContent = h; head.appendChild(th);
  }
  t.appendChild(head);
  for (const [n, pc, sp, psw, ir] of rows.slice().reverse()) {
    const tr = document.createElement('tr');
    for (const v of [String(n), oct(pc, 6), oct(sp, 6), oct(psw, 3), oct(ir, 6), disasm(ir, pc)]) {
      const td = document.createElement('td'); td.textContent = v; tr.appendChild(td);
    }
    t.appendChild(tr);
  }
}
const NS = 'http://www.w3.org/2000/svg';
function svgEl(tag, attrs, text) {
  const e = document.createElementNS(NS, tag);
  for (const [k, v] of Object.entries(attrs)) e.setAttribute(k, v);
  if (text !== undefined) e.textContent = text;
  return e;
}
// One lane per signal; a bus lane draws a hexagon per value run, labelled in
// octal when it is wide enough. TRACE is a one-bit lane.
function renderWave(micro) {
  const svg = el('wave');
  svg.textContent = '';
  const cw = 26, lh = 26, left = 70, n = micro.length;
  const lanes = [['µADDR', 0, 4], ['Y', 1, 6], ['MAR', 2, 6], ['IR', 4, 6], ['PSW', 3, 3], ['TRACE', 5, 0]];
  const w = left + n * cw + 4, h = lanes.length * lh + 22;
  svg.setAttribute('viewBox', `0 0 ${w} ${h}`);
  svg.setAttribute('width', w);
  svg.setAttribute('height', h);
  for (let i = 0; i <= n; i += 8) {
    svg.appendChild(svgEl('line', { x1: left + i * cw, x2: left + i * cw, y1: 0, y2: h - 18, class: 'grid' }));
    if (i < n) svg.appendChild(svgEl('text', { x: left + i * cw + 2, y: h - 6, class: 'tick' }, `-${n - i}`));
  }
  lanes.forEach(([name, idx, digits], li) => {
    const y0 = li * lh + 4, y1 = y0 + lh - 8, ym = (y0 + y1) / 2;
    svg.appendChild(svgEl('text', { x: 4, y: ym + 4, class: 'lane' }, name));
    if (digits === 0) {
      let d = '';
      micro.forEach((m, i) => {
        const y = m[idx] ? y0 : y1;
        d += `${i ? 'L' : 'M'}${left + i * cw},${y}L${left + (i + 1) * cw},${y}`;
      });
      svg.appendChild(svgEl('path', { d, class: 'bit' }));
      return;
    }
    let i = 0;
    while (i < n) {
      let j = i + 1;
      while (j < n && micro[j][idx] === micro[i][idx]) j++;
      const xa = left + i * cw, xb = left + j * cw, e = 3;
      svg.appendChild(svgEl('path', { d: `M${xa},${ym}L${xa + e},${y0}L${xb - e},${y0}L${xb},${ym}L${xb - e},${y1}L${xa + e},${y1}Z`, class: 'bus' }));
      if (xb - xa >= digits * 7 + 6) svg.appendChild(svgEl('text', { x: xa + 5, y: ym + 4, class: 'val' }, oct(micro[i][idx], digits)));
      i = j;
    }
  });
}

// ------------------------------------------------------------ state and controls
function update(s) {
  if (s.pc === undefined) return;
  render(s);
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
el('halt').addEventListener('click', async () => {
  ui.halt = !ui.halt;
  renderSwitches();
  await command(`HALT ${ui.halt ? 1 : 0}`);
  if (ui.halt) { await command('RUN 2000'); setRunning(false); }
});
el('ldad').addEventListener('click', () => {
  ui.addr = ui.sw & 0o177776; ui.examined = false;
  el('memline').textContent = `address ${oct(ui.addr, 6)}`;
});
el('exam').addEventListener('click', async () => {
  if (ui.examined) ui.addr = (ui.addr + 2) & 0o177776;
  const r = await command(`EXAMINE ${ui.addr.toString(8)}`);
  ui.examined = true;
  el('memline').textContent = `${oct(r.addr, 6)}: ${oct(r.word, 6)}  ${disasm(r.word, r.addr)}`;
});
el('dep').addEventListener('click', async () => {
  if (ui.examined) ui.addr = (ui.addr + 2) & 0o177776;
  await command(`DEPOSIT ${ui.addr.toString(8)} ${ui.sw.toString(8)}`);
  ui.examined = true;
  el('memline').textContent = `${oct(ui.addr, 6)} <- ${oct(ui.sw, 6)}`;
});
el('start').addEventListener('click', async () => {
  setRunning(false);
  await command(`START ${ui.addr.toString(8)}`);
  setRunning(!ui.halt);
});
el('cont').addEventListener('click', async () => { await command('CONT'); setRunning(!ui.halt); if (ui.halt) poll(); });
el('step').addEventListener('click', async () => {
  setRunning(false);
  if (!ui.halt) { ui.halt = true; renderSwitches(); await command('HALT 1'); await command('RUN 2000'); }
  await command('STEP 1');
  await poll();
});
el('demo').addEventListener('click', async () => {
  setRunning(false); await command('LOAD DEMO'); ui.addr = 0o1000; await command('START 1000'); setRunning(!ui.halt);
});
async function sendKeys() {
  const text = el('key-input').value + '\r';
  const hex = Array.from(text).map((c) => (c.charCodeAt(0) & 0x7f).toString(16).padStart(2, '0')).join('');
  el('key-input').value = '';
  await command(`KEY ${hex.slice(0, 64)}`);
  if (!ui.running && !ui.halt) setRunning(true);
}
el('send').addEventListener('click', sendKeys);
el('key-input').addEventListener('keydown', (e) => { if (e.key === 'Enter') sendKeys(); });

renderSwitches();
const boot = JSON.parse(el('bootstrap').textContent || '{}');
update(boot);
poll();
setInterval(() => { if (!ui.running) poll(); }, 1500);
