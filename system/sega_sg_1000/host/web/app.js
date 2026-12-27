// SG-1000 front panel. Convention: system/HOST.md. The RTL produces the
// picture and sound; this page only displays them and forwards controls.
'use strict';

const POLL_MS = 60;
const WAVE_PREFIX = 'TOP.sega_sg_1000.';
const WAVE_SIGNALS = ['clk', 'bus_addr', 'bus_wdata', 'bus_rdata', 'xfer', 'bus_io',
    'int_n', 'vram_addr', 'vram_we', 'hpos_o', 'vpos_o', 'color_o', 'audio_o'];
// TMS9918A colours 0..15 (0 transparent over a black backdrop shows black).
const PALETTE = ['000000', '000000', '21c842', '5edc78', '5455ed', '7d76fc', 'd4524d', '42ebf5',
    'fc5554', 'ff7978', 'd4c154', 'e6ce80', '21b03b', 'c95bba', 'cccccc', 'ffffff']
    .map(hex => [0, 2, 4].map(i => parseInt(hex.slice(i, i + 2), 16)));
// Joypad bits: {button2, button1, right, left, down, up}.
const KEYS = {
    ArrowUp: [0, 1], ArrowDown: [0, 2], ArrowLeft: [0, 4], ArrowRight: [0, 8], KeyZ: [0, 16], KeyX: [0, 32],
    KeyW: [1, 1], KeyS: [1, 2], KeyA: [1, 4], KeyD: [1, 8], KeyG: [1, 16], KeyH: [1, 32],
};
const MIN_HOLD_MS = 120;      // a tap must span at least a few simulated frames
const $ = id => document.getElementById(id);
const context = $('screen').getContext('2d');
const image = context.createImageData(256, 192);
const pads = [0, 0];
const pressed = new Map();
let state = {};
let audio = null;
let audioTime = 0;

async function request(url, body, raw) {
    const init = body === undefined ? {} : {
        method: 'POST',
        headers: {'Content-Type': raw ? 'application/octet-stream' : 'application/json'},
        body: raw ? body : JSON.stringify(body)};
    const response = await fetch(url, init);
    const result = await response.json();
    if (!response.ok) throw new Error(result.error || response.statusText);
    return result;
}

function showError(error) {
    $('error').textContent = error ? error.message : '';
    $('error').hidden = !error;
}

function draw(hex) {
    for (let i = 0; i < 256 * 192; i++) {
        const [r, g, b] = PALETTE[parseInt(hex[2 * i + 1], 16)];
        image.data.set([r, g, b, 255], 4 * i);
    }
    context.putImageData(image, 0, 0);
}

function apply(next) {
    state = next;
    $('status').textContent = next.runnerError ? `stopped: ${next.runnerError}`
        : next.running ? 'running' : 'stopped';
    $('btn_run').textContent = next.running ? 'Stop' : 'Run';
    $('registers').innerHTML = `<tr><th>frame</th><td>${next.frames}</td></tr>` +
        `<tr><th>master clocks</th><td>${next.clocks}</td></tr>` +
        `<tr><th>CPU fault</th><td>${next.fault ? 'yes' : 'no'}</td></tr>`;
    if (next.screen) draw(next.screen);
}

async function act(url, body, raw) {
    try {
        const next = await request(url, body, raw);
        apply(next);
        showError(null);
        return next;
    } catch (error) {
        showError(error);
        return null;
    }
}

const control = body => act('/api/control', body);

async function poll() {
    try {
        apply(await request('/api/state'));
        if (audio) play(await request('/api/audio'));
    } catch (error) {
        $('status').textContent = 'backend unavailable';
    }
    setTimeout(poll, POLL_MS);
}

// Queue the RTL's samples; when the simulation is slower than real time the
// queue runs dry and the gaps are audible.
function play({rate, samples}) {
    const count = samples.length / 2;
    if (!count) return;
    const buffer = audio.createBuffer(1, count, rate);
    const data = buffer.getChannelData(0);
    for (let i = 0; i < count; i++) data[i] = parseInt(samples.slice(2 * i, 2 * i + 2), 16) / 512;
    const source = audio.createBufferSource();
    source.buffer = buffer;
    source.connect(audio.destination);
    audioTime = Math.max(audioTime, audio.currentTime + 0.05);
    source.start(audioTime);
    audioTime += buffer.duration;
}

function sendPads() {
    control({action: 'PAD', p1: pads[0], p2: pads[1]});
}

addEventListener('keydown', event => {
    if (event.target.matches('input, select')) return;
    if (event.code === 'KeyP' && !event.repeat) { event.preventDefault(); pauseDown(); return; }
    const key = KEYS[event.code];
    if (!key) return;
    event.preventDefault();
    if (event.repeat) return;
    pressed.set(event.code, performance.now());
    pads[key[0]] |= key[1];
    sendPads();
});

addEventListener('keyup', event => {
    if (event.code === 'KeyP') { pauseUp(); return; }
    const key = KEYS[event.code];
    if (!key || !pressed.has(event.code)) return;
    const down = pressed.get(event.code);
    setTimeout(() => {
        if (pressed.get(event.code) !== down) return;     // pressed again
        pressed.delete(event.code);
        pads[key[0]] &= ~key[1];
        sendPads();
    }, Math.max(0, MIN_HOLD_MS - (performance.now() - down)));
});

addEventListener('blur', () => { pressed.clear(); pads[0] = pads[1] = 0; sendPads(); });

let pauseAt = 0;
function pauseDown() { pauseAt = performance.now(); control({action: 'PAUSE', value: true}); }
function pauseUp() {
    setTimeout(() => control({action: 'PAUSE', value: false}),
        Math.max(0, MIN_HOLD_MS - (performance.now() - pauseAt)));
}

async function loadWaveform() {
    if (!state.captureVersion) return;
    if (!(await fetch('/surfer/index.html', {method: 'HEAD'})).ok) {
        $('waveform_status').textContent += ' Surfer is not installed here (the project image has it).';
        return;
    }
    $('surfer_frame').hidden = false;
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
$('btn_step').onclick = () => control({action: 'FRAMES', frames: 1});
$('btn_reset').onclick = () => control({action: 'RESET'});
$('btn_pause').onpointerdown = pauseDown;
$('btn_pause').onpointerup = pauseUp;
$('btn_sound').onclick = () => {
    if (audio) { audio.close(); audio = null; $('btn_sound').textContent = 'Sound on'; return; }
    audio = new AudioContext();
    audioTime = 0;
    $('btn_sound').textContent = 'Sound off';
};
$('cart_load').onclick = () => control({action: 'CART', name: $('cart_select').value});
$('cart_file').onchange = async event => {
    const file = event.target.files[0];
    if (file) await act('/api/cart', await file.arrayBuffer(), true);
    event.target.value = '';
};
$('waveform_capture').onclick = async () => {
    $('waveform_capture').disabled = true;
    $('waveform_status').textContent = 'Capturing…';
    const result = await control({action: 'CAPTURE', cycles: parseInt($('capture_cycles').value, 10) || 20000});
    $('waveform_capture').disabled = false;
    if (!result) { $('waveform_status').textContent = ''; return; }
    $('waveform_status').textContent = `Captured up to master clock ${result.clocks}.`;
    $('waveform_download').href = `/waveform.fst?capture=${result.captureVersion}`;
    $('waveform_download').hidden = false;
    loadWaveform();
};
request('/api/roms').then(({roms}) => {
    for (const name of roms) $('cart_select').add(new Option(name, name, false, name === 'diagnostic.sg'));
}).catch(showError);
poll();
