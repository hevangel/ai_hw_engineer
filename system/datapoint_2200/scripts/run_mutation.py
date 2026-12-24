#!/usr/bin/env python3
"""Put one fault at a time into a copy of the RTL and require a test to fail.

    run_mutation.py [numbers]
"""
import os
import shutil
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
WORK = ROOT / 'work/mutation'
I = ['tests/test_instructions.py', '--programs', '12']


def D(*names):
    return ['tests/test_devices.py', *names]


MUTANTS = [
    ('dp_alu.sv', 'assign sum         = a[0] ^ data ^ carry;', 'assign sum         = a[0] ^ data;', I),
    ('dp_alu.sv', '((!a[0] && data) || (carry && (!a[0] || data)))', '((!a[0] && data) || (carry && !a[0]))', I),
    ('dp_alu.sv', 'shift_right ? a[0] : a[7]', 'shift_right ? a[7] : a[0]', I),
    ('dp_alu.sv', "(op == 3'd7) ? a[0] : result", 'result', I),
    ('dp_decode.sv', "(flag == ir[5])", "(flag != ir[5])", I),
    ('dp_decode.sv', "(ir == 8'o377) || ", '', I),
    ('dp_address.sv', "else if (stack_down) sp <= sp - 4'd1;", "else if (stack_down) sp <= sp;", I),
    ('dp_address.sv', 'address <= temp[12:0];', "address <= {1'b0, temp[11:0]};", I),
    ('dp_processor.sv', 'else if (mem_stop) mem_clocks <= 1\'b0;', '', I),
    ('dp_processor.sv', '.hl({reg_h[4:0], reg_l})', ".hl({1'b0, reg_h[3:0], reg_l})", I),
    ('dp_registers.sv', '(rd[i] || wr[i])', 'wr[i]', I),
    ('dp_display.sv', "x == 7'd95", "x == 7'd94", D('display_rate', 'display_line_time')),
    ('dp_display.sv', "(rolling ? 8'd143 : 8'd63)", "(rolling ? 8'd142 : 8'd63)", D('display_roll')),
    ('dp_display.sv', "if (visible && (x == 7'd79)) erasing_line <= 1'b0;", '', D('display_erase_line')),
    ('dp_display.sv', '(match && cursor_on && running && cps_7_5)', '(match && cursor_on && cps_7_5)', D('display_lights_cursor')),
    ('dp_keyboard.sv', "end else if (taken) begin", "end else if (1'b0) begin", D('keyboard')),
    ('dp_interface.sv', "if (cmd[9])  sense_data <= 1'b0;", '', D('keyboard')),
    ('dp_cassette.sv', "(div == 6'd39)", "(div == 6'd38)", D('cassette_rate_reverse')),
    ('dp_cassette.sv', "(next_window[13:11] == 3'b010)", "1'b1", D('cassette_rate_reverse', 'cassette_write_read')),
    ('dp_cassette.sv', 'reverse     <= bsp || sb;', "reverse     <= sb;", D('cassette_rate_reverse')),
    ('dp_cassette.sv', '&& !write_protect[deck]) begin', ') begin', D('cassette_status')),
    ('dp_cassette.sv', "!moving && settle == 9'd0};", "!moving && settle == 9'd0 && !on_leader};", D('cassette_write_after_rewind')),
    ('dp_cassette.sv', 'stop_at_gap <= rbk || bsp;', "stop_at_gap <= 1'b1;", D('cassette_slew_stop')),
    ('dp_restart.sv', " && eor_q == 3'd0", '', D('restart_auto')),
    ('dp_restart.sv', 'assign inc_p    = mem_write && strobe2;', "assign inc_p    = 1'b0;", D('restart')),
    ('dp_speaker.sv', 'beep || click', 'click', D('speaker')),
]


def run(item):
    n, (name, old, new, test) = item
    where = WORK / f'{n:02}'
    shutil.rmtree(where, ignore_errors=True)
    for part in ('src', 'tests', 'scripts', 'host'):
        shutil.copytree(ROOT / part, where / part, ignore=shutil.ignore_patterns('__pycache__'))
    path = where / 'src' / name
    text = path.read_text()
    if text.count(old) < 1:
        return n, name, 'ERROR: text to change not found', old
    path.write_text(text.replace(old, new))
    env = {**os.environ, 'JOBS': '1', 'VERILATOR_FLAGS': '-Wno-fatal'}
    build = subprocess.run(['sh', 'scripts/build.sh'], cwd=where, env=env, capture_output=True, text=True)
    if build.returncode:
        return n, name, 'ERROR: does not build', build.stdout[-300:]
    try:
        test = subprocess.run([sys.executable, *test], cwd=where, env=env, capture_output=True, text=True, timeout=300)
        killed = test.returncode != 0
    except subprocess.TimeoutExpired:
        killed = True
    shutil.rmtree(where, ignore_errors=True)
    return n, name, 'killed' if killed else 'SURVIVED', f'{old!r} -> {new!r}'


def main():
    chosen = [m for m in enumerate(MUTANTS) if len(sys.argv) < 2 or str(m[0]) in sys.argv[1:]]
    with ThreadPoolExecutor(int(os.environ.get('JOBS', os.cpu_count() or 1))) as pool:
        results = list(pool.map(run, chosen))
    for n, name, verdict, detail in results:
        print(f'{n:2} {verdict:9} {name}: {detail}')
    killed = sum(r[2] == 'killed' for r in results)
    print(f'Mutation: {killed} of {len(results)} faults noticed')
    sys.exit(killed != len(results))


if __name__ == '__main__':
    main()
