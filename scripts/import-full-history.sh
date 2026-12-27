#!/usr/bin/env bash
# One-time FULL-HISTORY import: SourceForge SVN -> git mirror.
#
# Produces:
#   * one git commit per SVN revision (r1..HEAD), with SVN author/date/message
#   * an annotated tag rNNNN on every one of those commits
#   * every text blob CRLF-normalized across the whole history
#     (binaries stay byte-identical to SVN)
#   * a meta commit on top with README, .gitattributes, the sync workflow,
#     and these scripts
#
# Prerequisites on the machine that runs this:
#   svn, git (with git-svn: `git svn --version`), python3, git-filter-repo
#     git-filter-repo:  brew install git-filter-repo
#                   or  pipx install git-filter-repo
#                   or  python3 -m pip install --user git-filter-repo
#
# Usage:
#   scripts/import-full-history.sh [--repo DIR] [--scratch DIR]
#                                  [--push] [--keep-scratch] [--no-verify]
#                                  [--no-meta]
set -euo pipefail

SVN_URL="${SVN_URL:-https://svn.code.sf.net/p/wp34s/code}"
SVN_UUID="${SVN_UUID:-9654ca62-1852-461c-aa49-1be32f3bb02d}"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"

SCRATCH=""
KEEP=0
PUSH=0
NO_VERIFY=0
NO_META=0

die()  { echo "import: ERROR: $*" >&2; exit 1; }
info() { echo "import: $*"; }

usage() {
  cat <<EOF
usage: scripts/import-full-history.sh [options]

  --repo DIR         repository to import into (default: the repo containing
                     these scripts)
  --scratch DIR      scratch area for the git-svn clone (default: mktemp -d;
                     kept on failure, removed on success unless --keep-scratch)
  --push             push master + all tags to origin when done
  --keep-scratch     keep the scratch directory even on success
  --no-verify        skip the verification pass (not recommended)
  --no-meta          pure-master mode (used by the CI import workflow):
                     update the local master ref + tags from the scratch
                     clone and push — NO meta commit, the worktree (on the
                     tooling branch) is never touched
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --repo)         REPO_DIR="${2:-}"; [[ -n "$REPO_DIR" ]] || die "--repo needs a directory"; shift 2 ;;
    --scratch)      SCRATCH="${2:-}";  [[ -n "$SCRATCH" ]]  || die "--scratch needs a directory"; shift 2 ;;
    --push)         PUSH=1; shift ;;
    --keep-scratch) KEEP=1; shift ;;
    --no-verify)    NO_VERIFY=1; shift ;;
    --no-meta)      NO_META=1; shift ;;
    -h|--help)      usage; exit 0 ;;
    *)              usage >&2; die "unknown argument: $1" ;;
  esac
done

[[ -n "$SCRATCH" ]] || SCRATCH="$(mktemp -d "${TMPDIR:-/tmp}/wp34s-import.XXXXXX")"
mkdir -p "$SCRATCH"

cleanup() {
  local rc=$?
  if (( rc != 0 )) || (( KEEP == 1 )); then
    info "scratch kept for inspection: $SCRATCH"
  else
    rm -rf "$SCRATCH"
    info "scratch removed"
  fi
}
trap cleanup EXIT

# --- 1. preflight -----------------------------------------------------------
for tool in svn git python3; do
  command -v "$tool" >/dev/null 2>&1 || die "$tool not found in PATH"
done
git svn --version >/dev/null 2>&1 \
  || die "git-svn not available. macOS: 'brew install git'; Debian/Ubuntu: the 'git' package ships git-svn; then confirm with: git svn --version"
git filter-repo --version >/dev/null 2>&1 \
  || die "git-filter-repo not found. Install: brew install git-filter-repo  (or pipx install git-filter-repo / python3 -m pip install --user git-filter-repo)"

uuid="$(svn info --show-item repos-uuid --non-interactive "$SVN_URL")" \
  || die "cannot reach $SVN_URL"
[[ "$uuid" == "$SVN_UUID" ]] \
  || die "upstream UUID is $uuid, expected $SVN_UUID — wrong repository?"
head_rev="$(svn info --show-item revision --non-interactive "$SVN_URL")"
info "upstream: $SVN_URL @ r$head_rev (UUID $uuid)"

git -C "$REPO_DIR" rev-parse --git-dir >/dev/null 2>&1 \
  || die "$REPO_DIR is not a git repository"
git -C "$REPO_DIR" config user.email >/dev/null 2>&1 \
  || die "git user.email is not set — the meta commit needs your identity: git config --global user.email you@example.com (and user.name)"
if git -C "$REPO_DIR" rev-parse --verify -q master >/dev/null 2>&1; then
  if git -C "$REPO_DIR" log --format=%B master 2>/dev/null | grep -qm1 'git-svn-id'; then
    die "master already contains imported SVN history — the import is one-shot."
  fi
  if (( NO_META == 0 )); then
    die "$REPO_DIR already has a 'master' branch — the import is one-shot. Point --repo at a fresh clone of the (empty) GitHub repo, or use --no-meta to replace it."
  fi
  info "local master exists but has no imported history; --no-meta will replace it"
fi
# Untracked files other than the known meta paths would get swept into the
# meta commit; refuse so the result stays clean.
dirt="$(git -C "$REPO_DIR" status --porcelain | grep -Ev '^\?\? (README\.md|\.gitattributes|scripts/|\.github/)' || true)"
[[ -z "$dirt" ]] || die "repo has unexpected changes (commit/stash/remove them first):
$dirt"
# The SVN root must not contain paths that collide with the mirror's meta files.
collisions="$(svn list --non-interactive "$SVN_URL" | grep -Ex 'README\.md|\.gitattributes|\.github/?|scripts/?' || true)"
[[ -z "$collisions" ]] || die "SVN root contains paths colliding with meta files: $collisions"

# --- 2. full clone (network-bound: typically 30-90 minutes) -----------------
info "cloning full SVN history (r1..r$head_rev) — this takes a while ..."
info "log: $SCRATCH/clone.log"
if ! git svn clone -T / "$SVN_URL" "$SCRATCH/repo" > "$SCRATCH/clone.log" 2>&1; then
  tail -n 30 "$SCRATCH/clone.log" >&2
  die "git svn clone failed — see $SCRATCH/clone.log (scratch kept for inspection)"
fi
info "clone finished in ${SECONDS}s"

# --- 3. normalize the branch name to master ---------------------------------
cd "$SCRATCH/repo"
cur_branch="$(git symbolic-ref --short HEAD)"
if [[ "$cur_branch" != "master" ]]; then
  git branch -m "$cur_branch" master
  info "renamed scratch branch '$cur_branch' -> master"
fi

# --- 4. CRLF-normalize every blob in history --------------------------------
# filter-repo compiles this as:  def blob_callback(blob): <BODY>
# The one-line body MUST stay in sync with scripts/normalize_eol.py:
#   text  = no NUL byte in the first 8 KiB   -> normalize to CRLF
#   binary                          -> leave untouched
#
# --prune-empty=never / --prune-degenerate=never are ESSENTIAL: SVN r409
# ("remove spurious <cr>") and r1902 ("Fixed CR+LF EOL in display.c") are
# EOL-only changes that become empty commits once the whole history is
# normalized; filter-repo's default (--prune-empty=auto) would silently
# drop them, breaking the one-commit-per-revision invariant (and losing
# their rNNNN tags). Verified 2026-12-26: first import ran with defaults
# and master ended up with 3926/3928 commits.
info "CRLF-normalizing all blobs (git filter-repo) ..."
git filter-repo --force --prune-empty=never --prune-degenerate=never --blob-callback 'blob.data = blob.data.replace(b"\r\n", b"\n").replace(b"\n", b"\r\n") if b"\x00" not in blob.data[:8192] else blob.data'

# --- 5. tag every SVN revision ----------------------------------------------
# --strict: a gap here means the pipeline lost commits — fail before
# anything is published rather than shipping an incomplete mirror.
python3 "$SCRIPT_DIR/make-rev-tags.py" --repo "$SCRATCH/repo" --branch master --strict

# --- 6. verify before anything is published ----------------------------------
if (( NO_VERIFY == 0 )); then
  info "verifying scratch repo ..."
  bash "$SCRIPT_DIR/verify-mirror.sh" --repo "$SCRATCH/repo" \
    || die "verification failed — nothing imported; scratch kept at $SCRATCH"
fi

# --- 7. import into the target repository ------------------------------------
cd "$REPO_DIR"
if (( NO_META == 1 )); then
  # Pure-master mode (CI): move the local master ref + tags straight from
  # the scratch clone. The worktree stays on the tooling branch — its
  # tracked files must survive (bash is still reading this script, and the
  # tooling branch is what we keep). master is not checked out here, so a
  # forced ref update is allowed.
  info "fetching history + tags into the local master ref (no meta commit) ..."
  git fetch "$SCRATCH/repo" '+refs/heads/master:refs/heads/master' '+refs/tags/*:refs/tags/*'
  info "imported: master = r$head_rev (pure mirror)"
else
  META_SRC="$(git rev-parse -q --verify HEAD 2>/dev/null || true)"
  git remote add import "$SCRATCH/repo" 2>/dev/null || git remote set-url import "$SCRATCH/repo"
  info "fetching history + tags into $REPO_DIR ..."
  git fetch import '+refs/heads/*:refs/remotes/import/*' '+refs/tags/*:refs/tags/*'
  git checkout -B master import/master

  # If a bootstrap commit previously tracked the meta files, `checkout -B`
  # removed them from the working tree; restore them from META_SRC so the
  # meta commit below has content. (With a fresh/empty repo this is a no-op:
  # the meta files are simply untracked and get added below.)
  if [[ -n "$META_SRC" ]]; then
    for f in README.md .gitattributes scripts .github; do
      if [[ ! -e "$f" ]]; then
        git checkout "$META_SRC" -- "$f" 2>/dev/null || true
      fi
    done
  fi

  # Meta files missing from the target entirely (e.g. --repo points at a fresh
  # empty clone) are copied from the directory the scripts live in.
  SRC_META_REPO="$(cd "$SCRIPT_DIR/.." && pwd)"
  for f in README.md .gitattributes scripts .github; do
    if [[ ! -e "$f" && -e "$SRC_META_REPO/$f" ]]; then
      cp -R "$SRC_META_REPO/$f" "$REPO_DIR/"
      info "copied meta into target: $f"
    fi
  done

  git add -A
  git commit -q -m "Add mirror infrastructure (README, .gitattributes, workflows, scripts)

Full history imported from $SVN_URL @ r$head_rev (UUID $SVN_UUID):
one commit per SVN revision, tagged rNNNN; every text blob is
CRLF-uniform across all revisions (rule: scripts/normalize_eol.py,
enforced by .gitattributes and scripts/verify-mirror.sh)."
  git remote remove import
  info "imported: master = r$head_rev + meta commit"
fi

# --- 8. publish (optional) ----------------------------------------------------
if (( PUSH == 1 )); then
  info "pushing master + tags to origin ..."
  # Branch first, then tags in small batches. A single push of ALL refs
  # (~3928) was rejected by GitHub with "Timed out validating the rule."
  # (server-side validation timeout on the huge transaction — no rulesets
  # involved), so the tag set is never pushed in one go. All pushes are
  # idempotent: refs already present are skipped, so a failed run can be
  # resumed by simply re-running.
  # --force on the branch: on the CI path the remote master may still point
  # at the bootstrap commit, which the import deliberately supersedes; on a
  # fresh empty remote it is a no-op.
  git push --force origin master
  # --force on tags: a corrective re-import rewrites history, so the
  # existing rNNNN tags point at superseded commits. For a first publish
  # onto an empty remote the force flag changes nothing.
  git tag --list 'r[0-9]*' | sort -V \
    | xargs -n 250 git push --force origin \
    || die "tag push failed; already-pushed tags are kept — re-run the import to resume"
  info "pushed master + all rNNNN tags"
else
  info "to publish:"
  echo "    cd $REPO_DIR"
  echo "    git push --force origin master"
  echo "    git tag --list 'r[0-9]*' | sort -V | xargs -n 250 git push --force origin"
fi
info "done. Post-import: check the tag inventory on GitHub, then smoke-test the SVN sync workflow."
