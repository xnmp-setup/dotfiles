"""Render report.md from an AfterVibe run directory, and optionally delete the temporary checkouts.

usage: report.py <run_dir> [--cleanup]
Reads run.json (from prep.py) and results.json (from the workflow); writes report.md; prints a short summary.
--cleanup removes the run's temp checkout dir (only if it is an aftervibe-* dir under the system temp dir).
"""
import json
import os
import shutil
import sys
import tempfile


def fmt(x):
    return "n/a" if x is None else f"{x:.2f}"


def table(rows, header):
    out = ["| " + " | ".join(header) + " |", "|" + "---|" * len(header)]
    out += ["| " + " | ".join(str(c).replace("|", "\\|").replace("\n", " ") for c in r) + " |" for r in rows]
    return "\n".join(out)


def build(run, res):
    unit = run["unit"]
    t = res["tiers"]
    fails_vc = [r for r in res["vc"] if r["result"] == "FAIL"]
    fails_flex = [r for r in res["flex"] if r["result"] == "FAIL"]
    align = res.get("align") or {}
    lines = [
        f"# AfterVibe report — {os.path.basename(unit['repo'])} {unit['base'][:7]}..{unit['head'][:7]}",
        "",
        f"**Regeneration score: {fmt(res['score'])} / 6**  "
        f"(flex {fmt(t['flex'])} ×3 · verification conditions {fmt(t['vc'])} ×2 · ground-truth alignment {fmt(t['align'])} ×1)",
        "",
        f"Commits ({len(unit['commits'])}): " + ", ".join(c[:7] for c in unit["commits"]),
        "",
    ]
    lines += ungraded_note(run, res)
    lines += [
        "A blind agent rebuilt this change from the spec below alone (starting from the base commit plus the change's test files). "
        "A score of 6 means the spec carried everything this rebuild needed. It is one rebuild, so treat each failure below as a lead: "
        "intent that may have lived only in the conversation, or a slip by the rebuilding agent.",
        "",
    ]
    if res.get("no_user_visible_change"):
        lines += ["## What you'll see (user perspective)", "",
                  "No user-visible change: this change only affects tests, tooling, docs or internals.", ""]
    elif (res.get("user_view") or "").strip():
        lines += ["## What you'll see (user perspective)", "", res["user_view"].strip(), ""]
    sec = res.get("sections")
    if sec:
        lines += ["## Review this: intent and required behaviour", "",
                  "What the change is for and what it must do. This is the part to review instead of the diff.", "",
                  sec["intent"], "", sec["requirements"], "",
                  "## Context for the implementer: design decisions and undiscoverable facts", "",
                  "How the original did it and what can't be found in the code. Check that nothing here should "
                  "really be a requirement; the behaviour-only run (if enabled) measures how much the rebuild leaned on it and on the rationale.", ""]
        lines += [sec[k] for k in ("design", "facts") if sec.get(k)] + [""]
    else:
        lines += ["## Spec", "", res["spec"].strip(), ""]
    lines += ["## What the rebuild got wrong", ""]
    if not (fails_vc or fails_flex or align.get("pass") is False):
        lines.append("Nothing: every validated check passed.")
    if align.get("pass") is False:
        lines += [f"**Ground-truth alignment: Fail ({align.get('confidence')})**", "", align.get("critical_differences", ""), ""]
    if fails_flex:
        lines += ["**Failed test commands**", "", table([(r["command"], r["evidence"]) for r in fails_flex], ["command", "evidence"]), ""]
    if fails_vc:
        lines += ["**Failed verification conditions**", "", table([(r["clue"], r["evidence"]) for r in fails_vc], ["condition", "evidence"]), ""]
    lines += ["## All grader results", ""]
    if res["flex"]:
        lines += [table([(r["command"], r["result"], r.get("evidence", "")) for r in res["flex"]], ["test command", "result", "evidence"]), ""]
    if res["vc"]:
        lines += [table([(r["clue"], r["result"], r.get("evidence", "")) for r in res["vc"]], ["verification condition", "result", "evidence"]), ""]
    if align:
        lines += [f"Ground-truth alignment: {'Pass' if align.get('pass') else 'Fail'} ({align.get('confidence')}). "
                  f"{align.get('critical_differences', '')}", ""]
    lines += behavior_section(res)
    d = res.get("dropped") or {}
    if d.get("clues") or d.get("commands"):
        lines += ["## Oracles dropped during validation", "",
                  "These failed (or were skipped) on the original change itself, so they were not used to grade the rebuild.", ""]
        lines += [f"- condition: {r['clue']} — {r['result']}: {r.get('evidence', '')}" for r in d.get("clues", [])]
        lines += [f"- command: `{r['command']}` — {r['result']}: {r.get('evidence', '')}" for r in d.get("commands", [])]
        lines.append("")
    lines += ["## Run files", "", f"- run dir: {run['run_dir']}", f"- transcript slice since: {unit.get('since') or 'session start'}",
              "- transcripts: " + ", ".join(os.path.basename(p) for p in unit["transcripts"])]
    return "\n".join(lines) + "\n"


TIER_LABELS = {"flex": "tests (×3)", "vc": "verification conditions (×2)", "align": "ground-truth alignment (×1)"}


def ungraded_note(run, res):
    """Say up front which tiers were not graded and why, since the score is renormalised over the rest."""
    missing = [k for k, v in res["tiers"].items() if v is None]
    warnings = run.get("summary", {}).get("warnings") or []
    if not (missing or warnings):
        return []
    out = []
    if missing:
        out.append(f"**Not graded: {', '.join(TIER_LABELS[k] for k in missing)}.** The score is out of the remaining tiers only.")
        env = [r for r in (res.get("dropped") or {}).get("commands", []) if r.get("environmental")]
        if "flex" in missing and env:
            out.append(f"Test commands could not run here: {env[0].get('evidence', '')[:300]}")
    out += [f"- setup warning: {w}" for w in warnings]
    return out + [""]


def behavior_section(res):
    b = res.get("behavior_only")
    if not b:
        return []
    if b.get("error"):
        return ["## Behaviour-only ablation", "", f"Not run: {b['error']}", ""]
    t = b["tiers"]
    delta = None if b["score"] is None or res["score"] is None else res["score"] - b["score"]
    out = ["## Behaviour-only ablation", "",
           f"Rebuilt from the user-perspective list alone: **{fmt(b['score'])} / 6** "
           f"(flex {fmt(t['flex'])} · vc {fmt(t['vc'])} · align {fmt(t['align'])}); "
           f"the rest of the spec (rationale, design decisions, undiscoverable facts) was worth **{fmt(delta)}** points.", "",
           "A large drop means the change depends on knowledge a user couldn't state; the failures below show which. "
           "Each is either a missing user-visible behaviour (add it to the list) or a genuine engineering constraint "
           "(keep it in the implementer context).", ""]
    fails = [("test", r["command"], r["evidence"]) for r in b["flex"] if r["result"] == "FAIL"]
    fails += [("condition", r["clue"], r["evidence"]) for r in b["vc"] if r["result"] == "FAIL"]
    if (b.get("align") or {}).get("pass") is False:
        fails.append(("alignment", "ground-truth alignment failed", b["align"].get("critical_differences", "")))
    if fails:
        out += [table(fails, ["kind", "check", "evidence"]), ""]
    return out


def cleanup(work_dir):
    tmp = os.path.realpath(tempfile.gettempdir())
    real = os.path.realpath(work_dir)
    if os.path.basename(real).startswith("aftervibe-") and real.startswith(tmp + os.sep):
        shutil.rmtree(real, ignore_errors=True)
        return f"removed {real}"
    return f"refused to remove {real} (not an aftervibe-* dir under {tmp})"


def main():
    run_dir = sys.argv[1]
    run = json.load(open(os.path.join(run_dir, "run.json")))
    res = json.load(open(os.path.join(run_dir, "results.json")))
    path = os.path.join(run_dir, "report.md")
    with open(path, "w") as f:
        f.write(build(run, res))
    print(f"score {fmt(res['score'])}/6  flex={fmt(res['tiers']['flex'])} vc={fmt(res['tiers']['vc'])} align={fmt(res['tiers']['align'])}")
    b = res.get("behavior_only")
    missing = [k for k, v in res["tiers"].items() if v is None]
    if missing:
        print(f"not graded: {', '.join(missing)} (score renormalised over the rest)")
    if res.get("no_user_visible_change"):
        print("no user-visible change" + ("; behaviour-only ablation skipped" if b else ""))
    elif b and b.get("error"):
        print(f"behaviour-only skipped: {b['error']}")
    elif b:
        print(f"behaviour-only {fmt(b['score'])}/6")
    print(f"report: {path}")
    if "--cleanup" in sys.argv:
        print(cleanup(run["work_dir"]))


if __name__ == "__main__":
    main()
