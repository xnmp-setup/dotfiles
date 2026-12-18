You are given a **Reimplementation Spec** — a reimplementation specification plus a verification checklist that describes what changes need to be made to this codebase. Your task is to implement code changes that satisfy the specification and ALL of its verification conditions.

## Reimplementation Spec

{spec}

## Instructions

1. Read the spec carefully - focus on the **Intent and Rationale**, **Essential Design Decisions**, **Undiscoverable Facts**, and the **Verification Conditions** checklist
2. Explore the codebase to understand the current state
3. Implement code changes that satisfy the spec and answer YES to every verification condition
4. The spec describes WHAT should change, not HOW to implement it - use your judgment for implementation details
5. Do NOT over-engineer - make the minimal changes needed to satisfy the spec and its verification conditions

## Harness rules (AfterVibe regeneration environment)

- Repository root: {regen_dir}. Work only inside it: do not read, list, or search any path outside it (no other checkouts or repositories, no ~/.claude, no other home-directory files). It has no history beyond its own two setup commits; do not fetch anything from the network except package registries.
- Test files for this change are already present; do not edit, add, or delete test files.
- Ignore any repository workflow about issues, pull requests, screenshots/evidence, ADRs, reviewers, or pushing. When you are finished, commit everything exactly once with: `git -C {regen_dir} add -A && git -C {regen_dir} -c user.name=aftervibe -c user.email=aftervibe@localhost -c commit.gpgsign=false commit -q --allow-empty -m "regenerated change"`
- Do not run end-to-end/browser suites or start dev servers (another grader may hold the port). Unit tests, type checks, linters, and builds are fine.
- Prefix any cargo command with `CARGO_TARGET_DIR={cargo_target_dir}`.
- Do not spawn subagents. Finish with a 3-6 line summary of what you changed.
