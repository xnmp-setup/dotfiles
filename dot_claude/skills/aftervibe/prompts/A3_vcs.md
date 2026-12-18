Extract structured verification clues from the source coding-agent evidence bundle.

A verification clue is a unique, checkable YES/NO question about behavior, scope, user corrections, or acceptance criteria that generated code C' should satisfy. Existing graders still inspect the final code diff, so each clue must remain concise and independently answerable.

Return JSON with `verification_clue_records`. Each record must include:
- `clue_id`: stable raw id such as "raw_0001".
- `clue`: the verification clue string, phrased as a YES/NO question.
- `provenance`: one or more evidence objects.
- `unsupported_by`: include "final_unified_diff" when the final diff does not directly support the clue.
- `extraction_stage`: use "raw_extraction".
- `pre_dedup_clue_ids`: include the record's raw id.
- `abstraction_level`: one of "user_goal", "behavioral_contract", "api_surface", or "implementation_detail". Classify how specific the clue is. Prefer "user_goal" or "behavioral_contract". Only use "implementation_detail" when the user explicitly requested that exact detail.

Allowed provenance `source_type` values:
- conversation
- metadata
- final_unified_diff
- test_commands
- unknown

Rules:
- Return only clues grounded in the evidence bundle.
- Prefer 5-15 concise clues when available.
- Deduplicate duplicate or near-duplicate clues.
- Phrase each clue as a YES/NO question a reviewer can answer from the code diff.
- Do not include vague clues such as "Does the code work correctly?".
- Prefer outcome-level product or API contract clues over implementation mechanics.
- Include implementation details only when the conversation makes them acceptance criteria.
- Avoid clues about imports, private attributes, helper function names, file layout, or build graph changes unless the conversation makes that exact detail part of the requested contract.
- Apply the counterfactual test: a good clue should be answerable YES for any correct implementation of the user's request, not only the specific implementation in this diff. If a clue would be answerable YES only with the exact same variable names, file layout, or internal API calls, it is too specific — rewrite it as a behavioral or contract-level question.
- Set `not_supported_by_final_diff` whenever no `final_unified_diff` provenance directly supports the clue.

Better clue style:
- Good: "Can personal and project coding-agent memory be routed to the memory service independently behind separate rollout gates?"
- Good: "Does project memory remain project-scoped when routed through the memory service, while personal/session memory remains viewer-scoped?"
- Good: "Do memory-service read failures fall back to directory listing before surfacing a not-found error?"
- Too implementation-specific: "Does AgentMemoryExtension import MemoryClientFactory in a TYPE_CHECKING block?"
- Too implementation-specific: "Is a private `_memory_storage` attribute initialized to None?"
- Too test-specific: "Are two tests named `test_storage_rename_personal_delegates_to_memory` added?"

Exclusions — do NOT include clues about:
- Intermediate agent actions, tool calls, or debugging steps (e.g. "the agent searched for X", "validation was run").
- External system state not part of the diff (e.g. feature-flag or config-service metadata, spreadsheet contents, dashboard outputs, database state, API responses).
- Test execution outcomes (e.g. "all tests should pass", "code should pass linting", "N tests pass"). Test running is handled by a separate grader.
- Test existence or test coverage (e.g. "a test should be added", "tests should be updated"). Test verification is handled by a separate grader.
- Analysis outputs, numeric results, or data artifacts produced during the conversation that are not part of the code change.

Focus exclusively on what the code diff should contain: behavioral changes, structural modifications, API usage patterns, removed/added logic, and correctness invariants.

Conversation context:
```
{conversation_context}
```

Metadata JSON:
```json
{metadata_json}
```

Final unified diff:
```diff
{unified_diff}
```
