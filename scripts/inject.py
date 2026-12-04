#!/usr/bin/env python3
"""Add this repository's patches to a checkout of upstream's packaging.

    inject.py linux   <checkout of ungoogled-chromium-portablelinux>
    inject.py windows <checkout of ungoogled-chromium-windows>

This repository must be checked out as <checkout>/_ours. The script
  * copies patches/ into <checkout>/patches/ungoogled-chromium-bin/ and appends
    the entries of patches/series to upstream's patches/series;
  * makes upstream's CI build script compile the objects our patches touch
    before the full build (scripts/early_objects.py), so that a compile error
    in them fails the first job instead of a late one.
It is idempotent, and it stops with an error when upstream's files no longer
look as expected (the upstream commit is pinned in the workflows).
"""
import shutil
import sys
from pathlib import Path

MARK = 'ungoogled-chromium-bin'


def read_series(path):
    entries = []
    for line in path.read_text(encoding='utf-8').splitlines():
        line = line.split('#', 1)[0].strip()
        if line:
            entries.append(line)
    return entries


def add_patches(ours, root):
    entries = read_series(ours / 'patches' / 'series')
    series = root / 'patches' / 'series'
    text = series.read_text(encoding='utf-8')
    present = set(read_series(series))
    if text and not text.endswith('\n'):
        text += '\n'
    for entry in entries:
        source = ours / 'patches' / entry
        if not source.is_file():
            sys.exit('inject: missing patch %s' % source)
        target = root / 'patches' / MARK / entry
        target.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(source, target)
        line = '%s/%s' % (MARK, entry)
        if line not in present:
            text += line + '\n'
    series.write_text(text, encoding='utf-8', newline='\n')
    print('inject: %d patch(es) in %s' % (len(entries), series))


def replace_once(path, old, new):
    text = path.read_text(encoding='utf-8')
    if MARK in text:
        print('inject: %s already changed' % path)
        return
    if text.count(old) != 1:
        sys.exit('inject: %s does not look as expected (%d matches)' % (path, text.count(old)))
    path.write_text(text.replace(old, new), encoding='utf-8', newline='\n')
    print('inject: changed %s' % path)


def early_linux(root):
    # 50 minutes for our objects, the rest of upstream's five hours for the build.
    path = root / '.github' / 'scripts' / 'build.sh'
    replace_once(path, """    _task_timeout=18000
""", """    _task_timeout=15000  # %s: 50 minutes go to the early objects
""" % MARK)
    text = path.read_text(encoding='utf-8')
    old = """    set +e
"""
    new = """    # compile the objects our patches touch first
    python3 /repo/_ours/scripts/early_objects.py --timeout 3000 \\
        --patches /repo/_ours/patches -- ninja -C out/Default

    set +e
"""
    if 'early_objects.py' not in text:
        if text.count(old) != 1:
            sys.exit('inject: %s does not look as expected' % path)
        path.write_text(text.replace(old, new), encoding='utf-8', newline='\n')
    return
    replace_once(root / '.github' / 'scripts' / 'build.sh', old, new)


def early_windows(root):
    old = '''    # Run ninja
    if args.ci:
'''
    new = '''    # ungoogled-chromium-bin: compile the objects our patches touch first
    if args.ci:
        try:
            _run_build_process_timeout(
                sys.executable, str(_ROOT_DIR / '_ours' / 'scripts' / 'early_objects.py'),
                '--timeout', '2400', '--patches', str(_ROOT_DIR / '_ours' / 'patches'), '--',
                *ninja_commandline[:-3], timeout=2700)
        except _BuildTimeout:
            print('early objects: time limit reached, going on with the full build')

    # Run ninja
    if args.ci:
'''
    replace_once(root / 'build.py', old, new)


def main():
    if len(sys.argv) != 3 or sys.argv[1] not in ('linux', 'windows'):
        sys.exit(__doc__)
    root = Path(sys.argv[2]).resolve()
    ours = root / '_ours'
    if not (ours / 'patches' / 'series').is_file():
        sys.exit('inject: %s is not a checkout of this repository' % ours)
    add_patches(ours, root)
    if sys.argv[1] == 'linux':
        early_linux(root)
    else:
        early_windows(root)


if __name__ == '__main__':
    main()
