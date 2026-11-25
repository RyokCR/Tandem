---
description: Break an approved spec and plan into small, verifiable tasks (tasks only, no code)
argument-hint: <spec number or folder, e.g. 001 or 001-heat-map>
disable-model-invocation: true
---
DO NOT write or change code at any point. We are going to break an approved spec and plan
into tasks, following the `sdd` skill.

Spec: $ARGUMENTS

Find the spec folder in `specs/` that matches the argument. If the argument is empty, ask
me which spec and stop. If there is no matching folder, or it has no `spec.md` or no
`plan.md`, tell me and stop.

Read the spec, the plan, whichever of these exist (the project's principles or
constitution such as `docs/constitution.md`, `AGENTS.md`, `CLAUDE.md`, `MEMORY.md`), and
the `tasks.md` of earlier specs.

Before writing:
- If the spec or the plan isn't marked as approved, ask me whether they are approved.
  Continue only if I say yes.
- If either one still has [NEEDS CLARIFICATION] items, list them and stop. Tasks must not
  be built on open questions.
- Work out the tasks following the plan's order of work. If there are more than 10,
  don't write the file: propose how to split the spec and stop.

Then create `tasks.md` in the same folder, using the tasks template and rules in the
`sdd` skill.

Don't create or change any file other than `tasks.md`.
