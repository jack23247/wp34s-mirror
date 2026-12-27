#!/usr/bin/env python3
"""CRLF normalization rule for the WP34S git mirror.

This module is the single source of truth for line-ending policy. It is
used by:

  * scripts/import-full-history.sh  (via the git-filter-repo blob callback)
  * scripts/svn-sync.sh             (per changed file, on every sync)
  * scripts/verify-mirror.sh        (EOL-uniformity audit)

Policy (see README.md, "Line endings"):

  * A file is *text* if its first 8 KiB contain no NUL byte. This is the
    same heuristic git itself uses; it reliably separates sources from
    PDFs/BMPs/XCFs/archives while treating things like .wp34s program
    files as text.
  * Text files are converted to uniform CRLF: every LF not already part
    of a CRLF pair becomes CRLF. Lone CR bytes (classic-Mac line ends)
    are left alone. The presence/absence of a trailing newline is
    preserved (no line is ever added or removed).
  * Binary files are never touched, so archives, artwork, and manuals
    stay byte-identical to SVN.
  * The transform is idempotent: CRLF input passes through unchanged.
    It is therefore safe to re-apply everywhere (import, sync, verify).

CLI usage (normalize files in place, print what changed):

    scripts/normalize_eol.py FILE [FILE ...]

Library usage:

    from normalize_eol import is_text, normalize_bytes
"""

from __future__ import annotations

import sys

# How many leading bytes to inspect when classifying text vs binary.
TEXT_SNIFF_BYTES = 8192


def is_text(data: bytes) -> bool:
    """Return True if *data* looks like text (no NUL byte in the prefix)."""
    return b"\x00" not in data[:TEXT_SNIFF_BYTES]


def normalize_bytes(data: bytes) -> bytes:
    """Return *data* with every line ending normalized to CRLF.

    Idempotent: already-CRLF content is returned unchanged (the first
    replace collapses CRLF->LF, the second expands LF->CRLF, yielding
    the original bytes).
    """
    return data.replace(b"\r\n", b"\n").replace(b"\n", b"\r\n")


def normalize_file(path: str) -> bool:
    """Normalize one file in place. Returns True if the file was changed."""
    with open(path, "rb") as fh:
        data = fh.read()
    if not is_text(data):
        return False
    new = normalize_bytes(data)
    if new == data:
        return False
    with open(path, "wb") as fh:
        fh.write(new)
    return True


def main(argv):
    # `python3 -` (stdin as a filter) is handy for debugging:
    #   svn cat -r 3928 URL/trunk/lcd.c | python3 scripts/normalize_eol.py -
    if len(argv) == 2 and argv[1] == "-":
        data = sys.stdin.buffer.read()
        sys.stdout.buffer.write(normalize_bytes(data) if is_text(data) else data)
        return 0
    changed = 0
    for path in argv[1:]:
        if normalize_file(path):
            print("normalized: %s" % path)
            changed += 1
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
