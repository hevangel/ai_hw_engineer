#!/usr/bin/env python3
"""Fetch immutable physical-chip fixtures for the 80186 execution unit.

Two independent corpora are converted without interpretation (expected
results are copied from the hardware captures, never computed here):

* SingleStepTests/8086 (physical 8086) for the instructions the 80186
  executes identically to the 8086.
* SingleStepTests/80286 real-mode captures for the 80186 additions
  (60-62, 68-6F, C0/C1, C8/C9, D2/D3 with 5-bit counts) that the
  80286 executes identically in real mode.

Every excluded record is tallied by reason in work/vector_selection.json.
"""
import concurrent.futures
import gzip
import hashlib
import json
import os
import struct
import sys
import urllib.parse
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT.parents[1] / 'intel_80286/scripts'))
from hardware_moo import parse_moo  # noqa: E402

COMMIT_8086 = 'e71c68d215a6bb8c356bd4cb3842de3bef345ca9'
COMMIT_286 = '9cfe9fa10a10738dc41c9c3f7c3402ec052d6642'
CACHE = ROOT / 'work/reference'
WORK = ROOT / 'work'
REGS = 'ax cx dx bx sp bp si di es cs ss ds ip flags'.split()
PREFIXES = {0x26, 0x2e, 0x36, 0x3e, 0xf0, 0xf1, 0xf2, 0xf3}
ALLOWED_HOSTS = {'raw.githubusercontent.com', 'api.github.com'}
PER_FILE = int(os.environ.get('I80186_VECTORS_PER_FILE', '200'))
# 8086 opcodes whose behaviour the 80186 deliberately changes: 0F (POP CS ->
# #UD), 60-6F (Jcc aliases -> PUSHA/POPA/BOUND/PUSH imm/IMUL/INS/OUTS),
# C0/C1 (RET aliases -> shift imm8), C8/C9 (RET far aliases -> ENTER/LEAVE).
CHANGED_80186 = {0x0f, *range(0x60, 0x70), 0xc0, 0xc1, 0xc8, 0xc9}
# 286 real-mode files that carry 80186-compatible new instructions.
NEW_FILES = ['60', '61', '62', '68', '69', '6A', '6B', '6C', '6D', '6E', '6F', 'C8', 'C9'] + \
    [f'{o}.{r}' for o in ('C0', 'C1', 'D2', 'D3') for r in range(8)]


class _NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        raise ValueError('redirect refused: ' + newurl)


_OPENER = urllib.request.build_opener(_NoRedirect)


def retrieve(url):
    parsed = urllib.parse.urlsplit(url)
    if parsed.scheme != 'https' or parsed.hostname not in ALLOWED_HOSTS:
        raise ValueError('download host not allowed: ' + url)
    with _OPENER.open(url, timeout=90) as response:
        return response.read()


def pinned_tree(repo, commit):
    cache = CACHE / repo / 'tree.json'
    cache.parent.mkdir(parents=True, exist_ok=True)
    if not cache.exists():
        cache.write_bytes(retrieve(f'https://api.github.com/repos/SingleStepTests/{repo}/git/trees/{commit}?recursive=1'))
    tree = json.loads(cache.read_bytes())
    if tree['sha'] != commit or tree.get('truncated'):
        raise ValueError('Wrong or incomplete pinned source tree')
    return {x['path']: x for x in tree['tree'] if x['type'] == 'blob'}


def fetch(repo, commit, entries, path):
    dest = CACHE / repo / path
    data = dest.read_bytes() if dest.exists() else retrieve(
        f'https://raw.githubusercontent.com/SingleStepTests/{repo}/{commit}/{path}')
    blob = hashlib.sha1(f'blob {len(data)}\0'.encode() + data).hexdigest()
    if blob != entries[path]['sha']:
        raise ValueError(f'Pinned Git blob mismatch: {repo}/{path}')
    dest.parent.mkdir(parents=True, exist_ok=True)
    dest.write_bytes(data)
    return data


def memory_writes(cycles):
    writes = []
    address = bhe = None
    for cycle in cycles:
        if cycle[0] & 1:
            address, bhe = cycle[1], cycle[5]
        if cycle[8] == 'Tw':
            raise ValueError('Unexpected wait states in the pinned no-wait corpus')
        if cycle[8] == 'T3' and (cycle[3][1] == 'A' or cycle[4][1] == 'A'):
            space = (1 << 20) if cycle[4][1] == 'A' else 0
            if not address & 1:
                writes.append((address | space, cycle[6] & 255))
            if not bhe:
                writes.append((address | 1 | space, cycle[6] >> 8))
    return writes


def emit(stream, label, initial, final, flags_mask, init_ram, final_ram, writes, masks, queue_code):
    label = label.encode()
    stream.write(struct.pack('<H', len(label))); stream.write(label)
    stream.write(struct.pack('<14H', *(initial[r] for r in REGS)))
    stream.write(struct.pack('<14H', *(final[r] for r in REGS)))
    stream.write(struct.pack('<H', flags_mask))
    for pairs in (init_ram, final_ram, writes, masks, queue_code):
        stream.write(struct.pack('<I', len(pairs)))
        for address, value in pairs:
            stream.write(struct.pack('<IB', address, value))


def code_pairs(initial, code, queue):
    out = list(enumerate(queue))
    out += [((1 << 20) | (((initial['cs'] << 4) + ((initial['ip'] + i) & 65535)) & 0xfffff), v)
            for i, v in enumerate(code)]
    return out


def corpus_8086(excl, files_report, groups):
    entries = pinned_tree('8086', COMMIT_8086)
    selected = [p for p in entries if p.startswith('v1/') and p.endswith('.json.gz')]
    meta_path = 'v1/metadata.json'
    for p in selected + [meta_path, 'LICENSE']:
        pass
    with concurrent.futures.ThreadPoolExecutor(max_workers=6) as pool:
        blobs = dict(zip(selected + [meta_path, 'LICENSE'],
                         pool.map(lambda p: fetch('8086', COMMIT_8086, entries, p),
                                  selected + [meta_path, 'LICENSE'])))
    metadata = json.loads(blobs[meta_path])['opcodes']
    total = 0
    with (WORK / 'vectors_8086.bin').open('wb') as stream:
        stream.write(b'I186V1\x01\0')
        for path in sorted(selected):
            count = 0
            for test in json.loads(gzip.decompress(blobs[path])):
                if count >= PER_FILE:
                    break
                code = test['bytes']; pos = 0
                while pos < len(code) and code[pos] in PREFIXES:
                    pos += 1
                reason = None
                if pos == len(code):
                    reason = 'prefix-only record'
                else:
                    op = code[pos]; info = metadata[f'{op:02X}']
                    reg = (code[pos+1] >> 3) & 7 if 'reg' in info else None
                    if 'reg' in info:
                        info = {**info, **info['reg'].get(str(reg), {})}
                    if op in CHANGED_80186:
                        reason = '80186 deliberately changes this 8086 opcode'
                    elif info.get('status') not in {'normal', 'fpu', 'alias', 'undocumented'} and not (
                            info.get('status') == 'undefined' and op in {0x8f, 0xc6, 0xc7}):
                        reason = 'upstream unimplemented encoding'
                    elif op in {0x8d, 0xc4, 0xc5} and code[pos+1] >> 6 == 3:
                        reason = 'invalid far-pointer/LEA register form'
                    elif op == 0xfe and reg > 1:
                        reason = 'unimplemented FE group extension'
                    elif op == 0xff and reg in {3, 5} and code[pos+1] >> 6 == 3:
                        reason = 'invalid far-indirect register form'
                    elif op == 0xff and reg == 7:
                        reason = '80186 raises #UD for FF /7 (8086 PUSH alias)'
                    elif op == 0xf1 or (op == 0x8e and (code[pos+1] >> 3) & 7 == 1):
                        reason = '80186 raises #UD for 0F1h/MOV CS (undocumented 8086 forms)'
                    elif op in {0xd2, 0xd3} and test['initial']['regs']['cx'] & 255 >= 32:
                        reason = '80186 masks shift counts to 5 bits (8086 uses 8)'
                    elif op in {0xd0, 0xd1, 0xd2, 0xd3} and reg == 6:
                        reason = '8086 SETMO alias is undefined on the 80186'
                    elif any(b in {0xf2, 0xf3} for b in code[:pos]) and op in {0xf6, 0xf7} and reg in {4, 5, 6, 7}:
                        reason = '8086 REP/MUL/DIV sign quirk not guaranteed on the 80186'
                    if reason is None:
                        initial = test['initial']['regs']
                        ram = dict(test['initial']['ram'])
                        if any(ram.get(((initial['cs'] << 4) + ((initial['ip'] + i) & 65535)) & 0xfffff) != v
                               for i, v in enumerate(code)):
                            reason = 'instruction queue differs from fetchable RAM'
                if reason:
                    excl[reason] = excl.get(reason, 0) + 1
                    continue
                initial = test['initial']['regs']
                final = {**initial, **test['final']['regs']}
                flags_mask = info.get('flags-mask', 65535)
                if op in {0xd2, 0xd3} and initial['cx'] & 255 <= 1:
                    if initial['cx'] & 255 == 0:
                        flags_mask = 65535
                    elif ((code[pos+1] >> 3) & 7) != 6:
                        flags_mask |= 0x800
                byte_masks = {}
                if (op == 0xd4 or op in {0xf6, 0xf7} and (code[pos+1] >> 3) & 7 >= 6) and \
                        final['sp'] == (initial['sp'] - 6) & 65535:
                    for i in range(2):
                        address = ((initial['ss'] << 4) + ((initial['sp'] - 2 + i) & 65535)) & 0xfffff
                        byte_masks[address] = (flags_mask >> (8 * i)) & 255
                emit(stream, f'8086:{Path(path).name}:{test.get("test_num", test.get("idx", count))} {test["name"]}',
                     initial, final, flags_mask, test['initial']['ram'], test['final']['ram'],
                     memory_writes(test['cycles']), list(byte_masks.items()),
                     code_pairs(initial, code, test['initial']['queue']))
                if reg is not None:
                    groups[f'{op:02X}.{reg}'] = groups.get(f'{op:02X}.{reg}', 0) + 1
                count += 1; total += 1
            files_report['8086/' + path] = count
    return total


def corpus_286(excl, files_report, groups):
    entries = pinned_tree('80286', COMMIT_286)
    paths = [f'v1_real_mode/{n}.MOO.gz' for n in NEW_FILES]
    for p in paths + ['revocation_list.txt', 'LICENSE']:
        if p not in entries:
            raise ValueError('pinned 80286 tree lacks ' + p)
    revoked = {l.strip() for l in fetch('80286', COMMIT_286, entries, 'revocation_list.txt').decode().splitlines()
               if l.strip() and not l.startswith('#')}
    fetch('80286', COMMIT_286, entries, 'LICENSE')
    total = 0
    with (WORK / 'vectors_80286.bin').open('wb') as stream:
        stream.write(b'I186V1\x00\0')
        for path in paths:
            data = gzip.decompress(fetch('80286', COMMIT_286, entries, path))
            count = 0
            for test in parse_moo(data)['tests']:
                if count >= PER_FILE:
                    break
                code = test['bytes']; pos = 0
                while pos < len(code) and code[pos] in PREFIXES:
                    pos += 1
                op = code[pos]
                reason = None
                ini, fin = test['initial'], test['final']
                if test['hash'] in revoked:
                    reason = 'upstream revoked physical capture'
                elif 'exception' in test:
                    reason = 'exception-bearing 286 capture (286 vector/error-code semantics differ)'
                elif set(ini['regs']) != set(REGS):
                    reason = 'incomplete initial register state'
                elif any(a >= 0x100000 for a, _ in ini['ram'] + fin['ram']):
                    reason = 'RAM above the 80186 1 MiB address space'
                else:
                    initial = ini['regs']
                    ram = dict(ini['ram'])
                    base = initial['cs'] << 4
                    if any(ram.get((base + ((initial['ip'] + i) & 65535)) & 0xfffff) != v for i, v in enumerate(code)):
                        reason = 'instruction bytes differ from fetchable RAM'
                if reason:
                    excl[reason] = excl.get(reason, 0) + 1
                    continue
                initial = ini['regs']
                final = {**initial, **fin['regs']}
                # The capture is terminated by a HLT byte; the instruction
                # boundary is the IP of that HLT.
                final['ip'] = (final['ip'] - 1) & 0xffff
                flags_mask = 0x0fff
                reg = None
                if op in {0x69, 0x6b}:
                    flags_mask &= ~0x00d4 & 0xffff
                elif op in {0xc0, 0xc1, 0xd2, 0xd3}:
                    reg = (code[pos+1] >> 3) & 7
                    count_value = code[-1] if op in {0xc0, 0xc1} else initial['cx'] & 255
                    n = count_value & 31
                    if n:
                        flags_mask &= ~0x0010  # AF undefined after a non-zero count
                    if n > 1:
                        flags_mask &= ~0x0800  # OF undefined for counts above one
                label = f'80286:{Path(path).name}:{test["idx"]}:{test["hash"][:8]}'
                emit(stream, label, initial, final, flags_mask, ini['ram'], fin['ram'], [], [],
                     code_pairs(initial, code, ini['queue']))
                groups[Path(path).name.split('.MOO')[0]] = groups.get(Path(path).name.split('.MOO')[0], 0) + 1
                count += 1; total += 1
            files_report['80286/' + path] = count
    return total


def main():
    WORK.mkdir(exist_ok=True)
    excl_a, excl_b, files, groups = {}, {}, {}, {}
    a = corpus_8086(excl_a, files, groups)
    b = corpus_286(excl_b, files, groups)
    report = {'commits': {'SingleStepTests/8086': COMMIT_8086, 'SingleStepTests/80286': COMMIT_286},
              'per_file_cap': PER_FILE, 'accepted': {'8086': a, '80286': b},
              'exclusions_8086': excl_a, 'exclusions_80286': excl_b, 'files': files, 'groups': groups}
    (WORK / 'vector_selection.json').write_text(json.dumps(report, indent=2) + '\n')
    print(f'Prepared {a} 8086-corpus and {b} 80286-corpus physical-chip vectors', flush=True)
    print(f'exclusions 8086: {excl_a}\nexclusions 80286: {excl_b}')


if __name__ == '__main__':
    main()
