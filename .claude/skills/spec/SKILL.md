---
description: Draft the specification for a new feature through a short Q&A (spec only, no code)
argument-hint: <initial idea for the feature>
disable-model-invocation: true
---
DO NOT write code at any point. We are going to draft the specification for a new feature
of this project, following the `sdd` skill.

Initial idea: $ARGUMENTS

If the initial idea is empty, ask me for it and stop.

Before asking anything, read whichever of these exist: the project's principles or
constitution (for example `docs/constitution.md`), agent instructions (`AGENTS.md`,
`CLAUDE.md`), `MEMORY.md`, the `README`, and the existing specs in `specs/`. Don't ask about
anything they already answer.

Your task:

1. Ask me questions ONE AT A TIME to remove ambiguities: edge cases, error behavior, and
   what is out of scope for this version. Wait for my answer before the next question.
   Ask 5 questions at most.

2. Based on my answers, create `specs/NNN-<slug>/spec.md` (folder naming from the `sdd`
   skill). Tell me the folder name before writing. Use the skill's spec template with
   `Status: draft`, and write every FR in EARS form, verifiable. Anything still unclear
   goes under "Open questions" marked [NEEDS CLARIFICATION].

3. Focus on WHAT and WHY. Do not include the stack, the architecture or file names;
   those go in the plan.

Don't create or change any other file.
