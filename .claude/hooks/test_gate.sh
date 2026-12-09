#!/usr/bin/env bash
# Tests for gate.py: each case feeds a Bash command to the hook the way Claude
# Code does and checks it is refused (exit 2) or allowed (exit 0). A fake `gh`
# on PATH serves canned check results, so nothing touches GitHub.
#
#   bash .claude/hooks/test_gate.sh
set -u
HOOK="$(cd "$(dirname "$0")" && pwd)/gate.py"
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
FAILS=0

# A repo on branch "work" and one on "main", both with a GitHub origin.
for b in work main; do
  git init -q -b main "$T/$b" && git -C "$T/$b" remote add origin https://github.com/Volee-Team/Volee.git
  git -C "$T/$b" -c user.email=t@t -c user.name=t commit -q --allow-empty -m init
  [ "$b" = work ] && git -C "$T/$b" checkout -q -b work
done

# Fake gh: PR head is abc123; check runs come from $CHECKS (one per line,
# "name<TAB>status<TAB>conclusion"); GH_FAIL=1 makes every call fail.
mkdir -p "$T/bin"
cat > "$T/bin/gh" <<'GH'
#!/usr/bin/env bash
[ "${GH_FAIL:-0}" = 1 ] && exit 1
case "$2" in
  */pulls/*) echo abc123 ;;
  */check-runs*) printf '%b' "${CHECKS:-}" ;;
  */actions/runs*)
    # WORKFLOW_JSON runs the hook's own jq filter on real-shaped JSON.
    if [ -n "${WORKFLOW_JSON:-}" ]; then printf '%s' "$WORKFLOW_JSON" | jq -r "$4"
    else printf '%b' "${WORKFLOW-completed\tsuccess\n}"; fi ;;
esac
GH
chmod +x "$T/bin/gh"

run() {  # NAME EXPECT(refuse|allow) DIR COMMAND [ENV...]
  local name=$1 expect=$2 dir=$3 cmd=$4; shift 4
  local rc
  python3 -c 'import json,sys; print(json.dumps({"tool_name":"Bash","tool_input":{"command":sys.argv[1]},"cwd":sys.argv[2]}))' "$cmd" "$dir" \
    | env PATH="$T/bin:$PATH" "$@" python3 "$HOOK" 2>/dev/null; rc=$?
  if { [ "$expect" = refuse ] && [ $rc -eq 2 ]; } || { [ "$expect" = allow ] && [ $rc -eq 0 ]; }; then
    echo "  ok    $name ($expect)"
  else
    echo "  FAIL  $name: expected $expect, hook exited $rc"; FAILS=1
  fi
}

W=$T/work; M=$T/main
GREEN='checks\tcompleted\tsuccess\nlint\tcompleted\tskipped\n'
RED='checks\tcompleted\tsuccess\nprobes\tcompleted\tfailure\n'
PENDING='checks\tin_progress\t\n'

echo "pushes"
run "push own branch"                  allow  "$W" "git push -u origin claude/x"
run "bare push from a branch"          allow  "$W" "git push"
run "push origin main"                 refuse "$W" "git push origin main"
run "push HEAD:main"                   refuse "$W" "git push origin HEAD:main"
run "push refs/heads/main"             refuse "$W" "git push origin work:refs/heads/main"
run "push HEAD while on main"          refuse "$M" "git push origin HEAD"
run "bare push while on main"          refuse "$M" "git push"
run "push --all"                       refuse "$W" "git push --all origin"
run "delete main"                      refuse "$W" "git push origin :main"
run "force push"                       refuse "$W" "git push --force origin claude/x"
run "force push -f"                    refuse "$W" "git push -f origin claude/x"
run "force-with-lease"                 refuse "$W" "git push --force-with-lease origin claude/x"
run "plus refspec"                     refuse "$W" "git push origin +claude/x"
run "push to main after &&"            refuse "$W" "git add a && git commit -m x && git push origin main"
run "git -C dir push main"             refuse "/" "git -C $W push origin main"
run "cd to main repo then bare push"   refuse "/" "cd $M && git push"
run "message mentioning push main"     allow  "$W" "git commit -m 'never git push origin main'"
run "branch named main-fix"            allow  "$W" "git push origin main-fix"

run "multi-line push to main"          refuse "$W" $'git add -A\ngit push origin main'
run "multi-line force push"            refuse "$W" $'git status\ngit push --force origin work'
run "heredoc only mentions it"         allow  "$W" $'git commit -F - <<\'EOF\'\nnever git push origin main\nEOF\ngit push origin claude/x'
run "bash -c push main"                refuse "$W" 'bash -c "git push origin main"'
run "if/then push main"                refuse "$W" 'if true; then git push origin main; fi'
run "brace group push main"            refuse "$W" '{ git push origin main; }'
run "--git-dir push main"              refuse "$W" "git --git-dir .git push origin main"
run "HEAD:heads/main"                  refuse "$W" "git push origin HEAD:heads/main"

echo "merges"
run "multi-line gh pr merge, red"      refuse "$W" $'echo hi\ngh pr merge 41' CHECKS="$RED"
run "gh -R pr merge, red"              refuse "$W" "gh -R Volee-Team/Volee pr merge 41" CHECKS="$RED"
run "checks green, workflow running"   refuse "$W" "gh pr merge 41" CHECKS="$GREEN" WORKFLOW='in_progress\t\n'
run "checks green, no workflow run"    refuse "$W" "gh pr merge 41" CHECKS="$GREEN" WORKFLOW=''
run "checks green, workflow failed"    refuse "$W" "gh pr merge 41" CHECKS="$GREEN" WORKFLOW='completed\tfailure\n'
run "checks green, db workflow failed" refuse "$W" "gh pr merge 41" CHECKS="$GREEN" \
  WORKFLOW_JSON='{"workflow_runs":[{"name":"checks","status":"completed","conclusion":"success"},{"name":"db","status":"completed","conclusion":"failure"}]}'
run "a skipped workflow is fine"       allow  "$W" "gh pr merge 41" CHECKS="$GREEN" \
  WORKFLOW_JSON='{"workflow_runs":[{"name":"checks","status":"completed","conclusion":"success"},{"name":"db","status":"completed","conclusion":"skipped"}]}'
run "a cancelled workflow blocks"      refuse "$W" "gh pr merge 41" CHECKS="$GREEN" \
  WORKFLOW_JSON='{"workflow_runs":[{"name":"checks","status":"completed","conclusion":"success"},{"name":"db","status":"completed","conclusion":"cancelled"}]}'
run "every workflow green"             allow  "$W" "gh pr merge 41" CHECKS="$GREEN" \
  WORKFLOW_JSON='{"workflow_runs":[{"name":"checks","status":"completed","conclusion":"success"},{"name":"db","status":"completed","conclusion":"success"}]}'
run "gh api --method=PATCH main"       refuse "$W" "gh api --method=PATCH repos/o/r/git/refs/heads/main -f sha=x"
run "gh api -XPATCH main"              refuse "$W" "gh api -XPATCH repos/o/r/git/refs/heads/main -f sha=x"
run "gh api fields imply POST on main" refuse "$W" "gh api repos/o/r/git/refs/heads/main -f sha=x"
run "gh api merges endpoint"           refuse "$W" "gh api repos/o/r/merges -f base=main -f head=work"
run "graphql mergePullRequest"         refuse "$W" "gh api graphql -f query='mutation{mergePullRequest(input:{pullRequestId:\"x\"}){clientMutationId}}'"
run "PATCH main-fix ref"               allow  "$W" "gh api -X PATCH repos/o/r/git/refs/heads/main-fix -f sha=x"
run "GET is-merged"                    allow  "$W" "gh api repos/Volee-Team/Volee/pulls/41/merge" CHECKS="$RED"
run "gh pr merge, all green"           allow  "$W" "gh pr merge 41 --squash" CHECKS="$GREEN"
run "gh pr merge, one red"             refuse "$W" "gh pr merge 41 --squash" CHECKS="$RED"
run "gh pr merge, pending"             refuse "$W" "gh pr merge 41" CHECKS="$PENDING"
run "gh pr merge, no checks yet"       refuse "$W" "gh pr merge 41" CHECKS=""
run "gh pr merge, no number"           refuse "$W" "gh pr merge --squash" CHECKS="$GREEN"
run "gh pr merge, gh fails"            refuse "$W" "gh pr merge 41" GH_FAIL=1
run "gh api merge, green"              allow  "$W" "gh api -X PUT repos/Volee-Team/Volee/pulls/41/merge -f merge_method=squash" CHECKS="$GREEN"
run "gh api merge, red"                refuse "$W" "gh api -X PUT repos/Volee-Team/Volee/pulls/41/merge -f merge_method=squash" CHECKS="$RED"
run "gh api read PR"                   allow  "$W" "gh api repos/Volee-Team/Volee/pulls/41" CHECKS="$RED"
run "gh api move main"                 refuse "$W" "gh api -X PATCH repos/Volee-Team/Volee/git/refs/heads/main -f sha=abc"
run "gh api read main ref"             allow  "$W" "gh api repos/Volee-Team/Volee/git/refs/heads/main"
run "unrelated command"                allow  "$W" "ls -la"

echo "production database and functions"
# A clone whose origin/main has migration a and function f. Locally it adds
# an unmerged migration b, edits a copy of a, and adds an unmerged function g.
git init -q --bare -b main "$T/origin.git"
git clone -q "$T/origin.git" "$T/db" 2>/dev/null
D=$T/db
mkdir -p "$D/supabase/migrations" "$D/supabase/functions/f" "$D/supabase/functions/_shared"
echo "select 1;" > "$D/supabase/migrations/20260101000000_a.sql"
echo "select 2;" > "$D/supabase/migrations/20260101000001_c.sql"
echo "export {}" > "$D/supabase/functions/f/index.ts"
echo "export {}" > "$D/supabase/functions/_shared/x.ts"
echo "[api]" > "$D/supabase/config.toml"
git -C "$D" add . && git -C "$D" -c user.email=t@t -c user.name=t commit -q -m base && git -C "$D" push -q origin main 2>/dev/null
git -C "$D" checkout -q -b work
echo "select 3;" > "$D/supabase/migrations/20260102000000_b.sql"
echo "select 22;" > "$D/supabase/migrations/20260101000001_c.sql"
mkdir -p "$D/supabase/functions/g" && echo "export {}" > "$D/supabase/functions/g/index.ts"
run "apply merged migration"           allow  "$D" "supabase db query --linked -f supabase/migrations/20260101000000_a.sql"
run "apply unmerged migration"         refuse "$D" "supabase db query --linked -f supabase/migrations/20260102000000_b.sql"
run "apply migration edited locally"   refuse "$D" "supabase db query --linked -f supabase/migrations/20260101000001_c.sql"
run "unmerged, --file= form"           refuse "$D" "supabase db query --linked --file=supabase/migrations/20260102000000_b.sql"
run "unmerged, from another dir"       refuse "/" "cd $D && supabase db query --linked -f supabase/migrations/20260102000000_b.sql"
run "unmerged, via npx"                refuse "$D" "npx supabase db query --linked -f supabase/migrations/20260102000000_b.sql"
run "unmerged, emergency override"     allow  "$D" "VOLEE_ALLOW_UNMERGED=1 supabase db query --linked -f supabase/migrations/20260102000000_b.sql"
run "unmerged, local database"         allow  "$D" "supabase db query -f supabase/migrations/20260102000000_b.sql"
run "read-only probe file"             allow  "$D" "supabase db query --linked -f tests/sql/probe.sql"
run "db push"                          refuse "$D" "supabase db push"
run "db push, override doesn't help"   refuse "$D" "VOLEE_ALLOW_UNMERGED=1 supabase db push --linked"
run "db reset linked"                  refuse "$D" "supabase db reset --linked"
run "db reset local"                   allow  "$D" "supabase db reset"
run "global flag before subcommand"   refuse "$D" "supabase --workdir . db push"
run "-o json before db query"          refuse "$D" "supabase -o json db query --linked -f supabase/migrations/20260102000000_b.sql"
run "--linked=true reset"              refuse "$D" "supabase db reset --linked=true"
run "--linked=true unmerged query"     refuse "$D" "supabase db query --linked=true -f supabase/migrations/20260102000000_b.sql"
run "-f= form"                         refuse "$D" "supabase db query --linked -f=supabase/migrations/20260102000000_b.sql"
run "-fPATH form"                      refuse "$D" "supabase db query --linked -fsupabase/migrations/20260102000000_b.sql"
run "variable in path"                 refuse "$D" "supabase db query --linked -f \$X/b.sql"
run "wrong-case path"                  refuse "$D" "supabase db query --linked -f Supabase/Migrations/20260102000000_b.sql"
mkdir -p "$D/tests/sql" && ln -s ../../supabase/migrations/20260102000000_b.sql "$D/tests/sql/link.sql"
run "symlink to unmerged migration"    refuse "$D" "supabase db query --linked -f tests/sql/link.sql"
run "override not at the start"        refuse "$D" "supabase db query --linked -f supabase/migrations/20260102000000_b.sql VOLEE_ALLOW_UNMERGED=1"
run "full path to the CLI"             refuse "$D" "/opt/homebrew/bin/supabase db push"
run "npx -y supabase@latest"           refuse "$D" "npx -y supabase@latest db push"
run "timeout wrapper"                  refuse "$D" "timeout 60 supabase db push"
run "migration up linked"              refuse "$D" "supabase migration up --linked"
run "migration up local"               allow  "$D" "supabase migration up"
run "--workdir on deploy"              refuse "$D" "supabase functions deploy f --workdir /other"
run "SUPABASE_WORKDIR on deploy"       refuse "$D" "SUPABASE_WORKDIR=/other supabase functions deploy f"
run "deploy merged function"           allow  "$D" "supabase functions deploy f"
run "deploy unmerged function"         refuse "$D" "supabase functions deploy g"
run "deploy all with one unmerged"     refuse "$D" "supabase functions deploy"
echo "# local edit" >> "$D/supabase/config.toml"
run "deploy f, config.toml edited"     refuse "$D" "supabase functions deploy f"
git -C "$D" checkout -q -- supabase/config.toml
echo "// edit" >> "$D/supabase/functions/_shared/x.ts"
run "deploy f, _shared edited"         refuse "$D" "supabase functions deploy f --project-ref abc"
run "deploy f, _shared edited, override" allow "$D" "VOLEE_ALLOW_UNMERGED=1 supabase functions deploy f"

[ $FAILS -eq 0 ] && echo "gate: all cases behave." || exit 1
