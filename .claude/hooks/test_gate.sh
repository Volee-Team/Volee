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

echo "merges"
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

[ $FAILS -eq 0 ] && echo "gate: all cases behave." || exit 1
