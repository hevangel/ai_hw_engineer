// Datapoint 2200 panel. Convention: system/HOST.md. The picture is drawn from
// the dots the RTL sent to the tube; nothing here knows what a character is.
'use strict';

const POLL_MS = 80;
const COLUMNS = 80, LINES = 12, CELL_W = 7, CELL_H = 11;
const WAVE_PREFIX = 'TOP.datapoint_2200_top.';
const WAVE_SIGNALS = ['step', 'phase', 'address', 'fetching', 'executing', 'ir', 'a', 'flags', 'word_select',
    'mem_clocks', 'bus_data', 'mem_write', 'instruction_end', 'beam_valid', 'beam_char', 'tape_bit'];
const $ = id => document.getElementById(id);
const oct = (v, n) => v.toString(8).padStart(n, '0');
let state = {}, debug = false, last = {time: 0, cycles: 0}, audio = null;

async function request(url, body, raw) {
    const init = body === undefined ? {} : {method: 'POST', body: raw ? body : JSON.stringify(body)};
    const response = await fetch(url, init);
    const result = await response.json();
    if (!response.ok) throw new Error(result.error || response.statusText);
    return result;
}
function showError(error) {
    $('error').textContent = error ? error.message : '';
    $('error').hidden = !error;
}
async function attempt(action) {
    try { const result = await action(); showError(null); return result; } catch (error) { showError(error); return null; }
}
const control = body => attempt(async () => { const next = await request('/api/control', body); apply(next); return next; });

function beep() {
    if (!audio) return;
    const tone = audio.createOscillator(), gain = audio.createGain();
    tone.type = 'square'; tone.frequency.value = 1500; gain.gain.value = 0.05;
    tone.connect(gain).connect(audio.destination);
    tone.start(); tone.stop(audio.currentTime + 0.1);
}

function apply(next) {
    state = next;
    $('status').textContent = next.runnerError ? `stopped: ${next.runnerError}` : !next.running ? 'clock paused'
        : next.rebooting ? 'restarting from deck 1' : next.running_light ? 'running' : 'halted';
    for (const [id, field] of [['run', 'running_light'], ['halt', 'halt_light'], ['keyboard', 'keyboard_light'], ['display', 'display_light']])
        $(`light_${id}`).classList.toggle('on', !!next[field]);
    document.querySelectorAll('.deck').forEach((box, i) => {
        const deck = next.decks?.[i];
        if (!deck) return;
        const moving = next.tape.moving && next.tape.deck === i + 1;
        box.querySelector('.reel i').style.width = deck.loaded ? `${100 * deck.position / deck.length}%` : '0';
        box.querySelector('.reel').classList.toggle('moving', !!moving);
        box.querySelector('.name').textContent = deck.loaded
            ? `${next.names?.[i] || 'cassette'} · ${moving ? (next.tape.fast ? 'rewinding' : next.tape.reverse ? 'reverse' : 'forward') : 'stopped'}` : 'empty';
        for (const name of ['eject', 'save']) box.querySelector(`.${name}`).disabled = !deck.loaded;
    });
    if (next.beeps?.length) beep();
    $('clock').textContent = next.running ? 'Pause clock' : 'Start clock';
    const now = performance.now();
    if (now - last.time > 1000) {
        if (next.running && last.time) $('rate').textContent = `${((next.cycles - last.cycles) / (now - last.time) / 4920).toFixed(2)} × real speed`;
        last = {time: now, cycles: next.cycles};
    }
    if (debug) showRegisters(next);
}
function showRegisters(s) {
    const rows = [['P', oct(s.p, 5)], ['IR', oct(s.ir, 3)], ...'abcdehl'.split('').map(r => [r.toUpperCase(), oct(s[r], 3)]),
        ['Flags', ['C', 'Z', 'S', 'P'].map((f, i) => s.flags >> i & 1 ? f : '–').join(' ')],
        ['Stack', s.sp], ['Memory word', oct(s.mem_word, 2)], ['Memory clocks', s.mem_clocks ? 'on' : 'held'],
        ['Cursor', `${s.cursor[0]},${s.cursor[1]} ${s.cursor[2] ? 'on' : 'off'}`], ['Tape status', oct(s.tape.status, 3)],
        ['Instructions', s.instructions.toLocaleString('en')], ['Clocks', s.cycles.toLocaleString('en')]];
    $('registers').innerHTML = rows.map(([k, v]) => `<tr><th>${k}</th><td>${v}</td></tr>`).join('');
}

const context = $('screen').getContext('2d');
const image = context.createImageData(COLUMNS * CELL_W, LINES * CELL_H);
let shown = '';
function draw(dots) {
    if (dots === shown) return;
    shown = dots;
    image.data.fill(0);
    for (let cell = 0, at = 0; cell < COLUMNS * LINES; cell++) {
        const left = cell % COLUMNS * CELL_W + 1, top = Math.floor(cell / COLUMNS) * CELL_H + 2;
        for (let col = 0; col < 5; col++, at += 2) {
            const bits = parseInt(dots.substr(at, 2), 16);
            for (let row = 0; row < 7; row++) if (bits >> row & 1) {
                const p = ((top + row) * image.width + left + col) * 4;
                image.data[p] = 0x59; image.data[p + 1] = 0xf2; image.data[p + 2] = 0x8c; image.data[p + 3] = 255;
            }
        }
    }
    context.putImageData(image, 0, 0);
}
async function showMemory() {
    if ($('follow').checked) $('address').value = oct(state.p & ~7, 5);
    const address = parseInt($('address').value, 8);
    if (!(address >= 0 && address < 8192)) return;
    const {mem, stack} = await request(`/api/memory?address=${address}&count=128`);
    const lines = [];
    for (let i = 0; i < mem.length / 2; i += 8) {
        const bytes = mem.substr(i * 2, 16).match(/../g).map(h => parseInt(h, 16));
        lines.push(`${oct(address + i, 5)}  ${bytes.map(b => oct(b, 3)).join(' ')}  ${bytes.map(b => b > 31 && b < 127 ? String.fromCharCode(b) : '·').join('')}`);
    }
    $('memory').textContent = lines.join('\n');
    // The board keeps the address of each CALL; the return is three bytes on.
    $('stack').textContent = Array.from({length: 15}, (_, i) => oct(stack[state.sp - 1 - i & 15] + 3 & 8191, 5)).join('\n');
}
async function poll() {
    try {
        apply(await request('/api/state'));
        draw((await request('/api/screen')).dots);
        if (debug) await showMemory();
    } catch (error) {
        $('status').textContent = 'backend unavailable';
    }
    setTimeout(poll, POLL_MS);
}

// ---- machine controls
for (const [id, action] of [['key_run', 'RUN_KEY'], ['key_stop', 'STOP_KEY'], ['key_restart', 'RESTART'], ['power', 'POWER']])
    $(id).onclick = () => control({action});
const held = {keyboard: false, display: false};
function hold(name, down) {
    if (held[name] === down) return;
    held[name] = down;
    $(`key_${name}`).classList.toggle('down', down);
    control({action: 'HOLD', ...held});
}
for (const name of ['keyboard', 'display']) {
    const button = $(`key_${name}`);
    button.onpointerdown = event => { button.setPointerCapture(event.pointerId); hold(name, true); };
    button.onpointerup = button.onpointercancel = button.onblur = () => hold(name, false);
    button.onkeydown = event => { if (event.key === ' ') { event.preventDefault(); hold(name, true); } };
    button.onkeyup = event => { if (event.key === ' ') hold(name, false); };
}
document.querySelectorAll('[data-code]').forEach(button => { button.onclick = () => control({action: 'KEY', keys: [+button.dataset.code]}); });
const SPECIAL = {Enter: 13, Backspace: 8, Escape: 24, Delete: 127}, HOLDS = {F1: 'keyboard', F2: 'display'};
$('screen').onkeydown = event => {
    if (event.ctrlKey || event.metaKey || event.altKey) return;
    if (HOLDS[event.key]) { event.preventDefault(); hold(HOLDS[event.key], true); return; }
    const code = SPECIAL[event.key] ?? (event.key.length === 1 && event.key < '\x7f' ? event.key.charCodeAt(0) : null);
    if (code === null) return;
    event.preventDefault();
    control({action: 'KEY', keys: [code]});
};
$('screen').onkeyup = event => { if (HOLDS[event.key]) hold(HOLDS[event.key], false); };
$('screen').onblur = () => { hold('keyboard', false); hold('display', false); };
document.addEventListener('pointerdown', () => { audio ??= new AudioContext(); }, {once: true});
document.querySelectorAll('.deck').forEach(box => {
    const deck = +box.dataset.deck;
    box.querySelector('input[type=file]').onchange = async event => {
        const file = event.target.files[0];
        event.target.value = '';
        if (!file) return;
        const options = new URLSearchParams({deck, name: file.name, protect: +box.querySelector('.protect').checked,
            auto: +(box.querySelector('.auto')?.checked ?? false)});
        await attempt(async () => apply(await request(`/api/tape?${options.toString().replaceAll('+', '%20')}`, file, true)));
    };
    box.querySelector('.blank').onclick = () => control({action: 'BLANK', deck});
    box.querySelector('.eject').onclick = () => control({action: 'EJECT', deck});
    box.querySelector('.save').onclick = () => {
        const link = document.createElement('a');
        link.href = `/api/cassette?deck=${deck}`; link.download = `deck${deck}.tap`; link.click();
    };
});

// ---- engineering controls
function mode(engineering) {
    debug = engineering;
    $('debug').hidden = !engineering;
    $('mode_debug').setAttribute('aria-pressed', engineering);
    $('mode_machine').setAttribute('aria-pressed', !engineering);
}
$('mode_machine').onclick = () => mode(false);
$('mode_debug').onclick = () => mode(true);
const paused = async body => { if (state.running) await control({action: 'RUN', value: false}); return control(body); };
$('clock').onclick = () => control({action: 'RUN', value: !state.running});
$('step').onclick = () => paused({action: 'STEP', count: 1});
$('word').onclick = () => paused({action: 'WORD', count: 1});
$('go').onclick = async () => {
    const result = await paused({action: 'UNTIL', address: parseInt($('until').value, 8)});
    if (result && !result.hit) showError(new Error('Address not reached in five seconds of machine time.'));
};
$('speed').onchange = () => control({action: 'SPEED', percent: +$('speed').value});
$('poke').onclick = () => control({action: 'POKE', address: parseInt($('poke_a').value, 8), value: parseInt($('poke_v').value, 8)});

function loadWaveform(version) {
    const frame = $('surfer_frame'), url = new URL('/surfer/', location.origin);
    url.searchParams.set('load_url', `${location.origin}/waveform.fst?capture=${version}`);
    frame.hidden = false;
    frame.src = url.href;
    const source = frame.src;
    frame.onload = () => {
        let attempts = 0;
        const ready = setInterval(() => {
            if (frame.src !== source) { clearInterval(ready); return; }
            if (typeof frame.contentWindow?.inject_message === 'function') {
                clearInterval(ready);
                const send = message => frame.contentWindow.postMessage(
                    {command: 'InjectMessage', message: JSON.stringify(message)}, location.origin);
                for (const part of ['SetSidePanelVisible', 'SetMenuVisible', 'SetOverviewVisible']) send({[part]: false});
                const commands = WAVE_SIGNALS.map(name => `variable_add ${WAVE_PREFIX}${name}`).join('\n') + '\nzoom_fit\n';
                send({LoadCommandFromData: Array.from(new TextEncoder().encode(commands))});
            } else if (++attempts >= 150) {
                clearInterval(ready);
                $('waveform_status').textContent = 'Surfer did not start; the FST file can still be downloaded.';
            }
        }, 100);
    };
}
$('waveform_capture').onclick = async () => {
    $('waveform_capture').disabled = true;
    $('waveform_status').textContent = 'Capturing…';
    const result = await control({action: 'CAPTURE', cycles: parseInt($('capture_cycles').value, 10)});
    $('waveform_capture').disabled = false;
    $('waveform_status').textContent = result ? `Captured up to clock ${result.cycles.toLocaleString('en')}.` : '';
    if (!result) return;
    $('waveform_download').href = `/waveform.fst?capture=${result.captureVersion}`;
    $('waveform_download').hidden = false;
    loadWaveform(result.captureVersion);
};
poll();
