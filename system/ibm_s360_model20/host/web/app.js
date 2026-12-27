async function api(url, body) {
  const opts = body ? { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(body) } : {};
  const r = await fetch(url, opts);
  const d = await r.json();
  if (r.ok) render(d);
  return d;
}
function render(s) {
  if (!s || !s.lamps) return;
  ['system', 'manual', 'wait', 'check'].forEach(k => {
    document.getElementById('lamp-' + k).classList.toggle('on', !!s.lamps[k]);
  });
  document.getElementById('cycles').textContent = 'CYC: ' + s.cycles;
  document.getElementById('psw').textContent = s.psw;
  document.getElementById('insns').textContent = s.insnCount;
  document.getElementById('panel-data').textContent = 'DATA: ' + s.panelData;
  document.getElementById('printer').textContent = s.printer || '(no output yet)';
  document.getElementById('fst-ver').textContent = 'v' + s.captureVersion;
  const g = document.getElementById('gprs');
  g.innerHTML = Object.entries(s.gprs).map(([k, v]) => `<div class="reg-box"><span class="lbl">${k}</span><span>${v}</span></div>`).join('');
}
function panel(action) { api('/api/panel', { action }); }
function displayMem() { api('/api/panel', { action: 'DISPLAY', addr: document.getElementById('addr').value }); }
function alterMem() { api('/api/panel', { action: 'ALTER', addr: document.getElementById('addr').value, data: document.getElementById('data').value }); }
function captureFst() { api('/api/capture', { cycles: 200 }); }
api('/api/state');
