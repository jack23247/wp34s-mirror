#!/usr/bin/env bash
# Incremental SVN -> git sync engine for the WP34S mirror.
#
# Used by .github/workflows/svn-sync.yml (with --push); also safe to run
# locally from the repository root:  scripts/svn-sync.sh [--dry-run] [--to REV] [--push]
#
# Behavior:
#   * Base revision = max(newest rNNNN tag merged into HEAD, newest
#     git-svn-id footer on HEAD), so an interrupted run is resumable even
#     if a previous attempt pushed commits but not tags.
#   * UUID guard: refuses to sync if the upstream repository is not the
#     expected one (9654ca62-1852-461c-aa49-1be32f3bb02d).
#   * For every new SVN revision, oldest first:
#       - A/M/R file paths are exported with `svn export` (this preserves
#         the svn:executable bit as a git +x mode) and CRLF-normalized
#         with scripts/normalize_eol.py;
#       - directory entries are skipped (git cannot track empty dirs);
#       - D paths are `git rm`'d;
#       - exactly one git commit per SVN revision, carrying the SVN
#         author/date/message plus a git-svn-id footer (homogeneous with
#         the imported history), and an annotated tag rNNNN.
#   * On any failure the working tree is reset to HEAD, so the next run
#     (cron or manual) starts from a clean state.
#
# Requires: svn, git, python3.   Env: SVN_URL, SVN_UUID (defaults below).
set -euo pipefail

SVN_URL="${SVN_URL:-https://svn.code.sf.net/p/wp34s/code}"
SVN_UUID="${SVN_UUID:-9654ca62-1852-461c-aa49-1be32f3bb02d}"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

PUSH=0
DRY=0
TO=""

die()  { echo "svn-sync: ERROR: $*" >&2; exit 1; }
info() { echo "svn-sync: $*"; }

usage() {
  cat <<EOF
usage: scripts/svn-sync.sh [--dry-run] [--to REV] [--push]

  --dry-run   show what would be synced; make no commits
  --to REV    sync up to SVN revision REV (default: current upstream HEAD)
  --push      push the branch + tags to origin when done

Env:
  SVN_URL   (default: $SVN_URL)
  SVN_UUID  (default: $SVN_UUID)
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --dry-run) DRY=1; shift ;;
    --to)      TO="${2:-}"; [[ -n "$TO" ]] || die "--to needs a revision number"; shift 2 ;;
    --push)    PUSH=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *)         usage >&2; die "unknown argument: $1" ;;
  esac
done

command -v svn     >/dev/null 2>&1 || die "svn not found"
command -v python3 >/dev/null 2>&1 || die "python3 not found"
ROOT="$(git rev-parse --show-toplevel 2>/dev/null)" || die "not inside a git repository"
cd "$ROOT"
[[ -z "$(git status --porcelain)" ]] || die "working tree not clean; commit or stash first"

# Committer identity: fall back to a repo-local bot identity when unset
# (CI convenience; the *author* always comes from the SVN log).
git config user.email >/dev/null 2>&1 || git config user.email "svn-sync@users.noreply.github.com"
git config user.name  >/dev/null 2>&1 || git config user.name  "svn-sync"

# Retry wrapper for transient SourceForge/network failures.
svn_retry() {
  local n=1
  until "$@"; do
    if (( n >= 3 )); then return 1; fi
    info "retrying ($n/3): $*"
    n=$((n + 1))
    sleep $((n * 5))
  done
}

# --- upstream identity + HEAD revision -------------------------------------
uuid="$(svn_retry svn info --show-item repos-uuid --non-interactive "$SVN_URL")" \
  || die "cannot reach $SVN_URL"
[[ "$uuid" == "$SVN_UUID" ]] \
  || die "upstream UUID is $uuid, expected $SVN_UUID — repository moved? refusing to sync"
head_rev="$(svn_retry svn info --show-item revision --non-interactive "$SVN_URL")"

# --- base revision: max(tagged rev, footer rev) ----------------------------
tag_rev="$(git tag --merged HEAD --list 'r[0-9]*' --sort=-v:refname | head -n 1 | sed -n 's/^r\([0-9]*\)$/\1/p' || true)"
footer_rev="$(git log --format=%B HEAD | grep -m1 -oE 'git-svn-id: [^ ]+@[0-9]+' | grep -oE '[0-9]+$' || true)"
base_rev=0
[[ -n "$tag_rev"    ]] && (( tag_rev    > base_rev )) && base_rev="$tag_rev"
[[ -n "$footer_rev" ]] && (( footer_rev > base_rev )) && base_rev="$footer_rev"
(( base_rev > 0 )) || die "no rNNNN tag and no git-svn-id footer on HEAD; run scripts/import-full-history.sh first"

target_rev="${TO:-$head_rev}"
[[ "$target_rev" =~ ^[0-9]+$ ]] || die "target revision must be numeric, got: $target_rev"
(( target_rev <= head_rev )) || die "target r$target_rev is beyond upstream HEAD r$head_rev"
if (( target_rev <= base_rev )); then
  info "already up to date at r$base_rev (upstream HEAD r$head_rev)"
  exit 0
fi
info "syncing r$((base_rev + 1))..r$target_rev (upstream HEAD r$head_rev)"

TMP="$(mktemp -d)"
trap 'rc=$?
if (( rc != 0 )) && (( DRY == 0 )); then
  git reset --hard -q 2>/dev/null || true
  git clean -fdq 2>/dev/null || true
  info "working tree reset to HEAD after failure"
fi
rm -rf "$TMP"
exit $rc' EXIT

# --- fetch the log for all new revisions in one call ------------------------
svn_retry svn log --xml --non-interactive -r "$((base_rev + 1)):$target_rev" "$SVN_URL" > "$TMP/log.xml" \
  || die "svn log failed for r$((base_rev + 1)):$target_rev"
python3 "$SCRIPT_DIR/svn-log-parse.py" "$TMP/log.xml" "$TMP"

finish_rev() {
  # Commit (and tag) the revision whose paths were just applied to the tree.
  local rev="$1"
  local meta="$TMP/rev-$rev.meta"
  [[ -f "$meta" ]] || die "internal error: missing metadata for r$rev"
  local author date subject
  IFS=$'\t' read -r author date subject < "$meta"

  if (( DRY == 1 )); then
    info "r$rev: would commit ($author, $date) — $subject"
    return 0
  fi
  {
    if [[ -s "$TMP/rev-$rev.msg" ]]; then
      cat "$TMP/rev-$rev.msg"
    else
      echo "SVN r$rev: (no commit message)"
    fi
    printf '\ngit-svn-id: %s@%s %s\n' "$SVN_URL" "$rev" "$SVN_UUID"
  } > "$TMP/msg-$rev"

  git add -A
  if git diff --cached --quiet; then
    git commit --allow-empty -q \
      --author="$author <$author@$SVN_UUID>" --date="$date" -F "$TMP/msg-$rev"
    info "r$rev: committed (no file changes)"
  else
    git commit -q \
      --author="$author <$author@$SVN_UUID>" --date="$date" -F "$TMP/msg-$rev"
    info "r$rev: committed ($author, $date) — $subject"
  fi
  git tag -a "r$rev" -m "SVN r$rev | $author | $date | $subject"
}

# --- replay every new revision, oldest first --------------------------------
cur_rev=""
while IFS= read -r rev; do
  [[ -n "$rev" ]] || continue
  if [[ -n "$cur_rev" && "$rev" != "$cur_rev" ]]; then
    finish_rev "$cur_rev"
  fi
  cur_rev="$rev"

  (( DRY == 1 )) && continue

  while IFS=$'\t' read -r action path; do
    [[ -n "$action" && -n "$path" ]] || continue
    case "$action" in
      A|M|R)
        if [[ "$action" == "R" ]]; then
          git rm -r -q --ignore-unmatch -- "$path"
        fi
        dest="$TMP/export-target"
        rm -rf "$dest"
        svn_retry svn export -r "$rev" --depth empty --non-interactive -q \
          "$SVN_URL/$path" "$dest" \
          || die "svn export failed for '$path' at r$rev"
        if [[ -d "$dest" ]]; then
          : # directory entry: git does not track directories; nothing to do
        elif [[ -L "$dest" ]]; then
          # symlink: move as-is, never normalize its contents
          [[ -e "$ROOT/$path" || -L "$ROOT/$path" ]] && rm -rf "$ROOT/$path"
          mkdir -p "$(dirname "$ROOT/$path")"
          mv -f "$dest" "$ROOT/$path"
        elif [[ -f "$dest" ]]; then
          if [[ -d "$ROOT/$path" && ! -L "$ROOT/$path" ]]; then
            rmdir "$ROOT/$path" 2>/dev/null \
              || die "cannot place file '$path': a non-empty directory exists there"
          fi
          mkdir -p "$(dirname "$ROOT/$path")"
          mv -f "$dest" "$ROOT/$path"   # mv preserves the exported +x mode
          python3 "$SCRIPT_DIR/normalize_eol.py" "$ROOT/$path" > /dev/null
        else
          die "svn export produced neither a file nor a directory for '$path' at r$rev"
        fi
        ;;
      D)
        git rm -r -q --ignore-unmatch -- "$path"
        ;;
      *)
        die "unexpected svn action '$action' for path '$path' at r$rev"
        ;;
    esac
  done < "$TMP/rev-$rev.paths"
done < "$TMP/rev.list"
[[ -z "$cur_rev" ]] || finish_rev "$cur_rev"

if (( DRY == 1 )); then
  info "dry run complete: r$((base_rev + 1))..r$target_rev would be synced"
  exit 0
fi

if (( PUSH == 1 )); then
  branch="$(git symbolic-ref --short HEAD)"
  info "pushing $branch + tags to origin ..."
  git push --atomic --follow-tags origin "$branch"
fi
info "sync complete: mirror is now at r$target_rev"
