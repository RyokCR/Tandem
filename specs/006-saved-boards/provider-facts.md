# Provider facts: SQLite-backed Durable Objects on the Workers Free plan

Checked against Cloudflare's official documentation on 2026-12-22. Each answer gives a short quote, the page, and that page's "Last updated" date. "Not documented" means none of the pages below says it. In those cases nothing is inferred, though related quotes are given where they help.

## Sources

| Short name | Page | Last updated |
|---|---|---|
| DO limits | https://developers.cloudflare.com/durable-objects/platform/limits/ | Dec 22, 2026 |
| DO pricing | https://developers.cloudflare.com/durable-objects/platform/pricing/ | Dec 11, 2026 |
| SQLite storage API | https://developers.cloudflare.com/durable-objects/api/sqlite-storage-api/ | Dec 22, 2026 |
| Alarms | https://developers.cloudflare.com/durable-objects/api/alarms/ | Dec 22, 2026 |
| Lifecycle | https://developers.cloudflare.com/durable-objects/concepts/durable-object-lifecycle/ | Dec 22, 2026 |
| WebSockets | https://developers.cloudflare.com/durable-objects/best-practices/websockets/ | Dec 22, 2026 |
| Access storage | https://developers.cloudflare.com/durable-objects/best-practices/access-durable-objects-storage/ | Nov 18, 2026 |
| Rules of DOs | https://developers.cloudflare.com/durable-objects/best-practices/rules-of-durable-objects/ | Nov 28, 2026 |
| DO spending limits | https://developers.cloudflare.com/durable-objects/platform/spend-management/ | Nov 13, 2026 |
| Workers limits | https://developers.cloudflare.com/workers/platform/limits/ | Dec 22, 2026 |
| Wrangler Workers commands | https://developers.cloudflare.com/workers/wrangler/commands/workers/ | Nov 30, 2026 |
| Workers secrets | https://developers.cloudflare.com/workers/configuration/secrets/ | Dec 22, 2026 |

Free plan quotas from DO pricing, for reference: 100,000 requests a day, 13,000 GB-s of duration a day, 5 million rows read a day, 100,000 rows written a day and 5 GB stored in total. Daily limits reset at 00:00 UTC.

---

## 1. Does `setAlarm` count as a row written? Does an alarm run count as a request?

**Yes to both.**

- `setAlarm`: "Each setAlarm() is billed as a single row written." DO pricing (Dec 11, 2026), SQLite storage backend footnote 3.
- Alarm run: the Requests row "Includes HTTP requests, RPC sessions, WebSocket messages, and alarm invocations". DO pricing (Dec 11, 2026), Compute billing.

## 2. When the daily writes, daily reads or total storage run out, what fails? Do deletes count as rows written?

**Which operations fail: not documented** for the Free plan's daily limits. The docs give only a general statement:

- "If you exceed any one of the free tier limits, further operations on your Durable Objects may fail with an error." DO pricing (Dec 11, 2026).

It does not say which of `getAlarm`, `setAlarm`, reads, writes or deletes fail.

**Update, checked 2026-12-24:** the page changed on Dec 23, 2026, after this file was checked. It now adds that, over the daily limit for rows read or rows written, SQLite-backed objects in the account "cannot start until the limits reset", and that requests that need to start one fail even if they don't access storage. Which operations fail in an object already running is still not documented. See `provider-probe-results.md`, X-1.

Related, but not the same limit:

- **One object's storage is full** (the per-object limit, not the 5 GB account total): writes fail and reads and deletes still work. "Read operations (such as SELECT queries, get(), and list() calls) will continue to work, and DELETE operations will also succeed". DO limits (Dec 22, 2026), FAQ "What happens when a Durable Object exceeds its storage limit?". Alarms are not mentioned.
- **Paid-plan spending limit** (does not apply to the Free plan): it lists "New alarms through setAlarm() | Rejected" and "SQL queries | Reads and writes are rejected". DO spending limits (Nov 13, 2026). It is listed here only because it is the one page with an operation-by-operation table. The docs do not say the Free plan behaves the same way.

**Deletes count as rows written: yes.** "Deletes are counted as rows written." DO pricing (Dec 11, 2026), SQLite storage backend footnote 4.

## 3. Does a write over a limit throw a catchable error, or is the object reset?

- **Daily Free-plan limits: not documented.** The docs say only "may fail with an error" (see question 2). They do not say whether the error is thrown to the code or whether the object is reset. Since Dec 23, 2026 they also say that an object not in memory can't start (question 2, update); for one already running, this answer stands.
- **Per-object storage limit: a catchable exception.** Writes "will fail with the following error: database or disk is full: SQLITE_FULL". The page also says "To handle this error in your Durable Object, catch the exception thrown by the storage API". DO limits (Dec 22, 2026), FAQ.
- Related: a write that fails to flush resets the object. "If the write fails, the system will reset the Object, discard all outgoing messages, and respond to any clients with errors instead." SQLite storage API (Dec 22, 2026), `put()`/`delete()` option `allowUnconfirmed`. The docs do not link this to quota limits.

## 4. Key-value API on SQLite storage: one row per value put or deleted? Do indexes, hidden tables or large values add rows?

- **Hidden table: documented.** "KV API methods like get(), put(), delete(), or list() store data in a hidden SQLite table __cf_kv." SQLite storage API (Dec 22, 2026), footnote 2.
- **Billed as rows: documented.** Key-value methods "are billed as rows read and rows written". DO pricing (Dec 11, 2026), SQLite storage backend footnote 2.
- **Exactly one row per value put or deleted: not documented.** The docs never give a per-call row count for the KV API on SQLite. (The pricing sentence about multi-key calls being "billed the same as if they were a normal, individual request for each key" sits under the key-value *backend*'s request units, not the SQLite rows table.)
- **Indexes: documented for SQL, not for `__cf_kv`.** "When writing data, every row update of an index counts as an additional row." SQLite storage API (Dec 22, 2026). Whether `__cf_kv` has an index that adds rows: not documented.
- **Large values adding rows: not documented** for SQLite. The 4 KB "request unit" rule applies only to the key-value backend.
- **Metadata:** "All writes to a SQLite-backed Durable Object stores nominal amounts of metadata in internal tables". DO pricing (Dec 11, 2026), FAQ. It counts toward storage. Whether it counts as rows written: not documented.

## 5. Does `transactionSync` undo key-value writes when it throws? Is `setAlarm` part of the transaction?

- **Rollback on throw: yes.** "If callback() throws an exception, the transaction will be rolled back." SQLite storage API (Dec 22, 2026), `transactionSync`.
- **Which operations are included:** "Only synchronous storage operations can be part of the transaction." Same page. The synchronous KV API (`ctx.storage.kv.get/put/delete/list`) is synchronous; the asynchronous `ctx.storage.put/delete` are not. The page does not say in so many words that `ctx.storage.kv` writes are rolled back, but they meet the stated condition.
- **`setAlarm`: not documented.** Nothing says whether `setAlarm` inside `transactionSync` is rolled back. `setAlarm` is listed as returning a `Promise`, so it is not a synchronous operation in the sense above. The docs draw no conclusion from that.
- For comparison, about `transaction()` (the async one): "When using the SQLite-backed storage engine, the txn object is obsolete. Any storage operations performed directly on the ctx.storage object, including SQL queries using ctx.storage.sql.exec(), will be considered part of the transaction." Same page.

## 6. Maximum key and value sizes

- **Key and value together: 8 MB.** "Key and value combined cannot exceed 8 MB" (given for both key size and value size). DO limits (Dec 22, 2026), SQLite-backed general limits.
- Related SQL limits on the same page: "Maximum string, BLOB or table row size | 8 MB", "Maximum SQL statement length | 100 KB", "Maximum bound parameters per query | 100".
- Multi-key async calls: "Supports up to 128 keys at a time" (`get`, `delete`) and "up to 128 key-value pairs at a time" (`put`). SQLite storage API (Dec 22, 2026).
- (The 2 KiB key / 128 KiB value limits apply only to the key-value backend.)

## 7. Are outgoing WebSocket messages held until an earlier write is durable? What happens if it never is?

- **Held: yes, for outgoing network messages in general.** "By default, the system will pause outgoing network messages from the Durable Object until all previous writes have been confirmed flushed to disk." SQLite storage API (Dec 22, 2026), `allowUnconfirmed` option.
- **If the write fails:** "the system will reset the Object, discard all outgoing messages, and respond to any clients with errors instead." Same place.
- **WebSocket messages by name: not documented.** Both pages say "outgoing network messages". Rules of DOs (Nov 28, 2026) gives examples: "Output gates hold outgoing network messages (responses, fetch requests) until pending storage writes complete." WebSocket sends are not named.

## 8. If an alarm handler fails, how often and for how long is it retried? Is the alarm then lost?

- **How often:** "Retries are performed using exponential backoff starting at a 2 second delay from the first failure with up to 6 retries allowed." Alarms (Dec 22, 2026), Background.
- **For how long:** the total retry window is **not documented** beyond that sentence (no backoff factor or cap).
- **Lost afterwards: yes, until `setAlarm` is called again.** If retries run out, "causing the alarm to not be re-run in the future until the next time you call setAlarm". Alarms (Dec 22, 2026), "Catching exceptions in alarm handlers". The page advises catching exceptions and scheduling a new alarm.
- Also: "This only applies to the most recent setAlarm() call. Retries will be performed if the method fails with an uncaught exception." Same page.

## 9. Do rows written in a rolled-back transaction count toward the daily limit?

**Not documented.** No page covers billing or quota for rolled-back writes. (`cursor.rowsWritten` is described as "The final value is used for SQL billing". SQLite storage API (Dec 22, 2026). Nothing addresses rollbacks.)

## 10. Do `setTimeout`/`setInterval` keep running while standard (non-hibernating) WebSockets are open?

**Not stated directly.** Related facts:

- Timers and standard WebSockets both prevent hibernation. Hibernation needs "No setTimeout/setInterval scheduled callbacks are set" and "No WebSocket standard API is used." Lifecycle (Dec 22, 2026).
- Pending timers prevent eviction, each for up to 15 minutes. The list includes "pending setTimeout() and setInterval() timers", and "Each operation prevents eviction until it completes or for up to 15 minutes from when it starts". Lifecycle (Dec 22, 2026).
- A non-hibernatable idle object is evicted "after 70-140 seconds of inactivity (no incoming requests or events)". Lifecycle (Dec 22, 2026).
- An open standard WebSocket keeps the object billed: "Calling accept() on a WebSocket in an Object will incur duration charges for the entire time the WebSocket is connected." DO pricing (Dec 11, 2026), footnote 4. Also: "Durable Objects remain active while a request, RPC call, response stream, WebSocket, or pending I/O is in flight." DO limits / Workers limits (Dec 22, 2026), wall-time table.
- The Lifecycle page's eviction list names "outbound WebSockets", not accepted (inbound) ones.

No page states plainly that timers keep firing as long as an accepted standard WebSocket is open.

## 11. Storage after all keys are deleted, or after only being read. Is `deleteAll` needed, does it remove the alarm, and does freed space count at once?

- **Only read, never written:** the object leaves no storage. "If you never write to a Durable Object's storage at all (including setting alarms), then storage remains empty, and so the Durable Object will no longer exist once it shuts down." Access storage (Nov 18, 2026).
- **All keys deleted one by one:** some storage remains, so `deleteAll` is needed. "It is not sufficient to simply delete the specific data that you wrote, such as deleting a key or dropping a table, as some metadata may remain. The only way to remove all storage is to call deleteAll()." Access storage (Nov 18, 2026). Also: the metadata "remains in the Durable Object until you call deleteAll()". DO pricing (Dec 11, 2026), FAQ. How many bytes are left: not documented (an empty SQLite database is "approximately 12 KB", same FAQ).
- **`deleteAll` and the alarm:** "For Workers with a compatibility date of 2026-02-24 or later, deleteAll() also deletes any active alarm. For earlier compatibility dates, deleteAll() does not delete alarms. Use deleteAlarm() separately, or enable the delete_all_deletes_alarm compatibility flag." SQLite storage API (Dec 22, 2026). *This project's `wrangler.jsonc` has `compatibility_date: "2026-06-01"`, so `deleteAll()` also deletes the alarm.*
- `deleteAll` on SQLite is atomic: "deleteAll() operations are atomic (all or nothing)." Same page.
- **Freed space counted at once: not documented.** The nearest statement is "Durable Objects will be billed for stored data until the data is removed. Once the data is removed, the object will be cleaned up automatically by the system." DO pricing (Dec 11, 2026), footnote 5. It gives no timing.

## 12. CPU time per request, WebSocket message or alarm in a Durable Object on the Free plan

**Not documented separately for the Free plan, and the pages disagree.**

- DO limits gives one figure with no plan split: "CPU per request | 30 seconds (default) / configurable to 5 minutes of active CPU time". Its FAQ says "the maximum CPU time per Durable Objects invocation (HTTP request, WebSocket message, or Alarm) is set to 30 seconds". DO limits (Dec 22, 2026).
- Footnote 4 on the same page: "Each incoming HTTP request or WebSocket message resets the remaining available CPU time to 30 seconds."
- The same FAQ also says Durable Objects "have the same per invocation CPU limits as any Workers do". Workers limits gives "CPU time per HTTP request | 10 ms | 5 min (default: 30 seconds)" (Free | Paid). Workers limits (Dec 22, 2026).
- Raising CPU time is a Paid feature: "On Workers Paid, you can raise the CPU time limit". Workers limits (Dec 22, 2026).

The docs do not say whether a Durable Object on the Free plan gets 30 s or 10 ms per invocation.

## 13. Does `wrangler deploy --secrets-file` set secrets in the same deploy, and do secrets survive later deploys?

- **Same deploy: yes.** "You can upload secrets at the same time as your Worker code using the --secrets-file flag on wrangler deploy or wrangler versions upload." Workers secrets (Dec 22, 2026). The flag is described as a "Path to a file containing secrets to upload alongside the deployment. Accepts JSON or .env format". Wrangler Workers commands (Nov 30, 2026).
- **Survive later deploys: yes.** "Secrets are never deleted by a deployment whether this flag is true or false" (about `--keep-vars`). Also "Existing secrets not included in the file are preserved from the previous version." Wrangler Workers commands (Nov 30, 2026).
- Limits: "You can upload up to 100 secrets per bulk request for a single version." Workers secrets (Dec 22, 2026). "Variables per Worker (secrets + text) | 64 | 128" (Free | Paid). Workers limits (Dec 22, 2026).

## 14. Is there a per-object storage limit on the Free plan, besides the 5 GB total?

**The docs disagree.**

- The FAQ gives a Free-plan figure: "When a SQLite-backed Durable Object reaches its maximum storage limit (10 GB on Workers Paid, or 1 GB on the Free plan)". DO limits (Dec 22, 2026).
- The limits table on the same page gives "Storage per Durable Object | 10 GB" with no plan split. Its footnote only adds "Accounts on the Workers Free plan are limited to 5 GB total Durable Objects storage."
