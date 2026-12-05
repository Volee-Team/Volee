#!/usr/bin/env python3
"""PreToolUse hook on Bash: refuses what CLAUDE.md "How changes ship" forbids.

Exit 2 = the command does not run and Claude is told why. Refused:

1. A push to main: `git push origin main`, `HEAD:main`, `refs/heads/main`,
   `--all`/`--mirror`, or a bare `git push` whose destination is main.
2. Any force push (`-f`, `--force`, `--force-with-lease`, a `+refspec`).
3. A PR merge (`gh pr merge N`, or `gh api ... pulls/N/merge`) while any
   check on the PR's head commit is not green, or when no check has run.
4. Moving main through the API (`gh api ... git/refs/heads/main`).

GitHub cannot enforce required checks on this private repo without GitHub
Team, so this is the guardrail in the meantime. It only sees what Claude runs;
a person at a terminal is not stopped by it.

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


def segments(cmd):
    """Split a shell command into simple commands, as token lists."""
    try:
        lex = shlex.shlex(cmd, posix=True, punctuation_chars=";&|()\n")
        lex.whitespace_split = True
        lex.commenters = ""
        toks = list(lex)
    except ValueError:
        # Unbalanced quotes: fall back to a crude split so we still look.
        toks = cmd.split()
    seg = []
    for t in toks:
        if t and set(t) <= set(";&|()\n"):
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
    while i < len(seg) and (re.match(r"^[A-Za-z_][A-Za-z0-9_]*=", seg[i]) or seg[i] in ("env", "sudo", "command", "nohup", "time")):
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
        if seg[i] == "-c":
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
        dst = re.sub(r"^refs/heads/", "", dst or "")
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


def current_repo(cwd):
    url = git(["remote", "get-url", "origin"], cwd) or ""
    m = re.search(r"github\.com[:/]([^/]+/[^/.]+)", url)
    return m.group(1) if m else None


def check_gh(seg, cwd):
    if len(seg) >= 3 and seg[1] == "pr" and seg[2] == "merge":
        pr = next((a for a in seg[3:] if re.match(r"^\d+$", a)), None)
        m = next((re.search(r"/pull/(\d+)", a) for a in seg[3:] if "/pull/" in a), None)
        pr = pr or (m.group(1) if m else None)
        if not pr:
            refuse("name the PR number in `gh pr merge` so its checks can be read first.")
        repo = None
        for j, a in enumerate(seg):
            if a in ("-R", "--repo") and j + 1 < len(seg):
                repo = seg[j + 1]
        repo = repo or current_repo(cwd)
        if not repo:
            refuse("could not tell which repo this merge is in; pass --repo.")
        checks_green(repo, pr)
    elif len(seg) >= 2 and seg[1] == "api":
        for a in seg[2:]:
            m = re.search(r"repos/([^/\s]+/[^/\s]+)/pulls/(\d+)/merge\b", a)
            if m:
                checks_green(m.group(1), m.group(2))
            if re.search(r"repos/[^/\s]+/[^/\s]+/git/refs/heads/main\b", a):
                method = next((seg[j + 1] for j, x in enumerate(seg) if x in ("-X", "--method") and j + 1 < len(seg)), "GET")
                if method.upper() != "GET":
                    refuse("moving main through the API is refused. Every change goes through a PR.")


def main():
    try:
        data = json.load(sys.stdin)
    except Exception:
        return
    cmd = (data.get("tool_input") or {}).get("command") or ""
    cwd = data.get("cwd") or os.getcwd()
    for seg in segments(cmd):
        seg = strip_prefix(seg)
        if not seg:
            continue
        if seg[0] == "cd" and len(seg) > 1:
            cwd = os.path.join(cwd, os.path.expanduser(seg[1]))
        elif seg[0] == "git":
            check_push(seg, cwd)
        elif seg[0] == "gh":
            check_gh(seg, cwd)


if __name__ == "__main__":
    main()
