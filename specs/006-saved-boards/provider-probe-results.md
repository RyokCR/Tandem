# Probe 006: results

Brief: `probe.md`. This file holds only the documentation checks (brief, section 9, second item), made before any code is written. The probe has not run. The other parts of section 9 are added after it.

## Documentation checks

Read on 2026-12-25 (UTC), from GitHub's and Cloudflare's official pages only. Nothing is filled in from memory.

- **Confirmed**: the page says it. **Contradicted**: the page says something else. **Not documented**: none of the pages read says it, which does not mean it is false.
- **Dates.** Cloudflare's are each page's own "Last updated". GitHub's pages show none, so theirs is the last change to the page's source in GitHub's public `github/docs` repository; text shared between pages can be newer. Cloudflare's API reference and its current agreement show no date.

### Summary

| Result | Points |
|---|---|
| **Contradicted** | GH-2 (2,000 free minutes), X-1 (what happens at the daily write limit) |
| **Not documented** | GH-5, GH-13, GH-14, GH-17, GH-18; CF-1 to CF-5, CF-9, CF-11, CF-13, CF-14, CF-19, CF-20, CF-22, CF-23 |
| **Confirmed** | All the others, some with a limit noted in the row |

**On the documentation alone, the probe would run under the fallback** (brief, section 5.5): it does not show that the analytics API gives the four figures by hour (CF-19). It does not show that the dashboard does either (CF-1), and for that case section 5.5 says to stop and tell the user before day 1.

### GitHub (section 5.7)

| # | Point | Result | Evidence |
|---|---|---|---|
| GH-1 | A job on a GitHub-hosted runner lasts at most 6 hours | Confirmed | "can run for up to 6 hours of execution time" ([Actions limits](https://docs.github.com/en/actions/reference/limits), 2026-11-12) |
| GH-2 | GitHub Free includes 2,000 Actions minutes a month | **Contradicted** | The allowance is now money, $12 a month on GitHub Free: "expressed as a monetary amount, not a fixed number of minutes" ([GitHub Actions billing](https://docs.github.com/en/billing/concepts/product-billing/github-actions), 2026-10-28). `ubuntu-latest` in a private repository is a 2-core Linux x64 machine ([GitHub-hosted runners](https://docs.github.com/en/actions/reference/runners/github-hosted-runners), 2026-11-16), at $0.006 a minute ([Actions runner pricing](https://docs.github.com/en/billing/reference/actions-runner-pricing), 2026-10-28). $12 therefore buys 2,000 minutes, if nothing else draws on it |
| GH-3 | The allowance is for the whole account, shared by its private repositories | Confirmed | "Usage is charged to the repository owner" ([GitHub Actions billing](https://docs.github.com/en/billing/concepts/product-billing/github-actions), 2026-10-28). Cloud sandboxes and Copilot code review in private repositories draw on it too (same page) |
| GH-4 | A job is rounded up to the minute | Confirmed | "up to the nearest whole minute" ([Actions runner pricing](https://docs.github.com/en/billing/reference/actions-runner-pricing), 2026-10-28) |
| GH-5 | A job is billed for its whole length, waiting included | **Not documented** in those words | Nearest: "based on the total processing time used by each runner type" ([GitHub Actions billing](https://docs.github.com/en/billing/concepts/product-billing/github-actions), 2026-10-28). Nothing says that a job waiting inside a step is free |
| GH-6 | With no payment method, runs stop at the allowance instead of being charged | Confirmed | "usage is blocked once you consume the included compute usage" ([GitHub Actions billing](https://docs.github.com/en/billing/concepts/product-billing/github-actions), 2026-10-28). What happens to a job already running is not documented |
| GH-7 | Scheduled runs may be delayed or dropped, most of all around the full hour | Confirmed | "High load times include the start of every hour." ([Events that trigger workflows](https://docs.github.com/en/actions/reference/workflows-and-actions/events-that-trigger-workflows), 2026-12-16) and "some queued jobs may be dropped" ([Events that trigger workflows](https://docs.github.com/en/actions/reference/workflows-and-actions/events-that-trigger-workflows), 2026-12-16) |
| GH-8 | An artifact's `retention-days` of 30 is allowed | Confirmed | "anywhere between 1 day or 400 days" ([Actions settings for a repository](https://docs.github.com/en/repositories/managing-your-repositorys-settings-and-features/enabling-features-for-your-repository/managing-github-actions-settings-for-a-repository), 2026-12-03), for private repositories. The default is 90, and an artifact can't exceed the repository's own setting |
| GH-9 | Secrets are masked in job logs | Confirmed, with limits | "this redaction is not guaranteed" ([Secrets](https://docs.github.com/en/actions/concepts/security/secrets), 2026-07-24) and "the runner can only redact secrets used within the current job" ([Secrets](https://docs.github.com/en/actions/concepts/security/secrets), 2026-07-24). See "Smaller changes" |
| GH-10 | A workflow gets a repository secret only if it names it | Confirmed | "only read a secret if you explicitly include the secret in a workflow" ([Secrets](https://docs.github.com/en/actions/concepts/security/secrets), 2026-07-24). Repository secrets are read when the run is queued ([Secrets reference](https://docs.github.com/en/actions/reference/security/secrets), 2026-07-16) |
| GH-11 | A workflow can be disabled and enabled by hand in the Actions tab | Confirmed | "You can disable and re-enable a workflow using the GitHub UI" ([Disabling and enabling a workflow](https://docs.github.com/en/actions/how-tos/manage-workflow-runs/disable-and-enable-workflows), 2026-10-20) |
| GH-12 | A disabled workflow is not started by its schedule | Confirmed | "allows you to stop a workflow from being triggered" ([Disabling and enabling a workflow](https://docs.github.com/en/actions/how-tos/manage-workflow-runs/disable-and-enable-workflows), 2026-10-20). The page gives scheduled workflows as an example |
| GH-13 | A later push does not enable it again | **Not documented** | The page describes enabling only as something done by hand, by API or by GitHub CLI ([Disabling and enabling a workflow](https://docs.github.com/en/actions/how-tos/manage-workflow-runs/disable-and-enable-workflows), 2026-10-20) |
| GH-14 | Runs missed while disabled are not made up | **Not documented** | Nothing on [Disabling and enabling a workflow](https://docs.github.com/en/actions/how-tos/manage-workflow-runs/disable-and-enable-workflows), 2026-10-20, or under `schedule` on [Events that trigger workflows](https://docs.github.com/en/actions/reference/workflows-and-actions/events-that-trigger-workflows), 2026-12-16 |
| GH-15 | The job's token with `actions: read` can read whether a workflow is disabled | Confirmed | `GET …/actions/workflows/{workflow_id}` needs "read" and takes an installation token, which `GITHUB_TOKEN` is ([Permissions required for GitHub Apps](https://docs.github.com/en/rest/authentication/permissions-required-for-github-apps), 2026-11-04). It returns a `state`, one of whose values is "disabled_manually" ([REST: workflows](https://docs.github.com/en/rest/actions/workflows), 2026-07-09) |
| GH-16 | It can read a run's steps with their results | Confirmed | `GET …/actions/runs/{run_id}/jobs` needs "read" ([Permissions required for GitHub Apps](https://docs.github.com/en/rest/authentication/permissions-required-for-github-apps), 2026-11-04). Each step has a `name`, `status`, `conclusion` and `started_at` ([REST: workflow jobs](https://docs.github.com/en/rest/actions/workflow-jobs), 2026-07-09) |
| GH-17 | A run uses the variables' values from when it starts | **Not documented** | [Contexts reference](https://docs.github.com/en/actions/reference/workflows-and-actions/contexts), 2026-12-16 describes the `vars` context but not when values are read. Only secrets have a stated time (GH-10) |
| GH-18 | A running job's log can be read live | **Not documented** | "You can see whether a workflow run is in progress or complete" ([Using workflow run logs](https://docs.github.com/en/actions/how-tos/monitor-workflows/use-workflow-run-logs), 2026-07-16). Nothing says that the log of a running step shows as it is written |
| GH-19 | A concurrency group keeps one waiting run, and a newer one cancels it | Confirmed, as the default | "any existing pending job or workflow run in the same group is canceled" ([Control the concurrency of workflows and jobs](https://docs.github.com/en/actions/how-tos/write-workflows/choose-when-workflows-run/control-workflow-concurrency), 2026-03-13). The option `queue: max` changes this, so the workflows must not set it |
| GH-20 | With `actions: read`, the token can list other workflows' runs, whether they have ended, and when their steps started | Confirmed | `GET …/actions/workflows/{workflow_id}/runs` needs "read" ([Permissions required for GitHub Apps](https://docs.github.com/en/rest/authentication/permissions-required-for-github-apps), 2026-11-04) and returns each run's `status` ([REST: workflow runs](https://docs.github.com/en/rest/actions/workflow-runs), 2026-07-09). For steps, see GH-16; `started_at` can be empty, so the guard must handle that |
| GH-21 | For the record: GitHub Free has no environments in private repositories | Confirmed | "GitHub Free plans can only configure environments for public repositories" ([Managing environments](https://docs.github.com/en/actions/how-tos/deploy/configure-and-manage-deployments/manage-environments), 2026-12-10) |

### Cloudflare: section 5.7

| # | Point | Result | Evidence |
|---|---|---|---|
| CF-1 | The dashboard shows Durable Objects rows written, rows read, requests and duration by hour | **Not documented** | The page names the steps "View account-level Durable Objects usage." ([DO metrics and analytics](https://developers.cloudflare.com/durable-objects/observability/metrics-and-analytics/), 2026-10-08) and "Metrics", but neither these four figures nor any hourly view |
| CF-2 | How far back it does so | **Not documented** | "You can optionally select a time window to query." ([DO metrics and analytics](https://developers.cloudflare.com/durable-objects/observability/metrics-and-analytics/), 2026-10-08) No maximum is given. The 32 days on [Workers metrics](https://developers.cloudflare.com/workers/observability/metrics-and-analytics/), 2026-12-17 are for a Worker's own metrics |
| CF-3 | In which time zone | **Not documented** | Nothing on [DO metrics and analytics](https://developers.cloudflare.com/durable-objects/observability/metrics-and-analytics/), 2026-10-08 or [Workers metrics](https://developers.cloudflare.com/workers/observability/metrics-and-analytics/), 2026-12-17 |
| CF-4 | Calls to the analytics API do not count as requests to the Worker | **Not documented** | Nearest: billed requests are "Inbound requests to your Worker." ([Workers pricing](https://developers.cloudflare.com/workers/platform/pricing/), 2026-12-21) |
| CF-5 | `wrangler tail` does not count as requests to the Worker | **Not documented** | As CF-4. [Real-time logs](https://developers.cloudflare.com/workers/observability/logs/real-time-logs/), 2026-11-30 says nothing about billing |
| CF-6 | `observability` keeps day 2's night until day 3, and day 1's logs until they are read | Confirmed, for 7 days | "Seven days of retention" ([Observability pricing](https://developers.cloudflare.com/observability/pricing/), 2026-12-14) on Free, up to 0.5 GB a day. After the daily amount, new logs are dropped until 00:00 UTC |
| CF-7 | The Workers logs show F12's CPU time per call | Confirmed | "CPU time the invocation used, in milliseconds." ([Workers Logs](https://developers.cloudflare.com/workers/observability/logs/workers-logs/), 2026-12-22) The field is `$workers.cpuTimeMs`, rounded down to whole milliseconds |
| CF-8 | Wrangler uses the file's `account_id` before a stored login | Confirmed | The file's `account_id` or the environment variable comes first; "Otherwise, the account selected for the profile during login." ([Wrangler profiles](https://developers.cloudflare.com/workers/wrangler/profiles/), 2026-08-12) Also: "Wrangler does not fall back to another account." ([Wrangler profiles](https://developers.cloudflare.com/workers/wrangler/profiles/), 2026-08-12) |
| CF-9 | Wrangler uses the file's `account_id` before the environment | **Not documented** | [Wrangler profiles](https://developers.cloudflare.com/workers/wrangler/profiles/), 2026-08-12 puts both in the same step, with no order between them. Outside the documentation, a change merged into Cloudflare's own Wrangler repository on 2026-11-27 says the file's value wins (https://github.com/cloudflare/workers-sdk/pull/17205) |
| CF-10 | A token can have an end date | Confirmed | "Dates selected are defined as 00:00 UTC of that day." ([Restrict tokens](https://developers.cloudflare.com/fundamentals/api/how-to/restrict-tokens/), 2026-04-20) So a token stops at the **start** of its end date. The choices offered are 7, 30 or 90 days, 1 year, or Custom ([Create API token](https://developers.cloudflare.com/fundamentals/api/get-started/create-token/), 2026-12-18) |
| CF-11 | A token can be revoked at once | **Not documented** as immediate | Deleting it is documented: "Destroy a token." ([API: Delete Token](https://developers.cloudflare.com/api/resources/user/subresources/tokens/methods/delete/), no date shown) No page read says how soon it stops working |

### Cloudflare: section 5.4 (the account check)

| # | Point | Result | Evidence |
|---|---|---|---|
| CF-12 | Wrangler takes `CLOUDFLARE_API_TOKEN` and `CLOUDFLARE_ACCOUNT_ID` from the environment | Confirmed | "Wrangler supports the following environment variables" ([Wrangler environment variables](https://developers.cloudflare.com/workers/wrangler/system-environment-variables/), 2026-11-12): both are listed. The token wins over any stored login ([Wrangler profiles](https://developers.cloudflare.com/workers/wrangler/profiles/), 2026-08-12) |
| CF-13 | The account list (`GET /accounts`, or `wrangler whoami`) shows exactly the accounts the token reaches | **Not documented** for a restricted token | "List all accounts you have ownership or verified access to." ([API: List Accounts](https://developers.cloudflare.com/api/resources/accounts/methods/list/), no date shown) It does not say whether a token limited to one account lists only that one |
| CF-14 | Whether the read-only token needs one more permission for it | **Not documented** for the list | [API: List Accounts](https://developers.cloudflare.com/api/resources/accounts/methods/list/), no date shown names no permission. The call for one account, `GET /accounts/{account_id}`, accepts `Account Settings Read` or `Workers Tail Read`, among others ([API: Account Details](https://developers.cloudflare.com/api/resources/accounts/methods/get/), no date shown) |
| CF-15 | The deploy token can list the account's Workers | Confirmed | `GET /accounts/{account_id}/workers/workers` accepts `Workers Scripts Write` or `Workers Tail Read` ([API: List Workers](https://developers.cloudflare.com/api/resources/workers/subresources/beta/subresources/workers/methods/list/), no date shown). The older `…/workers/scripts` list is marked deprecated |
| CF-16 | The read-only token can tail | Confirmed | `Workers Tail Read` is an accepted permission for starting a tail ([API: Start Worker Tail](https://developers.cloudflare.com/api/resources/workers/subresources/scripts/subresources/tail/methods/create/), no date shown) |

CF-15 also means that **the read-only token can list the account's Workers**, so the "no other Worker" check could run in every workflow, not only in `deploy` and `delete`.

### Cloudflare: section 5.5 (the figures)

| # | Point | Result | Evidence |
|---|---|---|---|
| CF-17 | The API has datasets for Durable Objects | Confirmed | `durableObjectsInvocationsAdaptiveGroups`, `durableObjectsPeriodicGroups`, `durableObjectsStorageGroups` and `durableObjectsSubrequestsAdaptiveGroups` ([DO metrics and analytics](https://developers.cloudflare.com/durable-objects/observability/metrics-and-analytics/), 2026-10-08) |
| CF-18 | The permission the token needs | Confirmed: `Account Analytics Read` | "select Account in the first drop-down list" ([Analytics API token](https://developers.cloudflare.com/analytics/graphql-api/getting-started/authentication/api-token-auth/), 2026-04-23), then "Account Analytics", then "Read" |
| CF-19 | The API gives rows written, rows read, requests and duration **by hour** | **Not documented** | [DO metrics and analytics](https://developers.cloudflare.com/durable-objects/observability/metrics-and-analytics/), 2026-10-08 shows `requests` (no hour) but names no field for rows written, rows read or duration. For the fields it says "Use GraphQL Introspection to get information on the fields" ([DO metrics and analytics](https://developers.cloudflare.com/durable-objects/observability/metrics-and-analytics/), 2026-10-08), which takes a token and an account |
| CF-20 | The field names | **Not documented** for rows and duration | As CF-19 |
| CF-21 | The dashboard and the API are separate sources | See the note below | "charts are queried from Cloudflare's GraphQL Analytics API" ([DO metrics and analytics](https://developers.cloudflare.com/durable-objects/observability/metrics-and-analytics/), 2026-10-08) |
| CF-22 | How far back the API reaches (2 days, up to 8) | **Not documented** for these datasets | Each has its own limit, readable with a token: "how far back in time a query can read" ([GraphQL settings node](https://developers.cloudflare.com/analytics/graphql-api/features/discovery/settings/), 2026-11-23). The 31 days on [GraphQL API limits](https://developers.cloudflare.com/analytics/graphql-api/limits/), 2026-11-23 are for "adaptive" datasets only |
| CF-23 | How late an hour's figures appear | **Not documented** for Durable Objects | Nearest, for Workers: "a slight delay in aggregation and metrics delivery" ([Workers metrics](https://developers.cloudflare.com/workers/observability/metrics-and-analytics/), 2026-12-17) |

**CF-21.** The dashboard's charts read the same API. Section 8 weighs the two hour by hour as if they were independent. Agreement between them shows that the figure was read correctly, not that Cloudflare counted correctly.

### Beyond the listed points: what the documentation now says about the limit itself

| # | Point | Result | Evidence |
|---|---|---|---|
| X-1 | Section 1: Cloudflare's documentation does not say what happens at the daily limits | **Contradicted in part** | At the daily limit on rows read or written, objects "cannot start until the limits reset" ([DO pricing](https://developers.cloudflare.com/durable-objects/platform/pricing/), 2026-12-23). Requests that need to start one fail, "even if they do not access storage" ([DO pricing](https://developers.cloudflare.com/durable-objects/platform/pricing/), 2026-12-23) |
| X-2 | Not in the brief: starting `wrangler tail`, or opening the dashboard's live logs, can restart running objects | New | "Enabling wrangler tail or Cloudflare dashboard logs requires a software update." ([DO known issues](https://developers.cloudflare.com/durable-objects/platform/known-issues/), 2026-10-30) The same paragraph says that a software update may replace an object |
| X-3 | Not in the brief: a tail shows what a WebSocket handler logs only once the socket closes | New | "hidden until the WebSocket client closes the connection" ([Real-time logs](https://developers.cloudflare.com/workers/observability/logs/real-time-logs/), 2026-11-30) |

X-1 was added on 2026-12-23 (https://github.com/cloudflare/cloudflare-docs/pull/36733), the day after `provider-facts.md` was checked, so sections 2 and 3 of that file are out of date. What happens to an object that is **already running** is still not documented, so the probe's main question stands.

### Token permissions (section 4)

Names as Cloudflare's token page shows them. The API and the template list say "Write" where the page says "Edit" ([API token permissions](https://developers.cloudflare.com/fundamentals/api/reference/permissions/), 2026-12-18).

**Read-only token**, three permissions, all under Account:

| Permission | For |
|---|---|
| **Account Analytics Read** | The analytics API (CF-18) |
| **Workers Tail Read** | `wrangler tail` (CF-16); it also lists the account's Workers (CF-15) |
| **Account Settings Read** | The account check. Cloudflare's own deploy template includes it; that the account list needs it is not documented (CF-14) |

**Deploy token**: the template is still called "Edit Cloudflare Workers". It grants ([API token templates](https://developers.cloudflare.com/fundamentals/api/reference/template/), 2026-04-20):

| Scope | Permissions |
|---|---|
| Account | **Workers Scripts Edit**, **Workers KV Storage Edit**, **Workers R2 Storage Edit**, **Workers Tail Read**, **Account Settings Read** |
| Zone | **Workers Routes Edit** |
| User | **User Details Read**, **Memberships Read** ("User Memberships Read" in the template list) |

The probe uses no KV, R2 or routes, so those three could be removed when the token is created. Which permissions `wrangler deploy` and `wrangler delete` need at the least is not documented on the pages read.

### A second free account for testing (section 4, step 1)

**Result: allowed by the documentation; two clauses of the agreement are for the user to read.** This is a reading of the pages, not legal advice.

- **More than one free account is a documented feature**: "You can create up to five additional Free accounts." ([Create account](https://developers.cloudflare.com/fundamentals/account/create-account/), 2026-09-17) The page describes it for an existing user, who must be at least seven days old and a Super Administrator. It says nothing against a separate sign-up with another email, which is what step 2 plans, nor does it mention it.
- **The agreement has no clause against holding several accounts** ([Self-Serve Subscription Agreement](https://www.cloudflare.com/terms/), no date shown). Two of its restrictions (2.2.1) touch the probe:
  - (c) forbids use that "is intended to circumvent Service-specific usage limits, quotas" ([Self-Serve Subscription Agreement](https://www.cloudflare.com/terms/), no date shown). The probe reaches a limit to see what happens and gains no capacity for Tandem, but the clause has no exception for tests.
  - (e) forbids scripts that "produce multiple accounts, generate automated searches, requests or queries" ([Self-Serve Subscription Agreement](https://www.cloudflare.com/terms/), no date shown). The user creates the account by hand, but the driver does send automated requests, to the probe's own Worker. Read literally, the clause could cover any load test.
- **Benchmark tests are expressly permitted** (2.2.2). Whoever publishes the results must also make available "all information necessary to replicate such benchmark tests" ([Self-Serve Subscription Agreement](https://www.cloudflare.com/terms/), no date shown). This matters if this file is ever public while `tandem-probe` stays private.
- **A new version applies from 2027-01-15** ([the same agreement from 2027-01-15](https://www.cloudflare.com/terms-update/), effective 2027-01-15). These clauses read the same in it.

If the user wants certainty about (c) and (e), only Cloudflare can give it.

## What the contradicted and undocumented points change in the brief

### To decide before the code is written

**1. X-1: objects can't start once the day's writes are used up.** As written, day 2 depends on objects starting after that moment. If the documentation is right:

| Part of the brief | What would happen | Possible change |
|---|---|---|
| `burn-check` (section 7, "LIMIT in detail", point 3) | It has no open socket, so it leaves memory 70 to 140 s after its set-up ([DO lifecycle](https://developers.cloudflare.com/durable-objects/concepts/durable-object-lifecycle/), 2026-12-22). Its put then fails because it can't start, probably with another error than `burn`'s. "Used up" needs the same error from both, so the burn would go on for its hour and **day 2 would be abandoned** | Keep a socket with an `echo` open to it, as for the `v-` objects |
| `v-new` (LIMIT) | It is first opened after the limit, so its socket can't open: "not settled" (section 8, line 1). Any "not settled" goes back to the user (section 10), so **route A could never come out** | Take it out of the ten verdicts, and record it as the check of X-1 |
| REPEAT, 21:00 | Its objects have left memory and can't start. Either REPEAT counts as skipped, or every verdict differs from LIMIT's and becomes "not settled" | Repeat on sockets kept open since LIMIT, or drop REPEAT |
| NIGHT, the 23:00 alarms (`a1`, `a3`) | They probably don't run, since their objects must start. The documentation doesn't mention alarms here | Keep it; expect no run, and record when they do run |
| Section 1 | Its statement that the documentation doesn't say is out of date | Correct it |

It also reaches beyond the brief, to the plan and the spec. Once the day's writes (or reads) are used up, **a room that is not already in memory can't be opened until 00:00 UTC**, on route A or B. The daily limit on reads, one of the four accepted as unknown (spec Q32), is now partly documented.

**2. CF-1, CF-19, CF-20: no hourly figures in the documentation, from either source.** Under section 5.5 this is the fallback with no hourly view on the dashboard: whoever runs the probe stops and the user decides whether to go on. F4 (and with it A6), F9 and F16 depend on it. The documentation points to a way to find out: once the account and the read-only token exist, one introspection query lists the real fields, and the settings node gives how far back they reach. If the user accepts that as the check, it replaces the documentation for CF-19, CF-20 and CF-22, and can be done before the driver is written.

### To correct in the brief

| Point | Change |
|---|---|
| GH-2 (minutes are now dollars) | Sections 4 (step 4), 5.7 and 7 (Budget) should count in dollars, as GitHub's usage page may. At $0.006 a minute: the probe, about $6.00 (1,000 minutes), or $7.20 with one abandoned day 2; needed before day 1, **$8.40 left of $12** (1,400 minutes, so no more than $3.60 used); before a moved day 2, $2.10 (350 minutes). Copilot code review and cloud sandboxes also use it up |
| CF-13, CF-14 (the account list) | Give the read-only token `Account Settings Read`. The check already stops unless exactly one account is listed, so if the list behaves otherwise the run stops safely. The first `deploy` run shows it for the deploy token; the read-only token should have a trial run before day 1 |
| CF-2, CF-3 (the dashboard's reach and time zone) | Nothing new: section 4, step 7 already has the user look after the deploy. That look is now the only source |
| CF-22, CF-23 (how far back, how late) | Nothing new if the settings node shows at least 8 days. The lateness stays unknown until day 1, which C5's decision already allows for |

### No change needed, or a small precaution

| Point | Why |
|---|---|
| GH-5 (waiting is billed) | The budget already assumes it, which is the safe side |
| GH-13 (a push does not enable again) | Check that the five block workflows are still disabled after every push, not only the first. `deploy.yml` checks it too |
| GH-14 (missed runs are not made up) | A run made up on another date would stop at the date gate; on the same date, the duplicate guard stops a second one |
| GH-17 (when variables are read) | `PROBE_RUN_C5` is set by 17:20 and block 1B is due at 17:27, so either reading gives the same value. Don't change a variable while a run that uses it is waiting |
| GH-18 (live logs) | Look at the first `check` run while it is running. If its log doesn't show live, the user reads C1's hour on the dashboard on day 1 whatever the log says, as under the fallback |
| CF-4, CF-5 (API calls and tails as requests) | Even if counted, they are few against the 100,000 requests a day |
| CF-9 (file before environment) | In the workflows both hold the same ID. It matters only on the user's computer, if `CLOUDFLARE_ACCOUNT_ID` is set there: check that it is not. Section 5.1 sends this point back to the user only if the file does **not** win, and Cloudflare's own repository says it does |
| CF-11 (revoked at once) | Removing the secret from GitHub already stops the workflows from using the token. The token's short end date is the second protection |

### Smaller changes, from confirmed points

- **CF-10**: the read-only token ends at 00:00 UTC at the start of its end date. Set the date to the day **after** the last one it is needed.
- **X-2**: nobody opens the dashboard's live logs, or starts a tail, while F7, F10 or LIMIT runs: it could restart the objects and look like a reset caused by the limit. NIGHT's tail starts after LIMIT and REPEAT, so it can stay.
- **X-3**: in S0, only the HTTP `echo` is sure to show in the tail at once. The WebSocket's shows after it closes.
- **GH-9**: GitHub masks exact values, and only secrets the job uses. The Worker's address is masked as a whole, but its host name or subdomain alone is not. Each workflow should mask those too, with `::add-mask::`.
- **CF-15**: use the current Workers list, not the deprecated one.
- **CF-6**: logs last 7 days, so F12's CPU times must be read within a week of day 1. Section 4, step 8 already has them read the next day.
