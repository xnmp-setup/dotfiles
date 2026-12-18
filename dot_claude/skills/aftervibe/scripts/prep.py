"""Build an AfterVibe task bundle and the two history-free checkouts for one plan unit.

usage: prep.py <plan.json> <unit_index> [--behavior-only]
Prints JSON: {run_dir, gt_dir, regen_dir, cargo_target_dir, summary}.

run_dir (kept):   $XDG_STATE_HOME/aftervibe/<repo>/<head7>-<stamp>/  transcript, diff, prompts, report
checkouts (temp): gt = head tree (reference C); regen = base tree + C's test files;
                  regen-behavior = a second regen checkout for the behaviour-only ablation (with --behavior-only).
Both checkouts are fresh `git init` repos with tags av-base (and av-tests in regen), so graders
compare `git diff av-base HEAD` against the reference without any access to the real history.
"""
import datetime
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
PROMPTS = os.path.join(os.path.dirname(HERE), "prompts")
sys.path.insert(0, HERE)
from render import render  # noqa: E402

TEST_RE = re.compile(
    r"(^|/)(tests?|__tests__|e2e[^/]*|specs?|testing)/"
    r"|(^|/)test_[^/]+\.py$|_test\.(py|go|rs|rb|exs?)$"
    r"|\.(test|spec)\.[cm]?[jt]sx?$|_spec\.rb$|Tests?\.(java|kt|cs|swift)$"
)
TEST_TOOL_RE = re.compile(
    r"\b(vitest|jest|pytest|cargo (test|clippy|check)|playwright|go test|mvn|gradle|"
    r"(bun|npm|pnpm|yarn) (run )?(test|check|lint)|tox|nox|ruff|mypy|tsc|svelte-check|make (test|check))"
)
MAX_TRANSCRIPT = 400_000
MAX_DIFF = 300_000
INSTALLERS = [  # (lockfile, binary, command)
    ("bun.lock", "bun", ["bun", "install", "--frozen-lockfile"]),
    ("bun.lockb", "bun", ["bun", "install", "--frozen-lockfile"]),
    ("pnpm-lock.yaml", "pnpm", ["pnpm", "install", "--frozen-lockfile"]),
    ("yarn.lock", "yarn", ["yarn", "install", "--frozen-lockfile"]),
    ("package-lock.json", "npm", ["npm", "ci"]),
    ("uv.lock", "uv", ["uv", "sync", "--frozen"]),
]
# Toolchains a change's test files need (by path), so a missing one is reported before the run, not as a
# silently dropped grading tier. (pattern, label, check) — check returns None if usable, else why not.
def _which(*names):
    return None if any(shutil.which(n) for n in names) else f"no {' or '.join(names)} on PATH"


def _java():
    return None if shutil.which("java") or os.environ.get("JAVA_HOME") else "no JDK (java not on PATH, JAVA_HOME unset)"


def _android_device():
    if not shutil.which("adb"):
        return "no adb on PATH (instrumented tests need a device or emulator)"
    try:
        state = subprocess.run(["adb", "get-state"], capture_output=True, text=True, timeout=10).stdout.strip()
    except (subprocess.TimeoutExpired, OSError):
        state = ""
    return None if state == "device" else "no Android device or emulator connected"


TOOLCHAINS = [
    (re.compile(r"(^|/)androidTest/"), "Android device", _android_device),
    (re.compile(r"\.(kt|kts|java|scala|groovy)$"), "JDK", _java),
    (re.compile(r"\.rs$"), "Rust", lambda: _which("cargo")),
    (re.compile(r"\.go$"), "Go", lambda: _which("go")),
    (re.compile(r"\.rb$"), "Ruby", lambda: _which("ruby")),
    (re.compile(r"\.(cs|fs)$"), ".NET", lambda: _which("dotnet")),
    (re.compile(r"\.swift$"), "Swift", lambda: _which("swift")),
    (re.compile(r"\.exs?$"), "Elixir", lambda: _which("mix")),
    (re.compile(r"\.([cm]?[jt]sx?|svelte|vue)$"), "JavaScript runtime", lambda: _which("node", "bun")),
]


def preflight(test_files):
    """Warn about test files whose toolchain is missing; say so loudly if none of them can run."""
    needs = {}
    for f in test_files:
        for rx, label, check in TOOLCHAINS:
            if rx.search(f):
                needs.setdefault(label, (check, []))[1].append(f)
    missing = {label: (why, files) for label, (check, files) in needs.items() if (why := check())}
    warnings = [f"{len(files)} test file(s) need {label}: {why} (e.g. {files[0]})" for label, (why, files) in missing.items()]
    blocked = {f for _, files in missing.values() for f in files}
    if test_files and blocked >= set(test_files):
        warnings.append("none of this change's test files can run here, so the test tier (3 of the 6 points) will "
                        "almost certainly be ungraded and the score will come from verification conditions and alignment only")
    return warnings


AV_GIT = ["-c", "user.name=aftervibe", "-c", "user.email=aftervibe@localhost", "-c", "commit.gpgsign=false"]


def git(repo, *args, text=True):
    return subprocess.run(["git", "-C", repo, *args], check=True, capture_output=True, text=text).stdout


def trunc(s, n):
    s = s if isinstance(s, str) else json.dumps(s, ensure_ascii=False)
    return s if len(s) <= n else s[:n] + f" …[+{len(s) - n} chars]"


def cap_middle(s, n):
    if len(s) <= n:
        return s
    head = n // 4
    return s[:head] + f"\n\n…[{len(s) - n} chars of the middle elided]…\n\n" + s[-(n - head):]


def condense(paths, since):
    """Readable transcript: user turns, assistant text, tool calls (edits elided), truncated tool results."""
    out, observed, seen = [], [], set()
    keep_long = set()
    for path in paths:
        out.append(f"\n##### TRANSCRIPT {os.path.basename(path)}\n")
        with open(path, errors="replace") as f:
            for raw in f:
                try:
                    o = json.loads(raw)
                except json.JSONDecodeError:
                    continue
                ts = o.get("timestamp") or ""
                if since and ts and ts <= since:
                    continue
                t = o.get("type")
                if t == "queue-operation" and o.get("operation") == "enqueue" and o.get("content"):
                    if o["content"] not in seen:
                        seen.add(o["content"])
                        out.append(f"[USER]\n{o['content']}\n")
                    continue
                m = o.get("message")
                if not isinstance(m, dict):
                    continue
                content = m.get("content")
                if t == "user":
                    if isinstance(content, str):
                        if content not in seen and not content.startswith("<"):
                            seen.add(content)
                            out.append(f"[USER]\n{content}\n")
                        continue
                    for b in content or []:
                        if b.get("type") == "tool_result":
                            body = b.get("content")
                            if not isinstance(body, str):
                                body = "\n".join(x.get("text", "") for x in body or [] if isinstance(x, dict))
                            limit = 6000 if b.get("tool_use_id") in keep_long else 700
                            out.append(f"[TOOL RESULT]\n{trunc(body, limit)}\n")
                        elif b.get("type") == "text" and not b["text"].startswith("<"):
                            out.append(f"[USER]\n{b['text']}\n")
                elif t == "assistant":
                    for b in content or []:
                        if b.get("type") == "text":
                            out.append(f"[ASSISTANT]\n{b['text']}\n")
                        elif b.get("type") == "tool_use":
                            inp = b.get("input") or {}
                            cmd = inp.get("command") if isinstance(inp, dict) else None
                            if isinstance(cmd, str):
                                if re.search(r"\b(gh (issue|pr) view|cat [^|;]*\.md)\b", cmd):
                                    keep_long.add(b.get("id"))  # issue/PR/spec text is intent evidence
                                if "<<" not in cmd and len(cmd) < 400 and TEST_TOOL_RE.search(cmd):
                                    observed.append(cmd)
                            if b.get("name") in ("Edit", "Write", "MultiEdit", "NotebookEdit"):
                                inp = {"file_path": inp.get("file_path"), "…": "(body elided; see diff)"}
                            out.append(f"[TOOL CALL {b.get('name')}] {trunc(inp, 600)}\n")
    return cap_middle("\n".join(out), MAX_TRANSCRIPT), list(dict.fromkeys(observed))


def materialize(repo, rev, dest, paths=None):
    """Extract rev's tree (optionally only `paths`) into dest without any git history."""
    os.makedirs(dest, exist_ok=True)
    archive = subprocess.run(["git", "-C", repo, "archive", rev, *(paths or [])],
                             check=True, capture_output=True).stdout
    subprocess.run(["tar", "-x", "-C", dest], input=archive, check=True)


def commit_all(d, msg, tag):
    git(d, *AV_GIT, "add", "-A")
    git(d, *AV_GIT, "commit", "-q", "--allow-empty", "-m", msg)
    git(d, "tag", tag)


def make_regen_checkout(repo, base, head, dest, tests_added, tests_deleted):
    """Base tree plus the reference change's test files, as a fresh repo tagged av-base / av-tests."""
    materialize(repo, base, dest)
    git(dest, "init", "-q")
    commit_all(dest, "base", "av-base")
    if tests_added:
        materialize(repo, head, dest, tests_added)
    for p in tests_deleted:
        fp = os.path.join(dest, p)
        if os.path.exists(fp):
            os.remove(fp)
    commit_all(dest, "test files from the reference change", "av-tests")


def install_deps(d):
    for lock, binary, cmd in INSTALLERS:
        if os.path.exists(os.path.join(d, lock)) and shutil.which(binary):
            r = subprocess.run(cmd, cwd=d, capture_output=True, text=True, timeout=900)
            return f"{' '.join(cmd)} -> exit {r.returncode}"
    return "no lockfile-based installer applied"


def main():
    argv = [a for a in sys.argv[1:] if a != "--behavior-only"]
    behavior_only = "--behavior-only" in sys.argv[1:]
    plan_path, idx = argv[0], int(argv[1])
    unit = json.load(open(plan_path))["units"][idx]
    repo, base, head = unit["repo"], unit["base"], unit["head"]
    if not base:
        sys.exit("unit starts at a root commit; nothing to regenerate from")
    name = os.path.basename(repo.rstrip("/"))
    stamp = datetime.datetime.now(datetime.timezone.utc).strftime("%Y%m%dT%H%M%SZ")
    state = os.environ.get("XDG_STATE_HOME") or os.path.expanduser("~/.local/state")
    cache = os.environ.get("XDG_CACHE_HOME") or os.path.expanduser("~/.cache")
    run_dir = os.path.join(state, "aftervibe", name, f"{head[:7]}-{stamp}")
    os.makedirs(os.path.join(run_dir, "prompts"))

    transcript, observed = condense(unit["transcripts"], unit.get("since"))
    changed = git(repo, "diff", "--name-status", "--no-renames", base, head).splitlines()
    tests_added, tests_deleted, prod = [], [], []
    for line in changed:
        status, path = line.split("\t", 1)
        if TEST_RE.search(path):
            (tests_deleted if status == "D" else tests_added).append(path)
        else:
            prod.append(path)
    warnings = preflight(tests_added)
    diff = git(repo, "diff", base, head)
    messages = [git(repo, "show", "-s", "--format=%s%n%n%b", c).strip() for c in unit["commits"]]
    metadata = {"repository": name, "base": base, "head": head, "commit_messages": messages,
                "test_files": tests_added + tests_deleted, "production_files": prod}
    files = {
        "transcript.txt": transcript,
        "diff.patch": cap_middle(diff, MAX_DIFF),
        "metadata.json": json.dumps(metadata, indent=2),
        "observed_test_commands.txt": "\n".join(observed) or "(none observed)",
        "commit_messages.md": "\n\n---\n\n".join(messages),
    }
    for fname, body in files.items():
        with open(os.path.join(run_dir, fname), "w") as f:
            f.write(body)
    for tpl in ("A1_spec.md", "A3_vcs.md", "A4_tests.md"):
        with open(os.path.join(run_dir, "prompts", tpl), "w") as f:
            f.write(render(os.path.join(PROMPTS, tpl), run_dir))

    work = tempfile.mkdtemp(prefix=f"aftervibe-{name}-")
    gt, regen = os.path.join(work, "gt"), os.path.join(work, "regen")
    materialize(repo, base, gt)
    git(gt, "init", "-q")
    commit_all(gt, "base", "av-base")
    for entry in os.listdir(gt):  # replace tree with head, keep .git
        if entry != ".git":
            p = os.path.join(gt, entry)
            shutil.rmtree(p) if os.path.isdir(p) and not os.path.islink(p) else os.remove(p)
    materialize(repo, head, gt)
    commit_all(gt, "reference change C", "av-head")

    regen_dirs = {"regen": regen}
    if behavior_only:
        regen_dirs["regen_behavior"] = os.path.join(work, "regen-behavior")
    for d in regen_dirs.values():
        make_regen_checkout(repo, base, head, d, tests_added, tests_deleted)

    installs = {name: install_deps(d) for name, d in {"gt": gt, **regen_dirs}.items()}
    cargo_target = os.path.join(cache, "aftervibe", name, "cargo-target")
    os.makedirs(cargo_target, exist_ok=True)
    result = {
        "run_dir": run_dir, "gt_dir": gt, "regen_dir": regen, "work_dir": work,
        "behavior_only": behavior_only, "regen_behavior_dir": regen_dirs.get("regen_behavior"),
        "cargo_target_dir": cargo_target,
        "summary": {"repo": repo, "base": base[:10], "head": head[:10], "commits": len(unit["commits"]),
                    "transcript_chars": len(transcript), "diff_chars": len(diff),
                    "test_files": len(tests_added) + len(tests_deleted), "installs": installs},
        "warnings": warnings,
    }
    with open(os.path.join(run_dir, "run.json"), "w") as f:
        json.dump({**result, "unit": unit}, f, indent=2)
    json.dump(result, sys.stdout, indent=2)
    print()


if __name__ == "__main__":
    main()
