# Tandem constitution

The principles every spec, plan and task is checked against. A plan's "Principles check" cites them by number (P1, P2, …). If a plan needs to break one, it says so and the user decides; the exception, or a change to this file, goes in the decision log in `MEMORY.md`.

## Product

- **P1. Demo in 30 seconds.** Anyone with a link can open a board in a browser and draw, with no install. Nothing in v1 may require an account.
- **P2. Your own drawing never waits for the network.** A user's strokes appear on their screen as they draw, whatever the connection is doing.
- **P3. Everyone ends up seeing the same board.** All clients that have received the same changes show the same board, whatever order the changes arrived in.
- **P4. No lost work.** A stroke a user finished drawing is never lost: not to a dropped connection, a reload, or another user's concurrent edit. Only a deliberate action, such as erasing, removes a stroke.
- **P5. Measurable quality.** Speed and capacity targets ("near real time", "smooth", "many strokes") appear in specs only with a number and a way to measure it.

## Engineering

- **P6. Simple first.** The smallest design that meets the spec. No dependency for what a few lines do, no abstraction with only one implementation, nothing built "for later".
- **P7. One definition of the data and the protocol.** The board model and the messages between client and server are defined in one place, shared by both sides, never duplicated by hand.
- **P8. Logic apart from I/O.** Merging, ordering and geometry are pure functions: inputs in, result out, with time and randomness passed in as parameters. Network, storage and UI code stay thin around them.
- **P9. Tested before done.** Every piece of logic has tests, written first (see the `sdd` skill). Merge and sync logic also has a test that applies the same changes in different orders and checks every client ends in the same state (P3).
- **P10. Untrusted input.** The server checks every message it receives (size, shape, room, rate) and rejects anything invalid. It never trusts a client to behave.
- **P11. No secrets in the repo.** Keys, tokens and passwords live in environment variables or the host's secret store. The repo holds only examples (`.env.example`).
- **P12. Free to run.** The whole deployment runs on free tiers at $0 a month, with no paid add-ons, and can be maintained by one person. Prefer free tiers that stop serving at their limits over ones that start billing.

## Platforms

- **P13. Web and Android first.** iOS comes later through cloud CI, since development happens on Windows. Code specific to one platform needs a reason in the plan.
- **P14. Basic accessibility.** Controls work with a keyboard on web, have labels for screen readers, and meet WCAG AA contrast. The canvas itself is exempt.
