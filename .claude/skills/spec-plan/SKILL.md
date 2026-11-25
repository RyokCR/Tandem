---
description: Write the technical plan for an approved spec (plan only, no code)
argument-hint: <spec number or folder, e.g. 001 or 001-heat-map>
disable-model-invocation: true
---
DO NOT write or change code at any point. We are going to write the technical plan for a
spec, following the `sdd` skill.

Spec: $ARGUMENTS

Find the spec folder in `specs/` that matches the argument. If the argument is empty, use
the highest-numbered spec folder that has no `plan.md` yet. Tell me which spec you picked.
If there is no matching spec, tell me and stop.

Before planning, read: the spec, whichever of these exist (the project's principles or
constitution such as `docs/constitution.md`, `AGENTS.md`, `CLAUDE.md`, `MEMORY.md`, the
`README`), the plans of earlier specs, and the code the feature will touch.

If the spec isn't marked as approved, ask me whether it is. Continue only if I say yes.

If the spec still has [NEEDS CLARIFICATION] items, ask me about them first, ONE AT A TIME.
Then ask me, also one at a time, about any technical decision that is mine to make and
that the docs don't settle. Ask 3 questions at most in total. Don't change the spec; list
any gap you find in it under "Open questions" in the plan.

Then create `plan.md` in the same folder as the spec, with every section of the plan
structure in the `sdd` skill and `Status: draft`. Every FR in the spec must appear in the
FR coverage table.

Don't create or change any file other than `plan.md`.
