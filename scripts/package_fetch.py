#!/usr/bin/env python3
"""Make upstream's packaging image fetch appimagetool without GitHub's API.

    package_fetch.py <checkout of ungoogled-chromium-portablelinux>

docker/package.Dockerfile asks api.github.com, without a token, for the asset
list of appimagetool's release and downloads what the list names. On a hosted
runner that anonymous call can come back without a list (the rate limit is per
address, and the address is shared), and the image build fails after the whole
compile has passed. This script replaces the call with the release's download
URL. The version stays upstream's, and so does the sha256 check that follows in
the Dockerfile.

It is idempotent, and it stops with an error when the Dockerfile no longer
looks as expected (the upstream commit is pinned in the workflows).
"""
import re
import sys
from pathlib import Path

OLD = re.compile(
    r"RUN curl -s https://api\.github\.com/repos/AppImage/appimagetool/releases/tags/"
    r"(?P<tag>[0-9A-Za-z._-]+) \\\n"
    r"\s*\| jq -r '\.assets\[\]\.browser_download_url' \\\n"
    r"\s*\| grep \$\(uname -m\) \\\n"
    r"\s*\| xargs curl -Lo /usr/bin/appimagetool-\$\(uname -m\)\.AppImage\n")
NEW = ("RUN curl -fsSL --retry 5 --retry-all-errors -o /usr/bin/appimagetool-$(uname -m).AppImage \\\n"
       "    https://github.com/AppImage/appimagetool/releases/download/{tag}/appimagetool-$(uname -m).AppImage\n")
DONE = "https://github.com/AppImage/appimagetool/releases/download/"


def main(argv):
    if len(argv) != 2:
        sys.exit(__doc__)
    path = Path(argv[1]) / 'docker' / 'package.Dockerfile'
    text = path.read_text()
    if 'sha256sum -c --strict' not in text:
        sys.exit(f'{path}: no sha256 check of appimagetool - refusing to change how it is fetched')
    if DONE in text and not OLD.search(text):
        print(f'{path}: already fetches appimagetool by its download URL')
        return
    found = OLD.findall(text)
    if len(found) != 1:
        sys.exit(f'{path}: expected one appimagetool fetch through api.github.com, found {len(found)}')
    text = OLD.sub(lambda m: NEW.format(tag=m.group('tag')), text)
    path.write_text(text)
    print(f'{path}: appimagetool {found[0]} is fetched by its download URL')


if __name__ == '__main__':
    main(sys.argv)
