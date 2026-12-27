#!/usr/bin/env python3
"""Parse `svn log --xml` output into per-revision files for svn-sync.sh.

Input : one `svn log --xml` document (any revision range)
Output: OUTDIR/rev.list       one revision number per line, oldest first
        OUTDIR/rev-<N>.meta   author TAB date TAB subject   (single line)
        OUTDIR/rev-<N>.msg    full commit message (raw; may be empty)
        OUTDIR/rev-<N>.paths  lines of "ACTION TAB path" (path relative to
                              the repository root, no leading slash); the
                              file is empty when the revision changed no
                              files (property-only / mergeinfo revisions)

svn log emits newest-first; svn-sync.sh needs oldest-first. Dates are
normalized to git's --date format (YYYY-MM-DDTHH:MM:SSZ, microseconds
dropped). Parsing is namespace-agnostic on purpose: svn's XML uses
different namespace URIs across versions.

Usage:
    svn log --xml --non-interactive -r 3929:3930 URL > log.xml
    scripts/svn-log-parse.py log.xml OUTDIR
"""

import os
import re
import sys
import xml.etree.ElementTree as ET


def localname(tag):
    return tag.rsplit("}", 1)[-1]


def normalize_date(raw):
    """2026-11-26T07:30:23.214006Z -> 2026-11-26T07:30:23Z (git --date friendly).

    Drops fractional seconds but keeps the trailing 'Z' or '+/-HHMM' offset —
    a timezone-less timestamp would be ambiguous to git.
    """
    raw = (raw or "").strip()
    m = re.match(
        r"^(\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2})(?:\.\d+)?(Z|[+-]\d{4})?$", raw
    )
    if m:
        return m.group(1) + (m.group(2) or "")
    return raw


def sanitize(field):
    # meta/paths files are tab-separated and read line-by-line by bash
    return field.replace("\t", " ").replace("\n", " ").strip()


def main():
    if len(sys.argv) != 3:
        sys.exit("usage: svn-log-parse.py LOG.xml OUTDIR")
    logxml, outdir = sys.argv[1], sys.argv[2]
    os.makedirs(outdir, exist_ok=True)

    root = ET.parse(logxml).getroot()

    entries = []
    for el in root.iter():
        if localname(el.tag) != "logentry":
            continue
        rev = el.get("revision")
        if not rev:
            continue
        author = date = msg = ""
        paths = []
        for child in el:
            ln = localname(child.tag)
            if ln == "author":
                author = sanitize(child.text or "")
            elif ln == "date":
                date = normalize_date(child.text)
            elif ln == "msg":
                msg = child.text or ""
            elif ln == "paths":
                for p in child:
                    if localname(p.tag) != "path":
                        continue
                    action = p.get("action") or "M"
                    text = (p.text or "").strip()
                    if text.startswith("/"):
                        text = text[1:]
                    if text:
                        paths.append((action, sanitize(text)))
        entries.append((int(rev), author, date, msg, paths))

    with open(os.path.join(outdir, "rev.list"), "w") as fh:
        for rev, _, _, _, _ in sorted(entries):
            fh.write("%d\n" % rev)

    for rev, author, date, msg, paths in sorted(entries):
        subject = msg.strip().split("\n", 1)[0].strip() if msg.strip() else ""
        with open(os.path.join(outdir, "rev-%d.meta" % rev), "w") as fh:
            fh.write("%s\t%s\t%s\n" % (author, date, subject or "(no commit message)"))
        with open(os.path.join(outdir, "rev-%d.msg" % rev), "w") as fh:
            fh.write(msg)
            if msg and not msg.endswith("\n"):
                fh.write("\n")
        with open(os.path.join(outdir, "rev-%d.paths" % rev), "w") as fh:
            for action, path in paths:
                fh.write("%s\t%s\n" % (action, path))

    if entries:
        ordered = sorted(entries)
        print(
            "svn-log-parse: %d revision(s): r%d..r%d"
            % (len(ordered), ordered[0][0], ordered[-1][0])
        )
    else:
        print("svn-log-parse: 0 revisions")
    return 0


if __name__ == "__main__":
    sys.exit(main())
