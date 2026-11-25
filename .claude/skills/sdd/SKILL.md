---
name: sdd
description: Spec-Driven Development methodology: phases and approval gates, spec/plan/tasks templates, EARS requirements, one-task-at-a-time test-first implementation. Use whenever creating, clarifying, reviewing or changing a spec, plan or tasks file (specs/NNN-*/), implementing or validating a task from tasks.md, or when a requirement changes.
---
# Spec-Driven Development (SDD)

## Workflow
Constitution → Spec → Clarification → Plan → Tasks → Implementation → Validation → Change

| Phase | Command |
|---|---|
| Spec + Clarification | `/spec <idea>` (asks questions, then writes), `/spec-review <NNN>` |
| Plan | `/spec-plan <NNN>` |
| Tasks | `/spec-tasks <NNN>` |
| Implementation | `/spec-implement <NNN> [Tn]` |
| Validation | `/spec-verify <NNN>` |

- Never move to the next phase without the user's explicit approval.
- The spec is authoritative: if something is not in the spec, it must not be implemented.
  If a decision is missing, stop and ask. Don't improvise.
- A requirements change is made in the spec first, then in the plan and tasks, and only
  then in the code.
- Each spec lives in its own folder: `specs/NNN-<slug>/` with `spec.md`, `plan.md` and
  `tasks.md`. NNN is the next free 3-digit number; `<slug>` is short kebab-case.
- When the user approves the end of a phase, update `MEMORY.md` if the project has one:
  current state, and decisions with their why.
- The project's constitution (for example `docs/constitution.md`) and rules (`AGENTS.md`,
  `CLAUDE.md`) take precedence over this skill.
- Use the style and language of earlier specs, plans and tasks when there are any.

## Spec (`spec.md`)
    # Spec NNN — <Name>
    Status: draft | approved | implemented

    ## Context and objective
    ## Users
    ## User stories
    - US-1. As a <role>, I want <action> so that <benefit>.
    ## Definitions (only if terms could be interpreted in multiple ways)
    ## Functional requirements
    ## Non-functional requirements
    ## Edge cases
    ## Out of scope
    ## Completion criteria
    ## Open questions
    - [NEEDS CLARIFICATION] <question>

- The spec describes the WHAT and the WHY. No tech stack, architecture or file names.
- Write it in the language of the project's existing specs. If there are none, ask.

### EARS requirements
Each FR has acceptance criteria in one of these forms (translate the keywords if the spec
is in another language):
- FR-x: WHEN <event>, THE SYSTEM SHALL <response>.
- FR-x: IF <undesired condition>, THEN THE SYSTEM SHALL <response>.
- FR-x: WHILE <state>, THE SYSTEM SHALL <response>.
- FR-x: WHERE <feature or context>, THE SYSTEM SHALL <response>.
- FR-x: THE SYSTEM SHALL <always-on behavior>.

Each FR must be verifiable: avoid words like "fast", "intense" or "beautiful" unless they
come with a measurable criterion.

## Plan (`plan.md`)
Sections:
- Header: `# Plan NNN — <Name>`, the spec it implements, `Status: draft | approved`.
- Needs approval: anything the project's rules require approval for (new files,
  dependencies, data format changes), so approving the plan approves it.
- Files and responsibilities: table of each file, new or changed (new in bold), what it
  does for this feature, and its FRs.
- Pure functions: signatures with inputs, output and behavior, no bodies. Logic takes its
  inputs and returns a result; the current date/time ("today") is a parameter, never read
  inside, so tests can fix it.
- Algorithm in pseudocode, for anything non-trivial.
- Interface: what appears on screen and where, if there is one.
- Decisions: each one with its justification and the alternatives rejected.
- Testing strategy, using the project's test runner; include the spec's edge cases.
- Principles check against the constitution and project rules; flag any conflict.
- FR coverage: every FR mapped to where it's implemented and tested.
- Order of work: small steps, each leaving the project working.
- Open questions, each marked [NEEDS CLARIFICATION].

Each part says which FR it covers.

## Tasks (`tasks.md`)
    # Tasks NNN — <Name>
    From spec.md and plan.md (approved <date>). Status: not started
    Common check after every task: <the tests/checks the project's rules require>

    - [ ] **T1. <Description>.** FR-x, FR-y
      - Done when: <verifiable check>.

    ## FR coverage
    | FR | Tasks |

- Each task takes no more than 20–30 minutes; split anything bigger.
- Order them by dependency: they are done top to bottom.
- "Done when" is observable (a test passing, a value on screen, a behavior in the
  browser), never "review the code".
- Tests for a piece of logic go in the same task as the logic.
- The last task checks the whole feature against the completion criteria and updates the
  docs the project's rules require.
- Every FR appears in at least one task. Don't add work that isn't in the spec or plan;
  if the plan seems to miss something, list it under "Open questions".
- If there are more than 10 tasks, propose splitting the spec before writing them.

## Implementation
One task at a time:
1. Write the tests first and run them: they must fail (red).
2. Write the code. Run the tests and the common check until they pass (green).
3. Tick the task and add a line under it: `Done <date>: <what the check showed>`. Update
   the Status line.
4. Stop and report. Don't start the next task without the user's go-ahead.

If a step can't have an automated test (pure layout or styling), say so and use the "Done
when" check alone. Never commit or push unless the user asks.

## Validation
Check the code against every FR with evidence (code and test location), run every test,
and list the issues without fixing them. The user decides what gets fixed. When
validation passes and the user approves, set the spec's status to `implemented`.

## Change
A new or changed requirement goes back through the spec (status `draft` again), then the
plan, then new tasks, and only then the code.
