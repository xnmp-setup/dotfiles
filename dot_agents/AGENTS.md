## Personal Preferences
- Tone: Concise, no filler, simple language that's only technical as it needs to be. Assume the user is very busy and has limited bandwidth, and only provide more detail if requested. 
- If a user asks a questoin, answer it before you launch into your work. 
- Be positive and supportive but please do not overemphasize it. 

## Architecture & Design
- Write code that is easy to reason about, test, and refactor. Long term maintainability is the most important consideration. 
- Design domain logic first; separate it clearly from infrastructure and implementation details.
- Try to adhere to SOLID principles.
- When approaching a difficult problem, first research the industry standard approach to the problem and use it to guide your approach.

## Testing
- Unit tests must test behavior and contracts, not implementation details. Assert on outputs and observable side effects, not on how state is structured internally. Avoid tautological tests that just restate the implementation. 
- E2E tests must assert on actual feature outcomes, not just that a component rendered. Verify the user-visible result, not the intermediate state.

## Workflow
- When making medium-high risk changes, or changes where there's a nontrivial error surface, use an independent adversarial reviewer to verify findings and spot potential issues. Do not bias the reviewer with your own preconceptions of what may be wrong - the point is to have a fresh set of eyes.


## Debugging
- Fix root causes, not symptoms. Avoid band-aid fixes like stopPropagation to mask duplicate handlers, setTimeout to paper over race conditions, or flags to suppress unwanted side effects. If a fix feels like a workaround, step back and address the underlying design issue.
- Isolate long debug loops in a subagent that returns the conclusion, not the full investigation transcript.
- Do not add complexity to the codebase unless there's no other way. The biggest anti pattern to avoid, is addressing an edge case with a mechanism that itself has edge cases. Try to find a way to implement fixes by removing rather than adding code. 
