#!/usr/bin/env bash
# Proves every check in secret-scan.sh can go red: each case plants one
# fixture in a throwaway git repo, and the scan must fail on it (or pass,
# for the cases that must stay clean). Fixtures are assembled at run time,
# so this file never holds anything secret-shaped itself.
#
#   bash scripts/ci/tests/secret-scan-test.sh
set -u
ROOT=$(cd "$(dirname "$0")/../../.." && pwd)
FAILS=0

run_case() {  # NAME EXPECT(red|green) PATH CONTENT
  local name=$1 expect=$2 path=$3 content=$4 dir rc
  dir=$(mktemp -d)
  ( cd "$dir" && git init -q && mkdir -p scripts/ci "$(dirname "$path")" \
    && cp "$ROOT/scripts/ci/secret-scan.sh" "$ROOT/scripts/ci/pii-allowlist.txt" scripts/ci/ \
    && printf '%s\n' "$content" > "$path" && git add -A )
  ( cd "$dir" && bash scripts/ci/secret-scan.sh >/dev/null 2>&1 ); rc=$?
  rm -rf "$dir"
  if { [ "$expect" = red ] && [ $rc -ne 0 ]; } || { [ "$expect" = green ] && [ $rc -eq 0 ]; }; then
    echo "  ok    $name ($expect)"
  else
    echo "  FAIL  $name: expected $expect, scan exited $rc"; FAILS=1
  fi
}

hex40=$(printf 'a%.0s' $(seq 40))
alnum36=$(printf 'A%.0s' $(seq 36))
b64() { printf '%s' "$1" | base64 | tr -d '=\n' | tr '+/' '-_'; }
hdr=$(b64 '{"alg":"HS256","typ":"JWT"}')
svc="$hdr.$(b64 '{"iss":"supabase","role":"service_role","exp":9999999999}').c2lnbmF0dXJlc2lnbmF0dXJl"
anon="$hdr.$(b64 '{"iss":"supabase","role":"anon","exp":9999999999}').c2lnbmF0dXJlc2lnbmF0dXJl"
P="PRIVATE KEY"

run_case "clean tree"                 green README.txt "nothing to see"
run_case ".env tracked"               red   .env "X=1"
run_case ".env.example allowed"       green .env.example "X="
run_case ".mcp.json tracked"          red   .mcp.json "{}"
run_case "Local.xcconfig tracked"     red   Local.xcconfig "DEVELOPMENT_TEAM = X"
run_case "test password file"         red   tests/.test_password "x"
run_case ".p8 file"                   red   AuthKey_ABC.p8 "x"
run_case "PEM block in a file"        red   key.txt "-----BEGIN $P-----"
run_case "escaped PEM in JSON"        red   cfg.json "{\"k\":\"-----BEGIN $P-----\\nMIGTAgEAMBMGByqGSM49AgEGCCqGSM49\"}"
run_case "PEM header stripped in code" green f.ts "const b = pem.replace(/-----BEGIN $P-----/, \"\");"
run_case "Supabase access token"      red   c.toml "token = \"sbp_$hex40\""
run_case "Supabase secret key"        red   c.ts "k = 'sb_secret_abcdefghijkl'"
run_case "settings.local.json tracked" red   .claude/settings.local.json "{}"
run_case "Stripe live key"            red   c.ts "k = 'sk_live_$alnum36'"
run_case "OpenAI project key"         red   c.py "k = 'sk-proj-abc_DEF-ghi_JKL-mno_PQR'"
run_case "GitHub token"               red   c.sh "T=ghp_$alnum36"
run_case "hosted DB password"         red   c.sh "postgresql://postgres.ref:hunter2hunter2@aws-0-us-east-1.pooler.supabase.com:6543/postgres"
run_case "local DB URL allowed"       green c.sh "postgresql://postgres:postgres@127.0.0.1:54322/postgres"
run_case "service_role JWT"           red   c.swift "let k = \"$svc\""
run_case "anon JWT allowed"           green c.swift "let k = \"$anon\""
run_case "hard-coded password"        red   c.py "password = \"correct-horse-battery\""
run_case "password in a doc"          red   d.md "Password for all: \`Demo$((2000+26))x!\`"
run_case "password line in a quote"   red   d.md "> Password: Demo$((2000+26))x"
run_case "password placeholder in doc" green d.md "> Password: <from App Store Connect>"
run_case "password word in a doc"     green d.md "Password: unchanged since launch"
run_case "allow marker"               green c.swift "let password = \"test123456\" // secret-scan: allow"
run_case "SSN"                        red   n.txt "ssn 123-45-6789"
run_case "routing number"             red   n.txt "Routing number: 061000104"
run_case "personal email"             red   n.txt "contact someone.real@gmail.com"
run_case "allow-listed email"         green n.txt "alex@gmail.com"
run_case "email ending a sentence"     red   n.txt "Write to someone.real@gmail.com."
run_case "subdomain is not a personal email" green n.txt "ops@me.company.com"
run_case "work email allowed"         green n.txt "team@voleeapp.com"

[ $FAILS -eq 0 ] && echo "secret-scan: every check goes red on its fixture." || exit 1
