Rewrite the specification below as a short "What you'll see" section written purely from the perspective of a person using the software.

First decide: does the change alter anything a person using the running software can see or do? Automated tests, test harnesses, CI, build tooling, developer docs and internal refactors do not count, and neither do developers running them. If the answer is no (for example, the spec says the app itself is unchanged), report that there is no user-visible change, give no list, and stop here.

Rules:
- Describe only what a user can observe or do: what appears, where, when it changes, what happens in edge cases, what stays the same.
- No implementation vocabulary: no code, identifiers, file paths, components, frameworks, rendering mechanisms, data structures, tests, fixtures, CI, screenshots/evidence, or review process. Translate technical conditions into what the user experiences (e.g. "non-finite dimensions" -> "images with no fixed size").
- Keep every user-observable requirement, including edge cases and "unchanged" guarantees; drop anything a user could never notice.
- Keep exact user-visible text (labels, messages, value formats) verbatim.
- Plain bullet list, second person ("you"), one behaviour per bullet, most important first. No preamble, no headings.

=== SPECIFICATION ===
{spec}
=== END SPECIFICATION ===
