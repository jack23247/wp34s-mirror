# wp34s-mirror

A git mirror of the [WP 34s](https://sourceforge.net/projects/wp34s/) SVN repo.

- **1 SVN revision = 1 git commit = 1 tag.** For example: SVN r3928 ↔ tag `r3928`.
- **All text files are CRLF in every revision.** Binaries are byte-identical to SVN.
- **It syncs itself**, monthly, via GitHub Actions.

## Get the mirror

```bash
git clone -b master https://github.com/jack23247/wp34s-mirror.git
cd wp34s-mirror
git checkout r3928          # any rNNNN tag works
git diff r3927 r3928        # what that SVN commit changed
```

Submodule? Same idea: add the repo, `git checkout r3928` inside it.

## Two branches

| Branch | What's in it |
|---|---|
| **`master`** | The mirror. |
| **`tooling`** (default) | Scripts and workflows. GitHub only runs cron from the default branch, so CI lives here. |

## Keep it in sync

**Automatic:** the *SVN sync* action runs monthly — 1st of the month,
05:17 UTC. New SVN revision → new commit + tag on `master`. Upstream down?
It just retries next month. Every run also pushes a `.last-sync` timestamp
to `tooling` — that keeps the repo "active" so GitHub never disables the
schedule (60-day inactivity rule).

**Manual:** Actions → SVN sync → Run workflow. Or locally, from a `master`
checkout:

```bash
scripts/svn-sync.sh --dry-run   # preview
scripts/svn-sync.sh --push      # sync + push
```

## Diff your work against exact SVN states

```bash
# one-time setup, in your wp34s working repo:
git remote add mirror https://github.com/jack23247/wp34s-mirror.git
git fetch mirror 'refs/tags/r*:refs/tags/r*'

# anytime:
git diff r3928 -- trunk         # your tree vs the exact SVN state
```

⚠️ Patches written against the old LF files won't
apply as-is — those files are CRLF here now. Fix with
`python3 scripts/normalize_eol.py PATCH.crlf`, or `patch --ignore-whitespace`.

## Rebuild from scratch (rare)

Actions → **SVN full import** → Run workflow. Clones all of SVN, normalizes,
tags, **verifies everything before pushing**. Takes 45 min - 2.5 h.
Refuses to run if history already exists (deliberate override:
`force_reimport=true`).

## The one weird rule: line endings

- Text file = no NUL byte in the first 8 KiB → **all CRLF, stored that way in
  the blob itself** (not just at checkout — `git show`, `archive`, and
  submodules all see the same bytes).
- Binary file → never touched.
- The rule lives in `scripts/normalize_eol.py`; `scripts/verify-mirror.sh`
  enforces it across the whole history.
- **Never** switch `.gitattributes` to `text eol=crlf` — that converts only at
  checkout and silently breaks `git show`/`archive`/submodules.

## Gotchas

- **Empty SVN dirs** don't exist in git (git can't track them).
- **Properties:** `svn:executable` → git `+x`. `svn:ignore`/`mergeinfo`/`keywords`
  are not mirrored (no git equivalent).
- **Author emails** are placeholders: `<name>@<repo-uuid>`. Real names, fake domains.
- **r409 & r1902** were EOL-only changes → they're *empty* commits here, kept
  on purpose so the 1:1 revision mapping holds.
- **UUID changed upstream?** Workflows hard-stop by design. Investigate, don't bypass.

## Facts

| | |
|---|---|
| Upstream | `https://svn.code.sf.net/p/wp34s/code` |
| Repo UUID | `9654ca62-1852-461c-aa49-1be32f3bb02d` |
| History | r1 … r3928 at import (2026-11-26), then monthly sync |
| Scripts | `svn-sync.sh` (sync) · `import-full-history.sh` (rebuild) · `verify-mirror.sh` (audit) · `normalize_eol.py` (CRLF rule) |
| License | Upstream's — see `doc/` and the SourceForge page |
