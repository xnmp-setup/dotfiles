---
name: aftervibe
description: "When the user runs /aftervibe or asks to recover/verify a spec for commits made in a coding session (AfterVibe, arXiv 2607.09900): distill a spec from the session transcript + diff, have a blind agent regenerate the change from the spec alone, and grade the regeneration. No args = commits made in this session since the last /aftervibe; args = commit SHAs or A..B ranges; --behavior-only adds an ablation rebuilding from the user-perspective list alone."
---

# AfterVibe

Implements Paltenghi & Chandra, "AfterVibe: What Remains When the Conversation Ends" (arXiv 2607.09900).
The output is a Markdown report per change: a **"what you'll see"** list (the spec restated purely from the user's
perspective), the recovered spec split into **"review this"** (intent + required
behaviour) and **"context for the implementer"** (design decisions + undiscoverable facts), a **0–6 regeneration
score** (3·flex tests + 2·verification conditions + 1·ground-truth alignment), and **what the blind rebuild got wrong**
— i.e. intent that lived only in the conversation. With `--behavior-only`, a second blind rebuild uses only the user-perspective
list; the score gap shows how much the change leans on knowledge a user couldn't state.

Invoking this skill is the user's opt-in to run the Workflow below (≈7 Sonnet agents, 10–30 min per change, runs the
repo's tests). Skill dir: `~/.claude/skills/aftervibe` (below: `$SK`). Requires python3 and git; `rg`, `gh`, and the repo's
package manager are used when present.

## Steps

0. **Flags.** Strip `--behavior-only` from the arguments if present; pass it to step 2 and as `behavior_only: true` in step 3.

1. **Resolve targets.** From the repo the commits belong to (cwd is fine for the no-arg case):
   ```sh
   python3 -I $SK/scripts/resolve.py [<sha>|<a>..<b> ...] > "$TMPDIR_OR_SCRATCH/aftervibe-plan.json"
   ```
   - No args: this session's transcript (`$CLAUDE_CODE_SESSION_ID`, plus its subagent transcripts); commits are those whose
     subjects appear in this session's `git commit` calls since the previous `/aftervibe` invocation (or session start).
     Linear runs of commits become one unit (diff = parent of first..last).
   - Explicit commits: transcripts are found by searching for the commit subjects (and squash-merge `* subject` bullets),
     in this repo's `~/.claude/projects` dirs first.
   Show the user the units (repo, short range, commit subjects) and any warnings. If there are no units, say so and stop.

2. **Prepare each unit** (one at a time):
   ```sh
   python3 -I $SK/scripts/prep.py <plan.json> <unit_index> [--behavior-only]
   ```
   It writes the run dir (`$XDG_STATE_HOME/aftervibe/<repo>/<head7>-<stamp>/`, kept) and history-free temp checkouts
   (`gt` = original change, `regen` = base + the change's test files, plus `regen-behavior` with the flag), installing
   JS/uv deps when a lockfile is present.
   If a project needs another setup step (e.g. a different package manager), run it in both checkouts before step 3.
   Show any `summary.warnings` (missing toolchains for the change's test files). If one says none of the test files
   can run, ask the user whether to install the toolchain first or continue without the test tier.

3. **Run the workflow** (background; you're notified on completion). Use absolute paths in args:
   `Workflow({scriptPath: "$SK/scripts/aftervibe.workflow.js", args: {skill_dir, run_dir, gt_dir, regen_dir, cargo_target_dir, task_title, behavior_only, regen_behavior_dir}})`
   where `task_title` is the commit subject(s), and `behavior_only`/`regen_behavior_dir` come from prep's output (omit
   them without the flag). Run units sequentially — two runs at once can collide on dev-server ports.

4. **Report.** When it finishes, if `<run_dir>/report.md` is missing, write the workflow's returned object (minus `report`)
   to `<run_dir>/results.json`. Then run `python3 -I $SK/scripts/report.py <run_dir> --cleanup` (renders the report and
   deletes the temp checkouts). Tell the user the score (and the behaviour-only score and gap, if run), the "what the
   rebuild got wrong" items, and the report's absolute path. Don't paste the whole spec unless asked.

## Notes for interpreting results
- Oracles (verification conditions, test commands) are validated on the original change first; ones it fails are dropped
  and listed in the report. Tiers with no surviving oracle are left out and the score renormalised.
- The verification-condition grader only reads code; it misses timing/lifecycle bugs. Trust failing tests and the
  ground-truth verdict over a perfect VC score.
- Tests that live inline in production files (e.g. Rust `#[cfg(test)]`) can't be pre-applied; the flex grader skips them.
- The review/implementer split is by the spec's section headings (the paper's prompt fixes them); if they can't be
  found the report shows the spec whole. If the change has no user-visible effect (tests, tooling, internals), the
  user-perspective section says so and the behaviour-only ablation is skipped.
- One rollout per change: the rebuild is a check on the spec, not the product. Treat the score and failures as leads
  (most rebuild-to-rebuild variance is in the regeneration, e.g. a behaviour-only score of 4.78 then 3.14 on the same
  change); measuring that variance is evaluation of the skill, not part of a run.
