#!/usr/bin/env bash
# Verification suite for the WP34S git mirror.
#
# Checks (in order):
#   1. tag inventory   — rNNNN tags exist and are contiguous (gaps => WARNING)
#   2. EOL uniformity  — EVERY reachable text blob in the object database is
#                        CRLF-uniform (bare LF => FAIL). Binaries are skipped.
#   3. git fsck        — connectivity check
#   4. network spot checks (skipped with --skip-network):
#        - sampled binary files byte-identical to `svn cat` at the same revision
#        - trunk/features.h and trunk/lcd.c are CRLF with zero bare LF
#          (lcd.c proves the LF->CRLF normalization actually ran)
#        - makelib.sh executable bit matches svn:executable (when set)
#        - file count matches `svn list -R` at the same revision
#
# Usage:
#   scripts/verify-mirror.sh [--repo DIR] [--ref REF] [--skip-network]
#
# Exit code: 0 = no FAIL (warnings possible), 1 = at least one FAIL.
set -euo pipefail

SVN_URL="${SVN_URL:-https://svn.code.sf.net/p/wp34s/code}"
REPO="."
REF=""
NETWORK=1

die()  { echo "verify: ERROR: $*" >&2; exit 2; }
pass() { echo "[PASS] $*"; }
warn() { echo "[WARN] $*"; WARNINGS=$((WARNINGS + 1)); }
fail() { echo "[FAIL] $*"; FAILURES=$((FAILURES + 1)); }
WARNINGS=0
FAILURES=0

while [[ $# -gt 0 ]]; do
  case "$1" in
    --repo)         REPO="${2:-}"; [[ -n "$REPO" ]] || die "--repo needs a directory"; shift 2 ;;
    --ref)          REF="${2:-}";  [[ -n "$REF" ]]  || die "--ref needs a ref name"; shift 2 ;;
    --skip-network) NETWORK=0; shift ;;
    -h|--help)      sed -n '2,25p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *)              die "unknown argument: $1" ;;
  esac
done

git -C "$REPO" rev-parse --git-dir >/dev/null 2>&1 || die "$REPO is not a git repository"
cd "$REPO"

# Default ref: newest rNNNN tag, else master.
if [[ -z "$REF" ]]; then
  REF="$(git tag --list 'r[0-9]*' --sort=-v:refname | head -n 1 || true)"
  [[ -n "$REF" ]] || REF="master"
fi
git rev-parse -q --verify "$REF^{commit}" >/dev/null 2>&1 || die "ref not found: $REF"

echo "verify-mirror: repo=$(pwd)  ref=$REF"
echo

# --- 1. tag inventory + contiguity ------------------------------------------
tag_count="$(git tag --list 'r[0-9]*' | wc -l | tr -d ' ')"
max_rev=0
while IFS= read -r n; do
  [[ -n "$n" ]] && (( n > max_rev )) && max_rev="$n"
done < <(git tag --list 'r[0-9]*' | sed 's/^r//')
if (( max_rev == 0 )); then
  warn "no rNNNN tags found (has the import run?)"
else
  pass "tag inventory: $tag_count tags, newest r$max_rev"
  gaps=0
  gap_list=""
  for (( n = 1; n <= max_rev; n++ )); do
    if ! git rev-parse -q --verify "refs/tags/r$n" >/dev/null 2>&1; then
      gaps=$((gaps + 1))
      if (( gaps <= 10 )); then gap_list="$gap_list r$n"; fi
    fi
  done
  if (( gaps == 0 )); then
    pass "tag contiguity: r1..r$max_rev with no gaps"
  else
    warn "$gaps revision(s) without a tag, e.g.:$gap_list"
  fi
fi

# --- 2. EOL uniformity across every reachable blob ---------------------------
EOL_SCAN="$(mktemp)"
trap 'rm -f "$EOL_SCAN"' EXIT
cat > "$EOL_SCAN" <<'PYEOF'
# Reads a `git cat-file --batch` stream (blobs only) on stdin and asserts
# that every text blob is CRLF-uniform. Mirrors scripts/normalize_eol.py.
import sys

inp = sys.stdin.buffer

def readexact(n):
    buf = b""
    while len(buf) < n:
        chunk = inp.read(n - len(buf))
        if not chunk:
            return None
        buf += chunk
    return buf

total = text = binary = 0
violations = []
while True:
    header = inp.readline()
    if not header:
        break
    parts = header.decode("utf-8", "replace").split()
    if len(parts) < 2 or parts[1] == "missing":
        continue
    sha, typ = parts[0], parts[1]
    size = int(parts[2]) if len(parts) > 2 else 0
    content = readexact(size)
    if content is None:
        print("FAIL: truncated stream at %s" % sha)
        sys.exit(1)
    inp.read(1)  # trailing newline
    if typ != "blob":
        continue
    total += 1
    if b"\x00" in content[:8192]:
        binary += 1
        continue
    text += 1
    crlf = content.count(b"\r\n")
    lf = content.count(b"\n")
    if lf != crlf:
        violations.append((sha, size, lf - crlf))

print("blob scan: %d blobs total (%d text, %d binary)" % (total, text, binary))
if violations:
    print("FAIL: %d text blob(s) contain bare LF (not CRLF-uniform):" % len(violations))
    for sha, size, n in violations[:20]:
        print("  %s  size=%d  bareLF=%d" % (sha, size, n))
    if len(violations) > 20:
        print("  ... and %d more" % (len(violations) - 20))
    sys.exit(1)
print("OK: every text blob is CRLF-uniform")
PYEOF

if scan_out="$(git rev-list --objects --all | cut -d' ' -f1 | sort -u \
    | git cat-file --batch-check='%(objectname) %(objecttype)' \
    | awk '$2 == "blob" {print $1}' \
    | git cat-file --batch | python3 "$EOL_SCAN" 2>&1)"; then
  echo "$scan_out"
  pass "EOL uniformity (object database)"
else
  echo "$scan_out"
  fail "EOL uniformity (object database)"
fi

# --- 3. git fsck --------------------------------------------------------------
if fsck_out="$(git fsck --connectivity-only --no-dangling 2>&1)"; then
  pass "git fsck --connectivity-only"
else
  echo "$fsck_out"
  fail "git fsck"
fi

# --- 4. network spot checks ----------------------------------------------------
if (( NETWORK == 1 )); then
  command -v svn >/dev/null 2>&1 || warn "svn not found; skipping network checks"
else
  echo "(network checks skipped)"
fi

if (( NETWORK == 1 )) && command -v svn >/dev/null 2>&1; then
  ref_rev=""
  if [[ "$REF" =~ ^r([0-9]+)$ ]]; then
    ref_rev="${BASH_REMATCH[1]}"
  fi

  # 4a. sampled binaries byte-identical to SVN
  bin_paths="$(git ls-tree -r --name-only "$REF" | grep -Ei '\.(png|pdf|bmp|xcf|zip|gz)$' | head -n 2 || true)"
  if [[ -n "$ref_rev" && -n "$bin_paths" ]]; then
    while IFS= read -r p; do
      [[ -n "$p" ]] || continue
      if git show "$REF:$p" | cmp -s - <(svn cat -r "$ref_rev" --non-interactive "$SVN_URL/$p"); then
        pass "binary identical to SVN @r$ref_rev: $p"
      else
        fail "binary DIFFERS from SVN @r$ref_rev: $p"
      fi
    done <<< "$bin_paths"
  fi

  # 4b. known text files are CRLF-uniform (lcd.c proves LF->CRLF ran)
  if [[ -n "$ref_rev" ]]; then
    for f in trunk/features.h trunk/lcd.c; do
      if git rev-parse -q --verify "$REF:$f" >/dev/null 2>&1; then
        res="$(git show "$REF:$f" | python3 -c '
import sys
d = sys.stdin.buffer.read()
crlf = d.count(b"\r\n")
lf = d.count(b"\n")
if lf == crlf and crlf > 0:
    print("OK")
else:
    print("BAD crlf=%d bareLF=%d" % (crlf, lf - crlf))
')"
        if [[ "$res" == "OK" ]]; then
          pass "CRLF-uniform @r$ref_rev: $f"
        else
          fail "$f @r$ref_rev: $res"
        fi
      fi
    done
  fi

  # 4c. executable bit fidelity (makelib.sh)
  if [[ -n "$ref_rev" ]] && git rev-parse -q --verify "$REF:makelib.sh" >/dev/null 2>&1; then
    props="$(svn proplist --non-interactive "$SVN_URL/makelib.sh" 2>/dev/null || true)"
    if grep -q '^svn:executable' <<< "$props"; then
      mode="$(git ls-tree "$REF" makelib.sh | awk '{print $1}')"
      if [[ "$mode" == "100755" ]]; then
        pass "makelib.sh is executable (matches svn:executable)"
      else
        warn "makelib.sh mode is $mode but SVN has svn:executable"
      fi
    fi
  fi

  # 4d. file count vs svn list
  if [[ -n "$ref_rev" ]]; then
    git_count="$(git ls-tree -r --name-only "$REF" | wc -l | tr -d ' ')"
    svn_count="$(svn list -R -r "$ref_rev" --non-interactive "$SVN_URL" | grep -v '/$' | wc -l | tr -d ' ')"
    if [[ "$git_count" == "$svn_count" ]]; then
      pass "file count matches SVN @r$ref_rev ($git_count files)"
    else
      warn "file count differs: git=$git_count svn=$svn_count (empty SVN dirs cannot exist in git; investigate anything larger)"
    fi
  fi
fi

echo
echo "verify-mirror: $FAILURES failure(s), $WARNINGS warning(s)"
(( FAILURES == 0 )) || exit 1
exit 0
