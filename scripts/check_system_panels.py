#!/usr/bin/env python3
"""Check front panel lesson links and local screenshot assets without firmware."""
from pathlib import Path
import re
import sys

systems = Path(__file__).resolve().parents[1] / 'system'


def panels():
    for index in sorted(systems.glob('*/host/**/index.html')):
        name = index.relative_to(systems).parts[0]
        if name != '_template':
            yield systems / name, index, index.with_name('tutorial.html')
    for root in sorted(systems.glob('generic_*')):
        yield root, systems / '_socket_pc/index.html', root / 'host/tutorial.html'


def check(root, index, lesson):
    if 'href="tutorial.html"' not in index.read_text():
        yield 'missing tutorial link'
    if not lesson.exists() or '<summary>' not in lesson.read_text():
        yield 'missing tutorial or exercise answer'
    readme = (root / 'README.md').read_text()
    if '## Web interface and waveform' not in readme:
        yield 'missing interface section'
    images = re.findall(r'!\[[^\]]*\]\((assets/[^)]+)\)', readme)
    if not images:
        yield 'missing screenshot'
    for name in images:
        file = root / name
        if not file.is_file():
            yield f'missing {name}'
        else:
            with file.open('rb') as image:
                if not image.read(8).startswith((b'\xff\xd8\xff', b'\x89PNG\r\n\x1a\n')):
                    yield f'invalid screenshot header in {name}'


if __name__ == '__main__':
    inventory = list(panels())
    errors = [f'{root.name}: {error}' for root, index, lesson in inventory
              for error in check(root, index, lesson)]
    print(f'Checked {len(inventory)} panels')
    if errors:
        sys.exit('\n'.join(errors))
