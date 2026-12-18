"""Resolve which commits an /aftervibe run should score, and which session transcripts produced them.

usage:
  resolve.py                      # current session (CLAUDE_CODE_SESSION_ID): commits since the previous /aftervibe
  resolve.py <sha>|<a>..<b> ...   # explicit commits/ranges; transcripts found by searching for commit subjects

Prints a JSON plan to stdout: {"units": [{repo, base, head, commits, transcripts, since}], "warnings": [...]}.
A unit is one linear chain of commits scored as a single change (diff base..head).
"""
import glob
import json
import os
import re
import shutil
import subprocess
import sys

PROJECTS = os.path.expanduser("~/.claude/projects")
GIT_COMMIT_RE = re.compile(r"\bgit\b(?:\s+-C\s+\S+|\s+-c\s+\S+)*\s+commit\b")
SHA_OUT_RE = re.compile(r"\[[^\]\s]+(?: \(root-commit\))? ([0-9a-f]{7,40})\]")
CD_RE = re.compile(r"(?:^|[;&|]\s*)cd\s+(\"[^\"]+\"|'[^']+'|[^\s;&|]+)")
GIT_C_RE = re.compile(r"\bgit\s+-C\s+(\"[^\"]+\"|'[^']+'|\S+)")
INVOCATION_MARKERS = ("<command-name>/aftervibe</command-name>",)


def git(repo, *args, check=True):
    r = subprocess.run(["git", "-C", repo, *args], capture_output=True, text=True)
    if check and r.returncode:
        raise RuntimeError(f"git {' '.join(args)} in {repo}: {r.stderr.strip()}")
    return r.stdout.strip() if r.returncode == 0 else None


def unquote(s):
    return s[1:-1] if s[:1] in "\"'" and s[-1:] == s[:1] else s


def session_files(main_jsonl):
    """Main transcript plus its subagent transcripts, oldest first."""
    sid_dir = main_jsonl[: -len(".jsonl")]
    subs = glob.glob(os.path.join(sid_dir, "subagents", "*.jsonl"))
    return [main_jsonl] + sorted(subs, key=os.path.getmtime)


def iter_entries(path):
    with open(path, errors="replace") as f:
        for line in f:
            try:
                yield json.loads(line)
            except json.JSONDecodeError:
                continue


def is_invocation(entry):
    """True for a user-typed /aftervibe or a model Skill call to aftervibe."""
    m = entry.get("message")
    if not isinstance(m, dict):
        return False
    content = m.get("content")
    if entry.get("type") == "user":
        text = content if isinstance(content, str) else " ".join(
            b.get("text", "") for b in content or [] if isinstance(b, dict))
        return any(k in text for k in INVOCATION_MARKERS)
    if entry.get("type") == "assistant" and isinstance(content, list):
        return any(b.get("type") == "tool_use" and b.get("name") == "Skill"
                   and (b.get("input") or {}).get("skill") == "aftervibe" for b in content)
    return False


def commit_evidence(paths, since_ts):
    """Collect (cwd candidates, commit-message texts, printed SHAs) from git-commit tool calls after since_ts."""
    dirs, messages, shas = set(), [], set()
    pending = {}
    for path in paths:
        for e in iter_entries(path):
            ts = e.get("timestamp") or ""
            if since_ts and ts and ts <= since_ts:
                continue
            m = e.get("message")
            if not isinstance(m, dict) or not isinstance(m.get("content"), list):
                continue
            for b in m["content"]:
                if b.get("type") == "tool_use":
                    cmd = (b.get("input") or {}).get("command")
                    if isinstance(cmd, str) and GIT_COMMIT_RE.search(cmd):
                        messages.append(cmd)
                        pending[b.get("id")] = True
                        for rx in (CD_RE, GIT_C_RE):
                            dirs.update(unquote(d) for d in rx.findall(cmd))
                        if e.get("cwd"):
                            dirs.add(e["cwd"])
                elif b.get("type") == "tool_result" and pending.pop(b.get("tool_use_id"), False):
                    body = b.get("content")
                    body = body if isinstance(body, str) else json.dumps(body)
                    shas.update(SHA_OUT_RE.findall(body))
    return dirs, messages, shas


def repo_of(path):
    """Toplevel of the repo containing path; a vanished worktree falls back to its nearest existing ancestor repo."""
    path = os.path.expanduser(path)
    if "$" in path or not os.path.isabs(path):
        return None
    while path and not os.path.isdir(path):
        parent = os.path.dirname(path)
        if parent == path:
            return None
        path = parent
    return git(path, "rev-parse", "--show-toplevel", check=False)


def commits_matching(repo, since_ts, messages, shas):
    """Commits in repo (any ref) committed after since_ts whose subject appears in a git-commit command."""
    since = [f"--since={since_ts}"] if since_ts else []
    out = git(repo, "log", "--all", "--no-merges", *since, "--format=%H%x1f%s%x1f%cI", check=False) or ""
    found = {}
    for line in out.splitlines():
        sha, subject, cdate = line.split("\x1f")
        if any(subject and subject in msg for msg in messages):
            found[sha] = cdate
    for short in shas:
        full = git(repo, "rev-parse", "--verify", "--quiet", f"{short}^{{commit}}", check=False)
        if full:
            found.setdefault(full, git(repo, "show", "-s", "--format=%cI", full))
    if not found:
        # Branch gone after a squash merge: use the squash commit whose body lists a session commit as "* subject".
        subjects = {m.group(1) for msg in messages
                    for m in re.finditer(r"commit\b[^\n]*?\s-[A-Za-z]*m\s+[\"']([^\"']{12,})[\"']", msg)}
        out = git(repo, "log", "--all", *since, "--format=%H%x1f%cI%x1f%b%x1e", check=False) or ""
        for rec in out.split("\x1e"):
            parts = rec.strip().split("\x1f")
            if len(parts) == 3 and any(f"* {s}" in parts[2] for s in subjects):
                found[parts[0]] = parts[1]
    # Keep only the latest commit per subject (amends/rebases leave older copies on other refs).
    by_subject = {}
    for sha in found:
        subj = git(repo, "show", "-s", "--format=%s", sha)
        if subj not in by_subject or found[sha] > found[by_subject[subj]]:
            by_subject[subj] = sha
    return set(by_subject.values())


def chains(repo, commits):
    """Split commits into maximal linear chains; each chain's range base..head contains only session commits."""
    dated = sorted(commits, key=lambda c: git(repo, "show", "-s", "--format=%cI", c))
    chains_ = []  # each: list of shas, parent-linked
    for c in dated:
        parent = git(repo, "rev-parse", "--verify", "--quiet", f"{c}^", check=False)
        tail = next((ch for ch in chains_ if ch[-1] == parent), None)
        (tail.append(c) if tail else chains_.append([c]))
    return [{"repo": repo, "base": git(repo, "rev-parse", "--verify", "--quiet", f"{ch[0]}^", check=False),
             "head": ch[-1], "commits": ch} for ch in chains_]


def current_session():
    sid = os.environ.get("CLAUDE_CODE_SESSION_ID")
    if not sid:
        sys.exit("CLAUDE_CODE_SESSION_ID not set; pass commit SHAs explicitly.")
    hits = glob.glob(os.path.join(PROJECTS, "*", f"{sid}.jsonl"))
    if not hits:
        sys.exit(f"transcript for session {sid} not found under {PROJECTS}")
    main = hits[0]
    invocations = [e.get("timestamp") for e in iter_entries(main) if is_invocation(e)]
    # The last invocation is the current one; the one before it is the boundary.
    since = invocations[-2] if len(invocations) >= 2 else None
    return main, since


def plan_current():
    main, since = current_session()
    paths = session_files(main)
    dirs, messages, shas = commit_evidence(paths, since)
    warnings, units, repos = [], [], {}
    for d in dirs:
        top = repo_of(d)
        if top:
            common = os.path.realpath(git(top, "rev-parse", "--git-common-dir"))
            repos.setdefault(common, top)
        elif "$" not in d:
            warnings.append(f"skipped {d}: not inside a git repository")
    for top in repos.values():
        commits = commits_matching(top, since, messages, shas)
        for u in chains(top, commits) if commits else []:
            u.update(transcripts=paths, since=since)
            units.append(u)
    return {"units": units, "warnings": warnings}


def slug(path):
    return re.sub(r"[^A-Za-z0-9]", "-", os.path.realpath(path))


def search_transcripts(repo, needles):
    """Transcripts (main session files) mentioning any needle, searched in this repo's project dirs first."""
    roots = [p for p in glob.glob(os.path.join(PROJECTS, slug(repo) + "*")) if os.path.isdir(p)] or [PROJECTS]
    hits = {}
    rg = shutil.which("rg")
    for needle in needles:
        cmd = ([rg, "-l", "-F", "--glob", "*.jsonl", needle, *roots] if rg
               else ["grep", "-rlF", "--include=*.jsonl", needle, *roots])
        for f in subprocess.run(cmd, capture_output=True, text=True).stdout.split():
            main = re.sub(r"/([^/]+)/subagents/[^/]+\.jsonl$", r"/\1.jsonl", f)
            if not os.path.exists(main):
                continue
            hits[main] = hits.get(main, 0) + 1
    return sorted(hits, key=lambda f: (-hits[f], os.path.getmtime(f)))


def plan_explicit(specs):
    repo = repo_of(os.getcwd())
    if not repo:
        sys.exit("run from inside the git repository that holds the commits")
    units, warnings = [], []
    for spec in specs:
        if ".." in spec:
            a, b = spec.split("..", 1)
            base, head = git(repo, "rev-parse", a), git(repo, "rev-parse", b)
            commits = git(repo, "rev-list", "--reverse", f"{base}..{head}").split()
        else:
            head = git(repo, "rev-parse", f"{spec}^{{commit}}")
            base, commits = git(repo, "rev-parse", f"{head}^"), [head]
        needles = set()
        for c in commits:
            body = git(repo, "show", "-s", "--format=%s%n%b", c).splitlines()
            needles.add(body[0])
            # Squash-merge bodies list the original commit subjects as "* subject" bullets.
            needles.update(l[2:].strip() for l in body[1:] if l.startswith("* ") and len(l) > 12)
        needles = sorted(n for n in needles if len(n) >= 12)
        mains = search_transcripts(repo, needles)
        # Authoring sessions ran `git commit` with these subjects; others (reviews, triage) only mention them.
        authors = [m for m in mains if any(n in msg for msg in commit_evidence(session_files(m), None)[1] for n in needles)]
        if not authors:
            warnings.append(f"{spec}: no session transcript committed these subjects; skipped")
            continue
        paths = [p for m in sorted(authors, key=os.path.getmtime) for p in session_files(m)]
        units.append({"repo": repo, "base": base, "head": head, "commits": commits,
                      "transcripts": paths, "since": None})
    return {"units": units, "warnings": warnings}


def main():
    plan = plan_explicit(sys.argv[1:]) if sys.argv[1:] else plan_current()
    json.dump(plan, sys.stdout, indent=2)
    print()


if __name__ == "__main__":
    main()
