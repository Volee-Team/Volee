#!/usr/bin/env python3
"""PreToolUse hook on Bash: refuses what CLAUDE.md "How changes ship" forbids.

Exit 2 = the command does not run and Claude is told why. Refused:

1. A push to main: `git push origin main`, `HEAD:main`, `refs/heads/main`,
   `--all`/`--mirror`, or a bare `git push` whose destination is main.
2. Any force push (`-f`, `--force`, `--force-with-lease`, a `+refspec`).
3. A PR merge (`gh pr merge N`, or `gh api ... pulls/N/merge`) while any
   check on the PR's head commit is not green, or when no check has run.
4. Moving main through the API (`gh api ... git/refs/heads/main`).
5. `supabase db push` (production's migration history lacks the baseline,
   so a push would try to replay every migration) and `supabase db reset`
   against the linked project or a `--db-url` (that wipes production).
6. Applying a migration to production (`supabase db query --linked -f
   supabase/migrations/X.sql`) while that file is not on origin/main with the
   same content, and `supabase functions deploy` while the function's folder
   (or `_shared`) differs from origin/main. Production must never run code
   that main does not have. Emergency override: start the command with
   `VOLEE_ALLOW_UNMERGED=1`; the PR must then merge the same day.

GitHub's branch rules guard main on the server; this hook also stops the
mistake before it is made, and covers the Supabase commands GitHub can't see. It only sees what Claude runs;
a person at a terminal is not stopped by it.

Known limits: it reads commands, not intent, so a script file that pushes
is not seen; and a commit pushed between the check and the merge is not
re-checked (merge with the API's `sha` field set to the head you checked).

Tested by .claude/hooks/test_gate.sh (CI runs it).
"""
import json
import os
import re
import shlex
import subprocess
import sys

GREEN = {"success", "skipped", "neutral"}


def refuse(msg):
    print(f"gate: {msg}", file=sys.stderr)
    sys.exit(2)


def drop_heredocs(cmd):
    """Remove heredoc bodies, so a commit message or PR body that merely
    mentions `git push origin main` is not read as a command."""
    out, end = [], None
    for line in cmd.split("\n"):
        if end is not None:
            if line.strip() == end:
                end = None
            continue
        m = re.search(r"<<-?\s*(['\"]?)([A-Za-z_][A-Za-z0-9_]*)\1", line)
        if m:
            end = m.group(2)
        out.append(line)
    return "\n".join(out)


def segments(cmd):
    """Split a shell command into simple commands, as token lists.
    Newlines separate commands, like ; does."""
    cmd = drop_heredocs(cmd)
    try:
        lex = shlex.shlex(cmd, posix=True, punctuation_chars=";&|(){}\n")
        lex.whitespace = " \t\r"
        lex.whitespace_split = True
        lex.commenters = ""
        toks = list(lex)
    except ValueError:
        # Unbalanced quotes: fall back to a crude split so we still look.
        toks = cmd.split()
    seg = []
    for t in toks:
        if t and set(t) <= set(";&|(){}\n"):
            if seg:
                yield seg
            seg = []
        else:
            seg.append(t)
    if seg:
        yield seg


def strip_prefix(seg):
    """Drop leading VAR=value assignments and wrappers like env/sudo/command."""
    i = 0
    wrappers = ("env", "sudo", "command", "nohup", "time", "exec", "xargs", "then", "do", "else", "elif", "if", "while", "until", "!")
    while i < len(seg) and (re.match(r"^[A-Za-z_][A-Za-z0-9_]*=", seg[i]) or seg[i] in wrappers):
        i += 1
    return seg[i:]


def git(args, cwd):
    try:
        out = subprocess.run(["git", *args], cwd=cwd or None, capture_output=True, text=True, timeout=10)
        return out.stdout.strip() if out.returncode == 0 else None
    except Exception:
        return None


def check_push(seg, cwd):
    # git [-C dir] [-c k=v] push ...
    i, gdir = 1, cwd
    while i < len(seg) and seg[i] != "push":
        if seg[i] == "-C" and i + 1 < len(seg):
            gdir = os.path.join(cwd or "", seg[i + 1]); i += 2; continue
        if seg[i] in ("-c", "--git-dir", "--work-tree", "--namespace", "--exec-path"):
            i += 2; continue
        if seg[i].startswith("-"):
            i += 1; continue
        return  # some other git subcommand
    if i >= len(seg):
        return
    args = seg[i + 1:]
    positional, opts = [], []
    skip_next = False
    for a in args:
        if skip_next:
            skip_next = False; continue
        if a in ("-o", "--push-option", "--repo", "--receive-pack", "--exec"):
            skip_next = True; continue
        (opts if a.startswith("-") else positional).append(a)
    for o in opts:
        if o in ("-f", "--force") or o.startswith("--force-with-lease") or o == "--force-if-includes" \
           or (re.match(r"^-[a-zA-Z]+$", o) and "f" in o):
            refuse("force push refused. CLAUDE.md: never force-push. Push a new commit, or ask John.")
        if o in ("--all", "--mirror", "--branches"):
            refuse(f"`git push {o}` would update main. Push your branch by name.")
    refspecs = positional[1:]
    branch = git(["rev-parse", "--abbrev-ref", "HEAD"], gdir)
    if not refspecs:
        dest = git(["rev-parse", "--abbrev-ref", "--symbolic-full-name", "@{push}"], gdir)
        target = dest.split("/", 1)[1] if dest and "/" in dest else branch
        if target == "main":
            refuse("this push goes to main. CLAUDE.md: every change goes through a PR; push a branch and open one.")
        return
    for r in refspecs:
        if r.startswith("+"):
            refuse("force push (+refspec) refused. CLAUDE.md: never force-push.")
        src, _, dst = r.partition(":")
        if not _:
            dst = branch if src == "HEAD" else src
        dst = re.sub(r"^(refs/)?heads/", "", dst or "")
        if dst == "main":
            refuse("this push goes to main. CLAUDE.md: every change goes through a PR; push a branch and open one.")


def checks_green(repo, pr):
    def gh(path, q):
        try:
            out = subprocess.run(["gh", "api", path, "-q", q], capture_output=True, text=True, timeout=30)
            return out.stdout.strip() if out.returncode == 0 else None
        except Exception:
            return None
    sha = gh(f"repos/{repo}/pulls/{pr}", ".head.sha")
    if not sha:
        refuse(f"could not read PR #{pr} on {repo}; not merging blind.")
    runs = gh(f"repos/{repo}/commits/{sha}/check-runs?per_page=100", '.check_runs[] | .name + "\t" + .status + "\t" + (.conclusion // "")')
    if runs is None:
        refuse(f"could not read the checks of PR #{pr}; not merging blind.")
    rows = [(r.split("\t") + ["", ""])[:3] for r in runs.splitlines() if r.strip()]
    if not rows:
        refuse(f"PR #{pr} has no checks on {sha[:7]} yet. Wait for CI.")
    bad = [f"{n} ({s}{'/' + c if c else ''})" for n, s, c in rows if s != "completed" or c not in GREEN]
    if bad:
        refuse(f"PR #{pr} has checks that are not green: {', '.join(bad)}. Merge only when every check passes.")
    # Jobs that depend on other jobs (ios needs changes) only get a check run
    # once their turn comes, so green check runs alone can mean "not queued
    # yet". Every workflow run on the head (checks, db, prod-smoke when its
    # paths changed) must itself have finished green.
    wf = gh(f"repos/{repo}/actions/runs?head_sha={sha}&per_page=100", '.workflow_runs[] | .status + "\t" + (.conclusion // "")')
    if wf is None:
        refuse(f"could not read the workflow runs of PR #{pr}; not merging blind.")
    wrows = [(r.split("\t") + [""])[:2] for r in wf.splitlines() if r.strip()]
    if not wrows:
        refuse(f"no workflow has run on {sha[:7]} yet. Wait for CI.")
    if any(st != "completed" or c not in GREEN for st, c in wrows):
        refuse(f"a workflow on {sha[:7]} is not finished green ({', '.join('/'.join(x for x in r if x) for r in wrows)}).")


def current_repo(cwd):
    url = git(["remote", "get-url", "origin"], cwd) or ""
    m = re.search(r"github\.com[:/]([^/]+/[^/.]+)", url)
    return m.group(1) if m else None


def gh_method(seg):
    method = None
    for j, x in enumerate(seg):
        if x in ("-X", "--method") and j + 1 < len(seg):
            method = seg[j + 1]
        elif x.startswith("--method="):
            method = x.split("=", 1)[1]
        elif re.match(r"^-X[A-Za-z]+$", x):
            method = x[2:]
    if method:
        return method.upper()
    fields = ("-f", "-F", "--field", "--raw-field", "--input")
    if any(x in fields or x.startswith(tuple(f + "=" for f in fields[2:])) for x in seg):
        return "POST"  # gh api switches to POST when fields are given
    return "GET"


def check_gh(seg, cwd):
    # Global -R/--repo before the subcommand: gh -R o/r pr merge 5
    repo_flag = None
    while len(seg) >= 3 and seg[1] in ("-R", "--repo"):
        repo_flag = seg[2]
        seg = [seg[0]] + seg[3:]
    if len(seg) >= 3 and seg[1] == "pr" and seg[2] == "merge":
        pr = next((a for a in seg[3:] if re.match(r"^\d+$", a)), None)
        m = next((re.search(r"/pull/(\d+)", a) for a in seg[3:] if "/pull/" in a), None)
        pr = pr or (m.group(1) if m else None)
        if not pr:
            refuse("name the PR number in `gh pr merge` so its checks can be read first.")
        repo = repo_flag
        for j, a in enumerate(seg):
            if a in ("-R", "--repo") and j + 1 < len(seg):
                repo = seg[j + 1]
        repo = repo or current_repo(cwd)
        if not repo:
            refuse("could not tell which repo this merge is in; pass --repo.")
        checks_green(repo, pr)
    elif len(seg) >= 2 and seg[1] == "api":
        write = gh_method(seg) != "GET"
        if "graphql" in seg[2:] and re.search(r"mergePullRequest|enablePullRequestAutoMerge|updateRefs?\b|mergeBranch", " ".join(seg)):
            refuse("merging or moving refs through GraphQL is refused. Merge with `gh api -X PUT repos/O/R/pulls/N/merge` so the checks gate runs.")
        for a in seg[2:]:
            m = re.search(r"repos/([^/\s]+/[^/\s]+)/pulls/(\d+)/merge(?![A-Za-z0-9_-])", a)
            if m and write:
                checks_green(m.group(1), m.group(2))
            if write and re.search(r"repos/[^/\s]+/[^/\s]+/merges(?![A-Za-z0-9_/-])", a):
                refuse("merging a branch through the merges API skips the PR. Open a PR instead.")
            if write and re.search(r"repos/[^/\s]+/[^/\s]+/git/refs/heads/main(?![A-Za-z0-9_-])", a):
                refuse("moving main through the API is refused. Every change goes through a PR.")


def repo_root(cwd):
    return git(["rev-parse", "--show-toplevel"], cwd)


def fetch_main(root):
    try:
        subprocess.run(["git", "fetch", "-q", "origin", "main"], cwd=root, capture_output=True, timeout=20,
                       env={**os.environ, "GIT_TERMINAL_PROMPT": "0"})
    except Exception:
        pass  # an old origin/main only makes the check stricter


def unmerged_migration(path, cwd):
    """Why `path` may not be applied yet, or None when origin/main has it as is."""
    full = os.path.realpath(os.path.join(cwd, path))
    root = repo_root(os.path.dirname(full) if os.path.isdir(os.path.dirname(full)) else cwd)
    if not root:
        return f"{path} is outside the repo, so the gate can't tell what it is. Put read-only queries in tests/sql/"
    rel = os.path.relpath(full, root)
    if not rel.lower().startswith("supabase/migrations/"):  # macOS disks ignore case
        return None
    fetch_main(root)
    try:
        on_main = subprocess.run(["git", "show", f"origin/main:{rel}"], cwd=root, capture_output=True, timeout=10)
        local = open(full, "rb").read()
    except Exception as e:
        return f"could not compare {rel} with origin/main ({e!r})"
    if on_main.returncode != 0:
        return f"{rel} is not on origin/main yet"
    if on_main.stdout != local:
        return f"{rel} differs from the copy on origin/main"
    return None


def unmerged_function(names, cwd):
    root = repo_root(cwd)
    if not root:
        return "not in a git checkout, so the function can't be on main"
    fetch_main(root)
    paths = [f"supabase/functions/{n}" for n in names] + ["supabase/functions/_shared", "supabase/config.toml"] if names else ["supabase/functions", "supabase/config.toml"]
    try:
        diff = subprocess.run(["git", "diff", "--quiet", "origin/main", "--", *paths], cwd=root, capture_output=True, timeout=10)
        new = subprocess.run(["git", "ls-files", "--others", "--exclude-standard", "--", *paths], cwd=root, capture_output=True, text=True, timeout=10)
    except Exception as e:
        return f"could not compare with origin/main ({e!r})"
    if diff.returncode != 0 or new.stdout.strip():
        return f"{', '.join(paths)} differs from origin/main"
    return None


def check_supabase(seg, cwd, override, env):
    args = seg[1:]
    words, skip = [], False
    for a in args:
        if skip:
            skip = False; continue
        if a in ("--workdir", "-o", "--output", "--profile", "--dns-resolver", "--network-id", "--project-ref", "--db-url"):
            skip = True; continue
        if not a.startswith("-"):
            words.append(a)
    linked = any(a in ("--linked", "--db-url") or a.startswith(("--linked=", "--db-url=")) for a in args)
    if (any(a == "--workdir" or a.startswith("--workdir=") for a in args) or "SUPABASE_WORKDIR" in env) \
       and not override and (linked or words[:2] == ["functions", "deploy"]):
        refuse("--workdir / SUPABASE_WORKDIR on a production command is refused: the gate can't see what that folder holds.")
    if words[:2] == ["migration", "up"] and linked:
        refuse("`supabase migration up` against production replays history it lacks, like `db push`. Refused.")
    if words[:2] == ["db", "push"]:
        refuse("`supabase db push` is refused: production's migration history lacks the baseline. "
               "Apply one merged migration with `supabase db query --linked -f supabase/migrations/<file>`.")
    if words[:2] == ["db", "reset"] and linked:
        refuse("`supabase db reset` against the linked project wipes production. Refused.")
    if override:
        return
    if words[:2] == ["db", "query"] and linked:
        for j, a in enumerate(args):
            f = args[j + 1] if a in ("-f", "--file") and j + 1 < len(args) else \
                a.split("=", 1)[1] if a.startswith(("--file=", "-f=")) else \
                a[2:] if a.startswith("-f") and len(a) > 2 else None
            if f:
                f = os.path.expandvars(os.path.expanduser(f))
                if "$" in f:
                    refuse(f"can't tell which file `{f}` is; spell the path out.")
            why = f and unmerged_migration(f, cwd)
            if why:
                refuse(f"{why}. Apply migrations only once their PR has merged "
                       "(emergency: prefix VOLEE_ALLOW_UNMERGED=1 and merge the same day).")
    if words[:2] == ["functions", "deploy"]:
        names, skip = [], False
        for a in args[2:]:
            if skip:
                skip = False; continue
            if a in ("--project-ref", "--import-map", "--workdir", "--env-file", "--jobs", "-j"):
                skip = True; continue
            if not a.startswith("-"):
                names.append(a)
        names = [n for n in names if n not in ("functions", "deploy")]
        why = unmerged_function(names, cwd)
        if why:
            refuse(f"{why}. Deploy only what main has: merge the PR first "
                   "(emergency: prefix VOLEE_ALLOW_UNMERGED=1 and merge the same day).")


def main():
    try:
        data = json.load(sys.stdin)
    except Exception:
        return
    cmd = (data.get("tool_input") or {}).get("command") or ""
    cwd = data.get("cwd") or os.getcwd()
    try:
        inspect(cmd, cwd, 0)
    except SystemExit:
        raise
    except Exception as e:  # fail closed on anything that looks risky
        if re.search(r"push|merge|refs/heads|supabase", cmd):
            refuse(f"internal error ({e!r}) while checking a push or merge; refusing to be safe.")


def inspect(cmd, cwd, depth):
    for seg in segments(cmd):
        lead = []
        for x in seg:
            if not re.match(r"^[A-Za-z_][A-Za-z0-9_]*=", x) and x != "env":
                break
            lead.append(x)
        env = {x.split("=", 1)[0] for x in lead if "=" in x}
        override = "VOLEE_ALLOW_UNMERGED=1" in lead
        seg = strip_prefix(seg)
        if seg[:1] in (["timeout"], ["gtimeout"]) and len(seg) > 2:
            seg = strip_prefix(seg[2:])
        if seg and seg[0] in ("npx", "bunx", "pnpm"):
            rest = [x for x in seg[1:] if not x.startswith("-") and x != "dlx"]
            if rest and re.match(r"^supabase(@.*)?$", rest[0]):
                seg = ["supabase"] + seg[seg.index(rest[0]) + 1:]
        if seg:
            seg = [os.path.basename(seg[0])] + seg[1:]
        if not seg:
            continue
        if seg[0] in ("bash", "sh", "zsh") and "-c" in seg and depth < 3:
            j = seg.index("-c")
            if j + 1 < len(seg):
                inspect(seg[j + 1], cwd, depth + 1)
            continue
        if seg[0] == "cd" and len(seg) > 1:
            cwd = os.path.join(cwd, os.path.expanduser(seg[1]))
        elif seg[0] == "git":
            check_push(seg, cwd)
        elif seg[0] == "gh":
            check_gh(seg, cwd)
        elif seg[0] == "supabase":
            check_supabase(seg, cwd, override, env)


if __name__ == "__main__":
    main()
