#!/usr/bin/env python3
"""Create annotated rNNNN tags for every git-svn commit in a repository.

Used by scripts/import-full-history.sh after the `git svn clone -T /` has
been CRLF-normalized. git-svn stamps every commit message with a footer:

    git-svn-id: https://svn.code.sf.net/p/wp34s/code@3928 9654ca62-...

This script extracts the revision number from that footer and puts an
annotated tag rNNNN on the matching commit, so every SVN revision has a
stable, nameable git ref (tags are what submodules pin to and what
`git diff rA rB` uses).

It also reports gaps: if git-svn produced fewer commits than there are
SVN revisions (it should not for this repository's layout), the missing
revision numbers are listed. Commits without a footer (e.g. a meta
commit added on top) are skipped and reported.

Usage:
    scripts/make-rev-tags.py [--repo DIR] [--branch master] [--dry-run] [--force] [--strict]

--strict turns the gap report into a failure (exit 1). The import uses it:
every SVN revision must end up with a commit + tag. (Revisions whose only
change was EOL-related become empty commits once the whole history is
CRLF-normalized — filter-repo must run with --prune-empty=never so they
survive; see scripts/import-full-history.sh.)
"""

import argparse
import re
import subprocess
import sys
from datetime import datetime, timezone

FOOTER_RE = re.compile(rb"git-svn-id:\s*\S+@(\d+)\s")
AUTHOR_RE = re.compile(
    rb"^author\s+(.*?)\s+<([^>]*)>\s+(\d+)\s+([+-]\d{4})\s*$", re.MULTILINE
)


def run_git(repo, *args, stdin=None):
    return subprocess.run(
        ["git", "-C", repo] + list(args),
        input=stdin,
        capture_output=True,
        check=True,
    ).stdout


def iter_commits(repo, branch):
    """Yield (sha, raw_commit_object) for every commit on *branch*, oldest first."""
    shas = run_git(repo, "rev-list", "--reverse", branch).decode().split()
    if not shas:
        return
    stream = run_git(
        repo, "cat-file", "--batch", stdin=("\n".join(shas) + "\n").encode()
    )
    pos, n = 0, len(stream)
    while pos < n:
        end = stream.index(b"\n", pos)
        header = stream[pos:end].decode()
        pos = end + 1
        parts = header.split()
        if len(parts) < 2 or parts[1] == "missing":
            continue
        size = int(parts[2])
        obj = stream[pos : pos + size]
        pos += size + 1  # skip the trailing newline
        yield parts[0], obj


def split_commit(obj):
    headers, _, body = obj.partition(b"\n\n")
    return headers.decode("utf-8", "replace"), body


def main():
    ap = argparse.ArgumentParser(
        description="Create annotated rNNNN tags from git-svn-id commit footers."
    )
    ap.add_argument("--repo", default=".", help="repository (default: cwd)")
    ap.add_argument("--branch", default="master", help="branch to tag (default: master)")
    ap.add_argument(
        "--dry-run", action="store_true", help="print the tags without creating them"
    )
    ap.add_argument("--force", action="store_true", help="move tags that already exist")
    ap.add_argument(
        "--strict",
        action="store_true",
        help="exit 1 if any revision in rLO..rHI has no commit",
    )
    args = ap.parse_args()

    tagged = {}  # rev -> sha
    no_footer = []
    for sha, obj in iter_commits(args.repo, args.branch):
        headers, body = split_commit(obj)
        m = FOOTER_RE.search(body)
        if not m:
            no_footer.append(sha)
            continue
        rev = int(m.group(1))
        if rev in tagged:
            sys.exit(
                "ERROR: revision %d appears twice (%s and %s)"
                % (rev, tagged[rev][:9], sha[:9])
            )
        am = AUTHOR_RE.search(headers.encode())
        if am:
            name = am.group(1).decode("utf-8", "replace")
            when = datetime.fromtimestamp(
                int(am.group(3)), timezone.utc
            ).strftime("%Y-%m-%d")
        else:
            name, when = "?", "?"
        subject = body.decode("utf-8", "replace").split("\n", 1)[0].strip()
        if len(subject) > 72:
            subject = subject[:72] + "..."
        tagmsg = "SVN r%d | %s | %s | %s" % (
            rev,
            name,
            when,
            subject or "(no commit message)",
        )
        if args.dry_run:
            print("would tag r%-5d %s  %s" % (rev, sha[:9], subject[:60]))
        else:
            tag_args = ["tag", "-a", "r%d" % rev, "-m", tagmsg, sha]
            if args.force:
                tag_args.insert(1, "-f")
            try:
                run_git(args.repo, *tag_args)
            except subprocess.CalledProcessError as e:
                sys.exit("ERROR: git tag failed: %s" % e.stderr.decode().strip())
            print("tagged r%d -> %s" % (rev, sha[:9]))
        tagged[rev] = sha

    if not tagged:
        print(
            "ERROR: no commits with a git-svn-id footer found on branch '%s'"
            % args.branch
        )
        return 1

    lo, hi = min(tagged), max(tagged)
    missing = [r for r in range(lo, hi + 1) if r not in tagged]
    print()
    print("tags: %d (r%d..r%d)%s" % (len(tagged), lo, hi, " [dry-run]" if args.dry_run else ""))
    if missing:
        print(
            "WARNING: %d revision(s) have no commit: %s"
            % (len(missing), ", ".join("r%d" % r for r in missing))
        )
        if args.strict:
            print("ERROR: --strict: every SVN revision must have a commit + tag")
            return 1
    else:
        print("contiguous: no gaps")
    if no_footer:
        print(
            "note: %d commit(s) without a git-svn-id footer were skipped "
            "(expected only if run after the meta commit)" % len(no_footer)
        )
    return 0


if __name__ == "__main__":
    sys.exit(main())
