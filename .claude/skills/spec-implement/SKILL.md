---
description: Implement the next task from a spec's tasks.md test-first, verify it, tick it, and stop
argument-hint: <spec number or folder> [task id, e.g. T5]
disable-model-invocation: true
---
We are going to implement ONE task from a spec's `tasks.md`, following the implementation
steps in the `sdd` skill.

Arguments: $ARGUMENTS

The first argument is the spec (number or folder in `specs/`); the optional second one is
a task id. If the spec is missing, ask me which one and stop. If the folder has no
`tasks.md`, tell me and stop.

Read the spec, the plan, the tasks, whichever of these exist (the project's principles or
constitution such as `docs/constitution.md`, `AGENTS.md`, `CLAUDE.md`, `MEMORY.md`), and
the code the task touches.

Pick the task:
- If I gave a task id, use it. Otherwise, use the first unticked task.
- Tasks are in dependency order: if a task above it isn't ticked, tell me and stop.
- If every task is ticked, tell me and stop.
Tell me which task you picked before changing anything.

Do the task:
- Do only what the task says, following the plan's decisions and the project's rules. No
  extra features, refactors or "while I'm here" changes.
- If the task needs something the spec or plan doesn't cover, contradicts them, or needs a
  decision that is mine to make, stop and ask before going on. Don't improvise.
- If the project's rules say something needs approval first (new files, dependencies, data
  format changes) and the approved plan doesn't already list it, ask first.
- Tests first: write them and run them, and show me they fail (red). Then write the code
  and run the tests until they pass (green).

Verify it:
- Run the task's "Done when" check and the common check in `tasks.md`, if there is one.
- If something fails, fix it within this task's scope and run the checks again. If it
  still fails, don't tick the task: tell me what fails and stop.

Update `tasks.md`: tick the task, add the `Done <date>: <what the check showed>` line
under it, and update the Status line.

Don't commit or push. Leave the changes uncommitted.

Finish with a short report: the task done, the files changed, the red and green test
results, and any decision I should review. Then stop and wait: don't start the next task
until I run the command again or tell you to continue.
