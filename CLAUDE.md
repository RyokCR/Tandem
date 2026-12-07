@AGENTS.md

## Claude Code specifics

The guidance above is shared with OpenCode; edit `AGENTS.md` for project rules. This file only adds what is specific to Claude Code.

- Start an orchestrated SDD session with `claude --agent coordinator`.
- `.claude/agents/` holds the coordinator, planner, implementer and reviewer; `.claude/skills/` holds the `sdd` methodology and the `/spec*` phase skills.
- OpenCode's copies of the agents and commands live in `.opencode/`; the `.opencode/commands/` files read the same `.claude/skills/` procedures.
