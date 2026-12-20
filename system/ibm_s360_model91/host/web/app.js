async function api(url, body) {
  const opts = body ? { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(body) } : {};
  const r = await fetch(url, opts);
  const d = await r.json();
  if (r.ok) render(d);
  return d;
}
function render(s) {
  if (!s || !s.lamps) return;
  ['system', 'manual', 'wait', 'load'].forEach(k => {
    document.getElementById('lamp-' + k).classList.toggle('on', !!s.lamps[k]);
  });
  document.getElementById('cycles').textContent = 'CYC: ' + s.cycles;
  document.getElementById('psw').textContent = s.psw;
  document.getElementById('panel-data').textContent = 'DATA: ' + s.panelData;
  document.getElementById('printer').textContent = '1403: ' + (s.printer || '(empty)');
  document.getElementById('console').textContent = '1052: ' + (s.console || '(empty)');
  document.getElementById('fst-ver').textContent = 'v' + s.captureVersion;
  document.getElementById('gprs').innerHTML = s.gprs.map((v, i) => `<div class="reg-box"><span class="lbl">R${i}</span><span>${v}</span></div>`).join('');
  document.getElementById('fprs').innerHTML = s.fprs.map((v, i) => `<div class="reg-box"><span class="lbl">F${i*2}</span><span>${v}</span></div>`).join('');
  if (s.cache && document.getElementById('c-hits')) {
    const h = s.cache.hits, ms = s.cache.misses;
    document.getElementById('c-hits').textContent = h;
    document.getElementById('c-misses').textContent = ms;
    document.getElementById('c-rate').textContent = (h + ms > 0 ? ((100 * h / (h + ms)).toFixed(1) + '%') : '0%');
  }
  if (s.dat && document.getElementById('dat-pa')) {
    document.getElementById('dat-pa').textContent = s.dat.pa;
    document.getElementById('dat-hit').textContent = String(s.dat.hit);
    document.getElementById('dat-exc').textContent = s.dat.exc ? ('0x' + s.dat.code) : 'none';
  }
  if (s.tomasulo && document.getElementById('tom-tag')) {
    document.getElementById('tom-tag').textContent = s.tomasulo.firstTag;
    document.getElementById('tom-f0').textContent = s.tomasulo.f0;
    document.getElementById('tom-f4').textContent = s.tomasulo.f4;
    document.getElementById('tom-f6').textContent = s.tomasulo.f6;
  }
  if (document.getElementById('t2741')) {
    document.getElementById('t2741').textContent = s.t2741 || '(no 2741 output yet)';
  }
}
function panel(action) { api('/api/panel', { action }); }
function displayMem() { api('/api/panel', { action: 'DISPLAY', addr: document.getElementById('addr').value }); }
function alterMem() { api('/api/panel', { action: 'ALTER', addr: document.getElementById('addr').value, data: document.getElementById('data').value }); }
function captureFst() { api('/api/capture', { cycles: 200 }); }
function datXlate() { api('/api/dat', { action: 'XLATE', va: document.getElementById('dat-va').value }); }
function datPurge() { api('/api/dat', { action: 'PURGE' }); }
function runTomasulo() { api('/api/tomasulo', {}); }
api('/api/state');
