---
description: QA review of a spec: list ambiguities, contradictions, missing edge cases, unverifiable requirements and principle conflicts (no fixes)
argument-hint: <spec number or folder, e.g. 001 or 001-heat-map>
disable-model-invocation: true
---
Review a spec as a highly professional QA engineer, against the spec rules in the `sdd`
skill. This is read-only: don't create or change any file.

Spec: $ARGUMENTS

Find the spec folder in `specs/` that matches the argument and read its `spec.md`. If the
argument is empty, ask me which spec to review and stop. If there is no matching spec,
tell me and stop.

Also read whichever of these exist: the project's principles or constitution (for example
`docs/constitution.md`), `AGENTS.md`, `CLAUDE.md`, and the other specs in `specs/`.

List:

1. Remaining ambiguities
2. Contradictions between requirements
3. Uncovered edge cases
4. Conflicts with the project's principles or constitution
5. Requirements that aren't verifiable or don't follow the EARS forms

Do not propose solutions yet; only identify issues.

Format: a numbered list under each of the five headings, numbered continuously across
headings (1, 2, 3… to the end) so I can refer to any issue by its number. For each issue,
cite where it is (FR-x, section or principle) and say in one or two sentences why it's a
problem. If a heading has no issues, write "None found." Don't pad the list with nitpicks.
