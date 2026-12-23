// Front panel for datapoint_2200. Convention: system/HOST.md.
// The server runs the simulator on its own; polling only refreshes the view,
// so the loop is chained (never overlapping) and its rate is a display choice.
'use strict';

const POLL_MS = 100;
const WAVE_PREFIX = 'TOP.system_top.';       // FST scope of the RTL top
const WAVE_SIGNALS = ['clk', 'rst_n'];       // signals Surfer adds after loading
const $ = id => document.getElementById(id);
let state = {};

async function request(url, body) {
    const init = body === undefined ? {} : {
        method: 'POST', headers: {'Content-Type': 'application/json'}, body: JSON.stringify(body)};
    const response = await fetch(url, init);
    const result = await response.json();
    if (!response.ok) throw new Error(result.error || response.statusText);
    return result;
}

function showError(error) {
    $('error').textContent = error ? error.message : '';
    $('error').hidden = !error;
}

function apply(next) {
    state = next;
    $('status').textContent = next.runnerError ? `stopped: ${next.runnerError}`
        : next.running ? 'running' : 'stopped';
    $('btn_run').textContent = next.running ? 'Stop' : 'Run';
    $('registers').innerHTML = `<tr><th>cycles</th><td>${next.cycles ?? '–'}</td></tr>`;
    if (next.tx && next.tx.length) {         // drains arrive exactly once: append, never replace
        const out = $('console_out');
        out.textContent += String.fromCharCode(...next.tx);
        out.scrollTop = out.scrollHeight;
    }
}

async function control(body) {
    try {
        apply(await request('/api/control', body));
        showError(null);
        return state;
    } catch (error) {
        showError(error);
        return null;
    }
}

async function poll() {
    try {
        apply(await request('/api/state'));
    } catch (error) {
        $('status').textContent = 'backend unavailable';
    }
    setTimeout(poll, POLL_MS);
}

function loadWaveform() {
    if (!state.captureVersion) return;
    const frame = $('surfer_frame');
    const url = new URL('/surfer/', location.origin);
    url.searchParams.set('load_url', `${location.origin}/waveform.fst?capture=${state.captureVersion}`);
    frame.src = url.href;
    const source = frame.src;
    frame.onload = () => {
        let attempts = 0;
        const ready = setInterval(() => {
            if (frame.src !== source) { clearInterval(ready); return; }
            if (typeof frame.contentWindow?.inject_message === 'function') {
                clearInterval(ready);
                const commands = WAVE_SIGNALS.map(name => `variable_add ${WAVE_PREFIX}${name}`).join('\n');
                const message = JSON.stringify({LoadCommandFromData:
                    Array.from(new TextEncoder().encode(commands + '\n'))});
                frame.contentWindow.postMessage({command: 'InjectMessage', message}, location.origin);
            } else if (++attempts >= 150) {
                clearInterval(ready);
                $('waveform_status').textContent = 'Surfer did not start; capture again to retry.';
            }
        }, 100);
    };
}

$('btn_run').onclick = () => control({action: 'RUN', value: !state.running});
$('btn_reset').onclick = () => control({action: 'RESET'});
$('console_form').onsubmit = event => {
    event.preventDefault();
    const text = $('console_in').value + '\r';
    $('console_in').value = '';
    control({action: 'KEY', keys: Array.from(new TextEncoder().encode(text)).slice(0, 128)});
};
$('waveform_capture').onclick = async () => {
    $('waveform_capture').disabled = true;
    $('waveform_status').textContent = 'Capturing…';
    const result = await control({action: 'CAPTURE', cycles: parseInt($('capture_cycles').value, 10) || 4096});
    $('waveform_capture').disabled = false;
    if (!result) { $('waveform_status').textContent = ''; return; }
    $('waveform_status').textContent = `Captured up to cycle ${result.cycles}.`;
    $('waveform_download').href = `/waveform.fst?capture=${result.captureVersion}`;
    $('waveform_download').hidden = false;
    loadWaveform();
};
poll();
