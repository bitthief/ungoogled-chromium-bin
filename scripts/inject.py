#!/usr/bin/env python3
"""Add this repository's patches to a checkout of upstream's packaging.

    inject.py linux   <checkout of ungoogled-chromium-portablelinux> [groups]
    inject.py windows <checkout of ungoogled-chromium-windows> [groups]

groups is a comma-separated list of patch groups; without it, or when it is
empty, groups.txt decides.

This repository must be checked out as <checkout>/_ours. The script
  * copies the chosen groups' patches into
    <checkout>/patches/ungoogled-chromium-bin/ and appends their entries of
    patches/series to upstream's patches/series;
  * appends the groups' build arguments (args/<group>.gn and
    args/<group>.<platform>.gn) to upstream's platform flags file;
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


def chosen_groups(ours, argument):
    if argument:
        groups = [g.strip() for g in argument.split(',') if g.strip()]
    else:
        groups = read_series(ours / 'groups.txt')
    known = {e.split('/', 1)[0] for e in read_series(ours / 'patches' / 'series')}
    known |= {p.name.split('.', 1)[0] for p in (ours / 'args').glob('*.gn')}
    for group in groups:
        if group not in known:
            sys.exit('inject: unknown group %s (known: %s)' % (group, ', '.join(sorted(known))))
    if not groups:
        sys.exit('inject: no group chosen')
    print('inject: groups %s' % ', '.join(groups))
    return groups


def add_args(ours, root, platform, groups):
    flags = root / ('flags.linux.gn' if platform == 'linux' else 'flags.windows.gn')
    text = flags.read_text(encoding='utf-8')
    if MARK in text:
        print('inject: %s already changed' % flags)
        return
    added = ''
    for group in groups:
        for name in ('%s.gn' % group, '%s.%s.gn' % (group, platform)):
            source = ours / 'args' / name
            if source.is_file():
                added += '# %s: args/%s\n%s' % (MARK, name, source.read_text(encoding='utf-8'))
                if not added.endswith('\n'):
                    added += '\n'
    if added:
        if text and not text.endswith('\n'):
            text += '\n'
        flags.write_text(text + added, encoding='utf-8', newline='\n')
        print('inject: build arguments added to %s' % flags)


def add_patches(ours, root, groups):
    entries = [e for e in read_series(ours / 'patches' / 'series')
               if e.split('/', 1)[0] in groups]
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
    # the chosen entries on their own, for scripts/early_objects.py
    (root / 'patches' / MARK).mkdir(parents=True, exist_ok=True)
    (root / 'patches' / MARK / 'series').write_text(
        ''.join(e + '\n' for e in entries), encoding='utf-8', newline='\n')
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
        --patches /repo/patches/ungoogled-chromium-bin -- ninja -C out/Default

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
                '--timeout', '2400', '--patches',
                str(_ROOT_DIR / 'patches' / 'ungoogled-chromium-bin'), '--',
                *ninja_commandline[:-3], timeout=2700)
        except _BuildTimeout:
            print('early objects: time limit reached, going on with the full build')

    # Run ninja
    if args.ci:
'''
    replace_once(root / 'build.py', old, new)


def main():
    if len(sys.argv) not in (3, 4) or sys.argv[1] not in ('linux', 'windows'):
        sys.exit(__doc__)
    root = Path(sys.argv[2]).resolve()
    ours = root / '_ours'
    if not (ours / 'patches' / 'series').is_file():
        sys.exit('inject: %s is not a checkout of this repository' % ours)
    groups = chosen_groups(ours, sys.argv[3] if len(sys.argv) == 4 else '')
    add_patches(ours, root, groups)
    add_args(ours, root, sys.argv[1], groups)
    if sys.argv[1] == 'linux':
        early_linux(root)
    else:
        early_windows(root)


if __name__ == '__main__':
    main()
