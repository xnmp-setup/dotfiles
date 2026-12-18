Given the following conversation and diff, create a specification that another coding agent can use to reimplement the change.

## Part 1: Specification
Write three short prose sections (no code, identifiers, paths, or line numbers unless essential and undiscoverable):
- **Intent and Rationale**: what the code changes in the conversation and diff achieve
- **Essential Design Decisions**: the key behaviors/criteria that must be preserved (separate essential decisions from incidental implementation choices).
- **Undiscoverable Facts**: external names, thresholds, contracts, and domain gotchas an implementer cannot infer from the codebase. This includes any exact file paths, filenames, or symbol names the user explicitly requested in the conversation — preserve those verbatim, since they are a required part of the contract.

## Part 2: Requirements
List the behavioral conditions a reviewer would check, each phrased as a declarative statement. Focus on behavior, not code structure. Avoid over-specificity that would match only one implementation.

Focus on OUTCOMES, not IMPLEMENTATION. Avoid:
- File names, function names, or variable names — UNLESS the user explicitly specified that exact name or path in the conversation, in which case it is a hard requirement: keep it verbatim and add a requirement stating that the named artifact exists and behaves as asked
- Implementation details or code snippets
- Line numbers or specific code locations
- Mentioning changes explicitly

The spec should allow someone to verify correctness WITHOUT reading the actual code.

## CRITICAL: Test File Handling
Do NOT include instructions to add, modify, or write tests, and do NOT add verification conditions about test coverage or tests passing. Test changes are already present in the working directory; focus only on the non-test production code.

Conversation context:
```
{conversation_context}
```

Unified Diff:
```
{unified_diff}
```
