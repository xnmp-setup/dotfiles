Extract a runnable test manifest from source coding-agent validation evidence.

Rules:
- Return only JSON objects with command and category.
- Commands must be self-contained and runnable from the repository root.
- If a command must run from a subdirectory, include an explicit relative `cd path && ...`.
- Prefer observed test tool calls and shell commands over prose summaries.
- Convert observed `run_test`, `run_tests`, and `run_test_with_coverage` tool args into shell commands.
- Read the conversation chronologically. If older validation commands conflict with later validation commands, keep only the latest final validation commands.
- Exclude tests for files, classes, or commands that the later conversation says were deleted, renamed, replaced, removed, obsolete, or no longer referenced.
- Prefer commands from final "Verification", "Validated", "Done", or summary sections over commands from early exploration or intermediate stack edits.
- Prefer concise smoke coverage over exhaustive historical retries. Keep the strongest 1-3 final commands unless more are explicitly required.
- Do not output raw JSON tool args as commands.
- Include build/lint commands when they were used as correctness checks.
- Use category "regression" for commands from the original validation flow.
- Use category "new" only for additional validation commands clearly requested or proposed.
- Do not invent build targets, file paths, package scripts, or setup commands.
- Do not convert table names, product abbreviations, or package labels into repo paths.
- Do not include dependency installation, server startup, file inspection, or data-query commands.
- If the conversation says tests passed but does not show the command, return no command for that claim.

Test command conversion examples:
- Observed `{"test_file_path":"/path/to/repo/frontend/lib/foo/__tests__/FooTest.js"}` -> `jest frontend/lib/foo/__tests__/FooTest.js`
- Observed `{"test_class":"FooTest"}` -> `test-runner FooTest`
- Observed `{"test_name":"FooTest::testSomething"}` -> `test-runner FooTest::testSomething`
- Observed `{"test_file_path":"/path/to/repo/backend/example/tests/test_foo.py"}` -> `python -m pytest backend/example/tests/test_foo.py`
- Observed `{"file_path":"/path/to/repo/backend/example/tests/test_foo.py"}` -> `python -m pytest backend/example/tests/test_foo.py`
- Observed `{"test_file_path":"/path/to/repo/backend/example/FooTest.cpp"}` -> no command unless a build target or concrete command is also present.
- Observed a build-system test command with an explicit target (e.g. `build-tool test //project/tests:test_manifest_extractor`) -> keep the build-system test command.
- Observed a build-system build command with an explicit target (e.g. `build-tool build //project:run_optimizer`) -> keep the build-system build command.
- Observed `cargo test` without a working directory -> keep it only if the surrounding context makes the repository-root command correct.
- Observed `run_test`/`run_tests` with empty args `{}` -> no command.
- Older observed `{"test_file_path":"/path/to/repo/frontend/lib/foo/__tests__/OldTest.js"}`, but the later conversation says `OldTest.js` was deleted and final verification ran `NewTest` -> omit `OldTest.js` and keep `test-runner NewTest`.

Observed test commands/tool args:
```
{observed_test_commands}
```

Conversation:
```
{conversation_context}
```
