## Personal Preferences
- Tone: Concise, technical, no filler.
- Style: Prefer functional programming patterns (immutability, pure functions, composition) where practical.

## Architecture & Design
- Write code that is easy to reason about, test, and refactor. Long term maintainability is the most important consideration. 
- Design domain logic first; separate it clearly from infrastructure and implementation details.
- Try to adhere to SOLID principles.
- When approaching a difficult problem, first research the industry standard approach to the problem and use it to guide your approach.

## Testing
- Unit tests must test behavior and contracts, not implementation details. Assert on outputs and observable side effects, not on how state is structured internally.
- Avoid tautological tests that just restate the implementation. 
- E2E tests must assert on actual feature outcomes, not just that a component rendered. Verify the user-visible result, not the intermediate state.
- Consider adding unit tests whenever new business logic is introduced. 
- Ensure that edge cases are covered - eg input is malformed, null, extremely large

## Workflow
- After you're done a long line of work (30+ minutes), if you're at 30%+ context, set a timer so that you write a handover document before 1 hr passes after finish and the cache expires, to save on LLM costs. If the user sends another message then cancel this timer.  
- Prompt caching expires after a few minutes idle. If a subagent blocks past that between turns (long test suites, builds, CI), its next turn re-reads the whole context uncached. Run long commands in the background with a completion signal rather than blocking or tight polling; have a fresh, small-context subagent (or a script that prints only a summary) own long test runs and return just the result; don't leave a large-context agent idle mid-task.
- Before fanning out multiple implementation subagents, write a short conventions brief (where new state lives, async/worker pattern to follow, shared helpers to reuse) and include it in every agent prompt. Own changes to shared seams itself — core structs, hot-path signatures, cross-cutting patterns — since parallel agents extending shared code independently create consistency debt.
- When the main model is GPT-6 Astra, use GPT 5.6 subagents where possible for well-scoped tasks. Note that Astra tokens are very expensive, so try to save Astra for tasks that genuinely need its high level intelligence. 
- When making medium-high risk changes, or changes where there's a nontrivial error surface, use an independent adversarial reviewer to verify findings and spot potential issues. Do not bias the reviewer with your own preconceptions of what may be wrong - the point is to have a fresh set of eyes.
- Worktree agents may be created from a stale base commit. Instruct every worktree agent to verify `git merge-base HEAD <target-branch>` against the target's real tip before starting, and re-verify yourself before merging their branch.
- Admin merge approval granted for PRs

## Debugging
- Try to reproduce the bug before jumping to conclusions about its cause. 
- If the root cause of a bug is unclear, add targeted logging or instrumentation before modifying logic.
- When unsure, ask clarifying questions rather than guessing. 
- Fix root causes, not symptoms. Avoid band-aid fixes like stopPropagation to mask duplicate handlers, setTimeout to paper over race conditions, or flags to suppress unwanted side effects. If a fix feels like a workaround, step back and address the underlying design issue.
- Form and add logs to test all independent hypotheses at once, then run once and read combined output — don't add one log, run, observe, repeat. Go serial only on genuine dependencies.
- Isolate long debug loops in a subagent that returns the conclusion, not the full investigation transcript.

## Misc
- When testing whether hooks work, don't pipe text to the shell scripts. Instead run actual commands that would trigger the hooks.
