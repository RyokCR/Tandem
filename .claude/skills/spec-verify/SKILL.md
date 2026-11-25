---
description: Review a spec's implementation against its spec, plan and tasks; list issues (no fixes)
argument-hint: <spec number or folder, e.g. 001 or 001-heat-map>
disable-model-invocation: true
---
Review the implementation of a spec as a highly professional QA engineer and code
reviewer, following the validation step in the `sdd` skill. Don't create or change any file, including `tasks.md`. Running the project's
tests and checks is allowed.

Spec: $ARGUMENTS

Find the spec folder in `specs/` that matches the argument. If the argument is empty, ask
me which spec and stop. If there is no matching folder or it has no `spec.md`, tell me and
stop.

Read the spec, and the `plan.md` and `tasks.md` in the same folder if they exist;
whichever of these exist (the project's principles or constitution such as
`docs/constitution.md`, `AGENTS.md`, `CLAUDE.md`, `MEMORY.md`); and the code the feature
touches (the files in the plan, plus the uncommitted changes if this is a git repository).

Run the tests and checks the project's rules describe, where you can run them. Tell me
what you ran and what each one showed. If a check needs something you can't do here,
say so instead of assuming it passes.

Report:

1. FR coverage: a table with every FR in the spec, its status (met / partly met / not
   met), and the evidence (file:line of the code and of the test that checks it).
2. Bugs: code that doesn't do what the spec's acceptance criteria say, or breaks on
   valid input.
3. Uncovered edge cases: edge cases from the spec that the code doesn't handle or no test
   checks.
4. Deviations from the plan: files, functions or decisions that differ from the plan and
   aren't explained.
5. Conflicts with the project's principles or rules.
6. Out of scope: code or behavior the spec and plan didn't ask for.
7. Tasks: any ticked task whose check ("Done when", or "Verify" in older tasks files)
   doesn't actually pass now.

Do not propose fixes yet; only identify issues.

Format: after the FR table, a numbered list under each heading, numbered continuously
across headings so I can refer to any issue by its number. Tag each issue [blocker],
[major] or [minor], cite file:line, and say in one or two sentences why it's a problem. If
a heading has no issues, write "None found." Don't pad the list with nitpicks. End with
one line: ready to close, or not, and why.
