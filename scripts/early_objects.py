#!/usr/bin/env python3
"""Build the object files of the sources our patches touch, before anything else.

    early_objects.py [--timeout SECONDS] --patches <patches dir> -- <ninja> [ninja args]

The sources are read from the '+++ b/<path>' lines of the patches in the series;
their object targets are looked up in ninja's own target list, so a source that
is not part of this platform's build is simply not found. Exit status: ninja's,
or 0 when the time limit is reached (the full build then goes on).
"""
import argparse
import re
import subprocess
import sys
from pathlib import Path

SOURCE_SUFFIXES = ('.cc', '.cpp', '.mm', '.c')


def touched_sources(patches_dir):
    sources = []
    for line in (patches_dir / 'series').read_text(encoding='utf-8').splitlines():
        line = line.split('#', 1)[0].strip()
        if not line:
            continue
        for patch_line in (patches_dir / line).read_text(encoding='utf-8').splitlines():
            if patch_line.startswith('+++ b/') and patch_line.endswith(SOURCE_SUFFIXES):
                sources.append(patch_line[len('+++ b/'):])
    return sources


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--timeout', type=int, default=0)
    parser.add_argument('--patches', type=Path, required=True)
    parser.add_argument('ninja', nargs='+')
    args = parser.parse_args()

    sources = touched_sources(args.patches)
    if not sources:
        print('early objects: no sources in the series')
        return 0
    listing = subprocess.run(args.ninja + ['-t', 'targets', 'all'], check=True,
                             stdout=subprocess.PIPE, encoding='utf-8', errors='replace').stdout
    # ninja lists an object as obj/<dir of the BUILD.gn>/<target name>/<stem>.o (or
    # .obj). The BUILD.gn directory is the source's own directory or one above it,
    # so among the objects with the right name take those whose directory is the
    # longest prefix of the source's.
    by_stem = {}
    for match in re.finditer(r'^(obj/[^:\n]*/([^/:\n]+)\.(?:o|obj)):', listing, re.MULTILINE):
        by_stem.setdefault(match.group(2), []).append(match.group(1))
    targets = []
    for source in sources:
        path = Path(source)
        source_dir = path.parent.as_posix() + '/'
        best, best_length = [], -1
        for candidate in by_stem.get(path.stem, []):
            build_dir = '/'.join(candidate.split('/')[1:-2]) + '/'
            if not source_dir.startswith(build_dir):
                continue
            if len(build_dir) > best_length:
                best, best_length = [candidate], len(build_dir)
            elif len(build_dir) == best_length:
                best.append(candidate)
        if best:
            targets.extend(best)
        else:
            print('early objects: no object for %s on this platform' % source)
    targets = sorted(set(targets))
    if not targets:
        print('early objects: nothing to build')
        return 0
    print('early objects: building %d object(s):' % len(targets))
    for target in targets:
        print('  ' + target)
    sys.stdout.flush()
    try:
        return subprocess.run(args.ninja + targets, timeout=args.timeout or None).returncode
    except subprocess.TimeoutExpired:
        print('early objects: time limit reached, going on with the full build')
        return 0


if __name__ == '__main__':
    sys.exit(main())
