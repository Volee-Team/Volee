#!/usr/bin/env bash
# secret-scan.sh: fail if a secret or personal data is tracked by git.
#
#   bash scripts/ci/secret-scan.sh
#
# Scans tracked files at HEAD (CI runs it on every PR and push to main).
# It does not scan history: the sbp_ token committed on 2026-08-12 in
# .codex/config.toml is still in old commits, so a history scan stays red
# until that token is revoked and the history decided on.
#
# git grep's exit status is read directly: 0 = match (fail), 1 = no match,
# anything else = the check itself is broken (fail loudly, never "clean").
# Patterns are portable ERE: no \b, no (?i), no \d.
# On a match only file:line is printed, never the matched text: an Actions
# log outlives any history rewrite.
set -u
cd "$(git rev-parse --show-toplevel)" || exit 2
FAIL=0
SELF=':!scripts/ci/secret-scan.sh'
TESTS=':!scripts/ci/tests/*'
sha256() { if command -v sha256sum >/dev/null; then sha256sum; else shasum -a 256; fi | cut -d' ' -f1; }
grep_or_die() {  # like git grep, but a broken grep (exit >1) fails the scan
  local out rc
  out=$(git grep "$@" 2>&1); rc=$?
  if [ $rc -gt 1 ]; then echo "::error::A check could not run (git grep exit $rc): $out" >&2; return 2; fi
  printf '%s' "$out"
}

scan() {  # LABEL FLAGS PATTERN [PATHSPEC...]
  local label=$1 flags=$2 pattern=$3; shift 3
  local out rc
  out=$(git grep -n $flags -E -e "$pattern" -- "$@" 2>&1); rc=$?
  # A line that carries "secret-scan: allow" (in a comment) is a reviewed
  # false positive, such as a DEBUG-only throwaway password.
  if [ "$rc" = 0 ]; then
    out=$(printf '%s\n' "$out" | grep -v 'secret-scan: allow')
    [ -n "$out" ] || rc=1
  fi
  case $rc in
    0) echo "::error::$label"; printf '%s\n' "$out" | cut -d: -f1,2; FAIL=1 ;;
    1) ;;
    *) echo "::error::The check \"$label\" could not run (git grep exit $rc): $out"; FAIL=1 ;;
  esac
}

# Files that must never be tracked (CLAUDE.md "Secrets").
banned=$(git ls-files | grep -E '(^|/)\.env($|\.)|(^|/)\.mcp\.json$|(^|/)\.codex/|(^|/)Local\.xcconfig$|(^|/)tests/\.test_password$|(^|/)\.claude/settings\.local\.json$' | grep -vE '\.example$')
if [ -n "$banned" ]; then
  echo "::error::A secrets file is tracked by git:"; printf '%s\n' "$banned"; FAIL=1
fi

# Key and certificate files: an APNs or App Store Connect .p8, a .p12, .pem,
# a provisioning profile.
keys=$(git ls-files | grep -iE '\.(p8|p12|pem|key|mobileprovision|cer)$')
if [ -n "$keys" ]; then
  echo "::error::A key or certificate file is tracked by git:"; printf '%s\n' "$keys"; FAIL=1
fi

# A pasted private key: a PEM block starting a line (a .p8 pasted into a
# file), or one escaped onto a single line (JSON, .env). The edge functions
# that strip the header with .replace(/-----BEGIN .../) do not match.
scan "A private key is committed (revoke it, then remove it):" "" \
  '^[[:space:]]*-----BEGIN [A-Z ]*PRIVATE KEY-----|PRIVATE KEY-----\\n[A-Za-z0-9+/]{20,}' "$SELF" "$TESTS"

# Account tokens: Supabase personal access token (whole org), Supabase
# secret key, GitHub tokens, Anthropic, OpenAI, Stripe, Google and AWS keys.
scan "An access token is committed (revoke it, then remove it):" "" \
  'sbp_[0-9a-f]{40}|sb_secret_[A-Za-z0-9_-]{10,}|gh[pousr]_[A-Za-z0-9]{36}|github_pat_[A-Za-z0-9_]{40,}|sk-ant-[A-Za-z0-9_-]{20,}|sk-proj-[A-Za-z0-9_-]{20,}|sk-[A-Za-z0-9]{40,}|(sk|rk)_live_[A-Za-z0-9]{10,}|AIza[0-9A-Za-z_-]{35}|AKIA[0-9A-Z]{16}' "$SELF" "$TESTS"

# A hosted Postgres URL with its password. postgres:postgres@127.0.0.1 (the
# local stack) and [YOUR-PASSWORD] placeholders do not match.
scan "A hosted database password is committed (reset it in Supabase, then remove it):" "" \
  'postgres(ql)?://[^:/@ ]+:[^@ []+@[^ ]*(supabase\.(co|com)|pooler)' "$SELF" "$TESTS"

# A Supabase service_role JWT (the legacy secret key). The app ships an
# sb_publishable_ key, which is public by design. A JWT is decoded rather
# than pattern-matched, because "role":"service_role" lands at a different
# base64 offset in each token.
jwts=$(grep_or_die -nIoE 'eyJ[A-Za-z0-9_-]{10,}\.eyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}' -- "$SELF" "$TESTS") || FAIL=1
if [ -n "$jwts" ]; then
  while IFS= read -r line; do
    tok=${line#*:*:}
    role=$(printf '%s' "$tok" | cut -d. -f2 | python3 -c '
import base64, json, sys
s = sys.stdin.read().strip(); s += "=" * (-len(s) % 4)
try: print(json.loads(base64.urlsafe_b64decode(s)).get("role", ""))
except Exception: print("")')
    if [ "$role" = "service_role" ]; then
      echo "::error::A Supabase service_role key is committed (rotate it, then remove it):"
      printf '%s\n' "$line" | cut -d: -f1,2; FAIL=1
    fi
  done <<< "$jwts"
fi

# A password given a real value: password = "..." / password: "...".
# Placeholders in docs are fine; the test password lives in the gitignored
# tests/.test_password.
scan "Possible hard-coded password:" "" \
  "(PASSWORD|[Pp]assword)[\"']? *[:=] *[\"'][^\"'\$]{6,}[\"']" \
  ':!*.md' "$SELF" "$TESTS"

# The same in docs: "Password: X" or "Password for all: `X`" where X has a
# digit. The App Review demo password sat in REVIEW_HANDOFF.md this way.
# Placeholders like <...> or [..] and plain words do not match.
scan "Possible password in a doc:" "" \
  '[Pp]assword[A-Za-z ]{0,20}\**:\**[[:space:]]+`?[^[:space:]<`[]*[0-9][^[:space:]<`]*`?' \
  '*.md' "$SELF" "$TESTS"

# Personal data. A Social Security number, a bank routing or account number,
# and personal email addresses (gmail, outlook, ...).
# Known, accepted addresses are listed in scripts/ci/pii-allowlist.txt by
# their sha256, so the allowlist is not one more copy of the address.
scan "Something shaped like a Social Security number is tracked:" "" \
  '(^|[^0-9-])[0-9]{3}-[0-9]{2}-[0-9]{4}([^0-9-]|$)' "$SELF" "$TESTS" ':!*.pbxproj' ':!*.resolved'
scan "Something shaped like a bank routing or account number is tracked:" "-i" \
  '(routing|account) (number|no\.?)[ :#]*[0-9]{6,}' "$SELF" "$TESTS"
emails=$(grep_or_die -hIoiE '[A-Za-z0-9._%+-]+@(gmail|googlemail|yahoo|outlook|hotmail|icloud|me|mac|aol|live|msn|proton|protonmail)\.(com|me)([^A-Za-z0-9.-]|\.([^A-Za-z0-9]|$)|$)' -- "$SELF" "$TESTS") || FAIL=1
emails=$(printf '%s\n' "$emails" | grep -oiE '^[A-Za-z0-9._%+-]+@[A-Za-z]+\.(com|me)' | tr 'A-Z' 'a-z' | sort -u)
if [ -n "$emails" ]; then
  allowed=$(grep -oE '^[0-9a-f]{64}' scripts/ci/pii-allowlist.txt 2>/dev/null)
  new=""
  while IFS= read -r e; do
    h=$(printf '%s' "$e" | sha256)
    printf '%s\n' "$allowed" | grep -qx "$h" || new="$new$e"$'\n'
  done <<< "$emails"
  new=${new%$'\n'}
  if [ -n "$new" ]; then
    echo "::error::A personal email address is tracked. Remove it, or if it is meant to be there (a test fixture, a team member's own address), add its sha256 to scripts/ci/pii-allowlist.txt (printf %s ADDRESS | tr A-Z a-z | shasum -a 256):"
    while IFS= read -r e; do
      git grep -nIiF -e "$e" -- "$SELF" "$TESTS" | cut -d: -f1,2
    done <<< "$new"
    FAIL=1
  fi
fi

[ "$FAIL" -eq 0 ] && echo "No secrets or personal data found in tracked files." || exit 1
