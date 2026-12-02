# MESATestHub roadmap

Historical record of the modernization plan that ran from the bare
codebase through Phase 4. **All sequenced phases are complete as of
2026-05-27.** This file is kept as a reference for *why* the current
architecture looks the way it does — what got chosen, what got
deferred, and what the operating principles were while the work was
in flight. Future feature work goes in the **Feature backlog**
section near the bottom rather than as new phases.

## Operating principles (in force during the migration)

- **One branch per phase.** Long-running branches hide bugs and stall reviews.
- **Tests first, then changes.** The codebase had effectively no test
  coverage at Phase 1; any non-trivial change landed alongside the
  regression test that would have caught its failure mode.
- **Phases are sequential, not parallel.** Resist the temptation to interleave
  the upgrade with the frontend refactor — debugging gets ambiguous fast.
- **Email migration and small features can slot in between phases.** They're
  not on the critical path.

## Phase 1 — Test foundation

**Branch:** `tests/api-foundation`
**Status:** complete (then continuously grown alongside later phases)
**Estimate:** 1–2 days

The goal is a *small* characterization suite, not comprehensive coverage. ~12
specs targeting the highest-leverage paths, plus CI:

- Auth flow (login/logout/protected pages)
- Submissions API (`SubmissionsController#create`, `#request_commit`) —
  happy path + error cases
- GitHub webhook (`GithubWebhooksController#create`) — canned payload smoke
- Page renders for `commits#show`, `test_cases#show`, `test_case_commits#show`
- 1–2 model specs for the gnarliest methods in `commit.rb`
- GitHub Actions workflow running `bundle exec rspec` on push + PR

Existing Cucumber suite under `features/` and `spec/features/` has been
moved to `features.deprecated/` and `spec/features.deprecated/`. RSpec
request specs replace it.

## Phase 1.5 — Drop CoffeeScript

**Branch:** `frontend/drop-coffeescript`
**Status:** complete
**Estimate:** 0.5–1 day

Pulled forward from Phase 4 (frontend modernization) to de-risk the Rails 8
jump. The real CoffeeScript footprint is 4 files / ~326 lines of
jQuery-style DOM manipulation, plus 7 empty placeholder files. Convert the
4 real files to ES2015+ JavaScript, delete the empty ones, drop the
`coffee-rails` and `barista` gems. The page-render specs from Phase 1
catch the most obvious regressions; manual click-through in dev covers
the rest.

When this phase closes, the Rails 8 step in Phase 2 stops having a
gem-resolver risk path.

## Phase 2 — Rails 6.1 → 8.0 upgrade

**Branch:** `rails-upgrade`
**Status:** complete
**Estimate:** 2–4 days (with Phase 1 tests in place and Phase 1.5 done)

See [`docs/rails-upgrade.md`](rails-upgrade.md) for the detailed phased plan,
including the `load_defaults` 5.1 catch-up that has to happen before the Rails
7 jump, the two mandatory `update_attributes` → `update` fixes, and the
gem-by-gem compatibility table.

Target end state is **Rails 8.0** rather than 7.2 — the marginal cost of one
extra version bump is small once the deprecation churn for 6.1→7.x is done,
and 7.2 is in maintenance support while 8.x is the actively-developed line.
Solid Queue (Rails 8 default) is also the natural fit for the Phase 3 GitHub
sync background-job rewrite.

Each sub-phase (5.1→5.2 defaults, 5.2→6.0, 6.0→6.1, 6.1→7.0, 7.0→7.1,
7.1→7.2, 7.2→8.0) lands as its own commit. CI gating prevents regressions.

When this phase closes, the 12 remaining Dependabot advisories close with it.

_Coffee-rails risk was eliminated by completing Phase 1.5 first._

## Phase 3 — Performance and bug fixes

**Branch:** `perf-github-sync`
**Status:** complete
**Estimate:** 2–3 days

Known issues to address:

- ~~**GitHub sync after every webhook push is slow.**~~ Done. The webhook
  now enqueues a `BranchSyncJob` and returns immediately. ActiveJob's
  default `:async` adapter is fine for this scale; swap in Solid Queue
  later if the queue needs durability.
- ~~**Deleting branches from GitHub causes errors.**~~ Done.
  `Branch.api_update_branches`'s deletion path is now wrapped in a
  transaction and covered by seven regression specs; the
  cascading-delete hypothesis didn't reproduce in any scenario.
- ~~**General N+1 audit on the commit show page**~~ Done. `Commit#computer_info`
  was doing ~4 queries per unique spec on commits/show — rewritten to batch
  the lookups, plus `compile_stati` is now memoized so the
  `compilation_status` / `compile_success_count` / `compile_fail_count`
  trio that the show action calls back-to-back hits the database once
  instead of three times. Behavior + query-count regression specs at
  [`spec/models/commit_computer_info_spec.rb`](spec/models/commit_computer_info_spec.rb).
- ~~**Upgrade Octokit 4 → 10.**~~ Done. Drop-in bump — the
  middleware-contract concern in the original plan turned out to be
  unfounded; the current Octokit README still shows the exact
  `Octokit.middleware = stack` pattern that
  [`app/models/application_record.rb`](app/models/application_record.rb)
  uses, and none of the breaking changes in 5/6/7/8/9/10 touch the
  endpoints this app calls. Backed by a new wiring spec at
  [`spec/models/github_api_wiring_spec.rb`](spec/models/github_api_wiring_spec.rb).

Doing this after the upgrade gives access to Rails 7.1's async query loading
and improved background-job tooling.

## Phase 3.5 — GitHub sync overhaul

**Branch:** `perf-sync-topology`
**Status:** complete
**Estimate:** 4–6 days (actual: ~consistent with that)

See [`docs/sync-overhaul.md`](sync-overhaul.md) for the full plan.

The Phase 3 sync work moved the GitHub fan-out off the webhook request
path but didn't reduce the underlying API-call count. This phase
replaces the position-based ordering scheme with a stored commit
topology (`commit_relations` join table) and rewrites the sync flow to
consume the webhook payload + `compare(before, after)` directly.

Outcomes delivered:

- Commit ordering on each branch matches what
  `github.com/MESAHub/mesa/commits/{branch}` shows, driven by a
  recursive CTE over `commit_time` (since Nov 2026, `corrected_time`; see `docs/sync-overhaul.md`).
- Typical-push sync cost dropped from "100+ commits fetched and
  repositioned per branch + 3 content calls per new commit" to
  "one `api.compare` call per push, plus zero (copy-from-parent) or
  three (api fetch) content calls per *source-touching* commit." The
  vast majority of pushes don't touch source files at all.
- `branch_memberships.position` and the orphaned `commits.parents_count`
  / `commits.children_count` counter columns dropped from the schema.
- `Branch.reconcile_with_github` (rake `branches:sync`) covers
  missed-webhook recovery and deploy-day catch-up by dispatching
  synthetic events through the same `BranchSyncJob` path.
- `topology:backfill` and `test_cases:populate` rake tasks for the
  one-time historical population.

Suite grew from 78 to 158 specs over this phase.

## Phase 4 — Frontend modernization

**Branch:** `frontend-tailwind`
**Status:** complete

Replaced the entire legacy frontend stack (Bootstrap 4, jQuery,
Sprockets-driven JS, Turbolinks, custom SCSS, font-awesome,
bootstrap_form, high_voltage) with Tailwind v4 + Turbo +
Stimulus + Importmap. Every user-facing HTML page now renders
through `app/views/layouts/modern.html.haml`; there is no
legacy layout, no second JS pipeline, and no Bootstrap.

See [`docs/frontend-modernization.md`](frontend-modernization.md)
for the step-by-step record of how each page was migrated, and
[`docs/design_handoff_mesa_testhub/`](design_handoff_mesa_testhub/)
for the visual reference that drove the design decisions.
CLAUDE.md's "Frontend architecture" section captures the
current state and the design primitives an agent needs.

**Known follow-up — not blocking Phase 5:**

- ~~`TestInstance.query` rot.~~ Fixed on
  `fix-test-instances-search`. Dropped the dead `version:`
  option (depended on the dropped `mesa_version` column /
  retired `Version` model). Wired up `rn_runtime:` and
  `re_runtime:` SearchOptions that the help text had been
  promising. Documented the already-working `commit:` and
  `commit_datetime:` fields (the latter accepts ranges like
  `2024-01-01-2024-06-30`), and removed the warning banner.

## Daily digest mailer

**Branch:** `feature-morning-mailer-revival`
**Status:** complete

Resurrected the daily mesa-developers digest on the commits-based
data model. The old `morning_email_*` methods were welded to the
dropped `Version` model and the `mesa_version` column; the new
pipeline is a `MorningReport` PORO + a clean `MorningMailer#daily`
action + a pretty HTML template that matches the app's light/dark
design system. Adds:

- Per-commit pass/fail/checksum/mixed roll-ups grouped by branch
  (main first).
- Performance anomaly detection: flags passing instances whose
  runtime or RAM is ≥ 3σ AND ≥ 1.25× the recent
  `(test_case, computer, run_optional, fpe_checks)` cohort
  mean. Drill-in URLs land on `test_instances#search` with a
  pre-populated `commit_datetime:` window.
- An in-browser preview at `/morning_report` (24-hour
  `Rails.cache` per date, `?refresh=1` to bust).
- Configurable for Railway cron at 8 AM US Eastern via
  `TZ=America/New_York` + `0 8 * * *` schedule.

See [`docs/morning-mailer.md`](morning-mailer.md) for the
architecture overview, the anomaly-detection knobs
(`COHORT_LIMIT` / `ANOMALY_Z_THRESHOLD` / `ANOMALY_RATIO_FLOOR`),
and the Railway cron setup.

## Feature backlog

Post-migration work goes here. Add items as they come up so they
don't get lost.

- **Dispatcher & claims** — first major post-migration feature.
  Adds a dispatcher API that tells `mesa_test` what to test next,
  plus a `claims` data model that tracks in-flight work as a
  first-class object. Honors `[ci skip]`, `[ci optional]`,
  `[ci fpe]`, and `[ci converge]` flags. Its Phase F, GitHub commit
  statuses, shipped in Dec 2026 (see the GitHub-status entry below).
  Full design and phased plan in
  [`docs/dispatcher-and-claims.md`](dispatcher-and-claims.md).
  **Status:** Phases A (schema + CI flag parsing) and B (claims
  endpoint, sweeper, claims as the "pending" signal) merged in
  May 2026. Phase C (dispatcher endpoint, `POST /api/v1/dispatch`)
  merged Oct 2026. Phase D (`mesa_test` client) done as mesa_test
  2.0.0 (Oct 2026).

- **Per-computer API keys** (decided Oct 2026; ship alongside
  dispatcher Phase D). **Status:** done. Testhub side Oct 2026 (see
  [`docs/api-keys.md`](api-keys.md)); mesa_test 2.0.0 requires a key.
  The hub still accepts passwords so 1.x clients keep working. Replace the email + password that `mesa_test`
  sends with every submission, claim, and dispatch.
  - **Why:**
    - That password sits in plain text in `~/.mesa_test.yml`, often
      on shared clusters, and it's the same password that logs into
      the website, admin rights included.
    - It's verified with bcrypt on every request, and a computer sends
      hundreds of one-test submissions per run.
    - There's no way to revoke a single machine.
  - **Shape:**
    - One token per `Computer`, so the token identifies the machine
      and the `computer` field goes away.
    - Store a SHA-256 digest plus a short lookup prefix and
      `last_used_at`. Tokens are high-entropy, so no bcrypt.
    - Sent as `Authorization: Bearer …`.
    - Generate and revoke on the computer's page; show the token once.
    - rack-attack keys the submission throttles on the token instead
      of the IP address.
  - **Migration:**
    - Accept both tokens and passwords for a deprecation window, then
      drop password auth from the API.
    - The dispatch and claims endpoints have no clients yet, so they
      can accept tokens from day one.
    - Release it in the same `mesa_test` version as the claims client,
      so users re-configure once.
    - The same token later authorizes log uploads (next item).

- **A richer JSON API for querying the hub** (noted Oct 2026).
  Today's machine-readable surface is narrow: test-instance
  search/count plus the client endpoints.
  - **The idea:** a token-authenticated read API for commits, branch
    histories, test-case histories over time, per-commit matrices, and
    checksum/failure trends. Scripts and agentic AI tools could then
    answer questions directly, without scraping pages.
  - **Auth:** per-computer API keys already exist. This probably wants
    *user*-level read tokens too, since an analysis agent isn't a test
    computer.
  - **Where it lives:** mostly in the testhub itself (versioned under
    `/api/v1/`, documented). `mesa_test` should only grow wrappers where
    a CLI genuinely helps. Keep the client narrow, so API growth doesn't
    force users to update.

- **Build and test logs in object storage** (after API keys).
  Today `mesa_test` uploads failure logs to a separate logs server
  (`mesa-logs.flatironinstitute.org`) with its own, manually issued
  `logs_token`.
  - **Plan:** move logs into Railway's S3-compatible buckets (verify
    the S3 compatibility first).
    - The client asks the testhub for a presigned upload URL,
      authenticating with its computer token, and uploads straight to
      the bucket, so big logs never pass through Puma.
    - The testhub records the object key on the submission or test
      instance.
    - Logs get linked from the matrix popover and the test-on-commit
      page.
    - A bucket lifecycle rule expires old logs (e.g. failure logs
      after 90 days).
  - **Open questions:**
    - How large the logs typically are, and so what storage will cost.
    - Whether anything besides `mesa_test` uses the Flatiron server.
    - Whether to go through Active Storage or plain S3 calls. If
      Active Storage, the CLAUDE.md note that its CVEs are unreachable
      stops being true, and its security updates start to matter.

- **Live-updating pages as results arrive** (noted Oct 2026;
  after mesa_test 2.0 settles). With per-test claims and submissions,
  a commit's results trickle in over hours, but its pages only change
  on reload.
  - **Pages:** the commit page (`commits#show`), the commits index
    (status rings), and the test-on-commit page. Other pages rarely
    change while someone is looking at them.
  - **Mechanism:** Turbo 8 page refreshes with morphing
    (`turbo_refreshes_with method: :morph, scroll: :preserve`; we're on
    turbo-rails 2.0.23). The browser re-fetches the page and patches
    only what changed, so no per-fragment Turbo Stream templates.
  - **Trigger, step one (no new infrastructure):** an open page polls a
    tiny endpoint every 15–30 s for a fingerprint of the commit's latest
    submission and claim changes, and refreshes only when it changes.
    Debounce, so a burst of results costs one refresh. Results land
    minutes apart, so the polling delay doesn't matter.
  - **Trigger, if polling ever feels slow:** push over Action Cable
    with Solid Cable (Postgres-backed, no Redis, like Solid Queue):
    `broadcast_refresh_later` after submissions and claim changes, and
    `turbo_stream_from` on the pages. Action Cable is installed but
    unconfigured; `config/cable.yml`'s production adapter points at a
    Redis we don't run. Swapping the trigger leaves the morph work
    untouched.
  - **The real work is making pages survive a refresh underneath the
    viewer.** On the commit page:
    - matrix filters live only in DOM/Stimulus state, so they must move
      into the URL or be marked `data-turbo-permanent`;
    - open popovers would close;
    - the lazy Diff `turbo_frame` must not reload on every refresh.
  - **Cost to watch:** `commits#show` is the heaviest page, so each
    refresh is one full render per viewer. That's fine at current
    traffic; fragment-caching the matrix would be the fix if it isn't.
  - **Status:** not started. Frontend-only (no client or API change),
    on its own branch.

- **Report each commit's test status back to GitHub** (noted Dec 2026).
  This is dispatcher Phase F in
  [`docs/dispatcher-and-claims.md`](dispatcher-and-claims.md), now
  with concrete pass rules. The goal is that a MESA PR page shows
  when its latest commit is ready to merge as far as testing goes.
  - **How GitHub shows this:** GitHub attaches statuses to a commit
    SHA, not to a PR. A PR page lists the statuses of its head commit
    in the checks box next to the merge button, so each new push starts
    over with a fresh, empty set. An external service like the testhub
    posts one status per check name ("context"). Each status has a
    state (`pending`, `success`, `failure` or `error`), a one-line
    description, and a link (`target_url`); posting the same context
    again replaces the old status. MESA's GitHub Actions (docs,
    static-analysis, run-code-coverage) already appear there as check
    runs, and the testhub's statuses would sit alongside them.
  - **Statuses, not Checks:** GitHub's richer Checks API (a details page
    and a re-run button) only accepts a GitHub App. Commit statuses
    work with the token the testhub already has (`GIT_TOKEN`),
    provided it can write commit statuses on `MESAHub/mesa`
    (classic: `repo:status`; fine-grained: "Commit statuses: write").
    Statuses show up as posted by that token's GitHub account.
  - **Two statuses** for every tested commit, each linking to its
    commit page (decided Dec 2026; an earlier draft had a third,
    "two computers fully passing", which was dropped as too strict
    for the goal of keeping failures out of `main`):
    1. `testhub/build`: **success** once at least one computer reports
       a successful compile and none has reported a failed one;
       **failure** as soon as any computer fails to compile (including
       a computer that compiles on one SDK and fails on another);
       **pending** until the first compile report.
    2. `testhub/tests`: **success** when both of these hold:
       - **Coverage:** at least one computer has run every test case
         with optional inlists. If the commit asks for `[ci fpe]` or
         `[ci converge]`, at least one computer must also have run
         every test in that mode. These are the same rules as the
         existing `full_inlists_satisfied_at` / `fpe_satisfied_at` /
         `converge_satisfied_at` columns, except that full inlists are
         always required, not only when `[ci optional]` asks for them.
       - **No failures** from any computer, in any configuration. FPE
         failures count, since a run with FPE checks on means someone
         cares about them. One exception: a *mixed* cell, where a
         single computer's repeat runs of a test disagree, is ignored.
         That pattern usually means a spurious failure was re-run, not
         a real problem. A test that passes on one computer and fails
         on another still counts as a failure. Checksum disagreements
         are informational and don't affect the status.

       **Failure** as soon as any failure lands (with the test and
       computer named in the description). Otherwise **pending**, with
       a description of what's missing, such as "full-inlists run
       412/530 (tycho)" or "waiting for a [ci fpe] run".
  - **Building blocks that already exist:**
    - Single-computer coverage per configuration is already computed
      by `Commit#refresh_ci_satisfaction!` for the `*_satisfied_at`
      columns.
    - Compile results are already rolled up per computer in
      `CommitState#build_status`.
    - Cell-level failing vs. mixed status (one computer's repeat runs)
      already exists in `commit_state` and the matrix.

    The new piece is a small `GithubStatus` service that turns those
    into the two states.
  - **Posting:**
    - A `GithubStatusJob` runs after submissions and claim changes,
      debounced the same way as the deferred scalar refresh, and only
      in production.
    - It posts a context only when its state or description has
      changed, recording what was last posted (e.g. a
      `github_statuses` table keyed on commit and context). This avoids
      wasted calls and GitHub's limit of 1,000 statuses per
      SHA/context.
    - It skips `[ci skip]` commits.
    - A rake task re-posts statuses for a branch's head commit, for
      backfill or after an outage.
  - **Required checks (later, MESA maintainers' call):** once the
    statuses are trusted, branch protection on `main` can list any of
    them as "required", and GitHub then blocks merging until they're
    green. Until then they're advisory.
  - **Settled (Dec 2026):**
    - `[ci skip]` commits get no statuses. A PR whose head commit is
      `[ci skip]` will show no testhub checks. That's accepted; it's
      still better than having no checks at all.
    - PRs from forks don't need support: maintainers re-push forked
      PRs to `MESAHub/mesa` as branches and open an internal PR.
    - **Full-inlists runs need no dispatcher change.** Many computers
      run all inlists by default (and should), and there's no way to
      know in advance which commit will be the last one before a
      merge. The existing distributed testing is trusted to get full
      runs on PR heads.
  - **Nice-to-have follow-up: prefer open PRs in the dispatcher.**
    If the hub knew which commits are the head of an open PR, the
    dispatcher could route computers that run full inlists to them
    first, quietly speeding PRs toward a green `testhub/tests`. The
    hub doesn't track PRs today:
    - The webhook handles only `push` events.
    - The `commits.pull_request` column is never written.
    - `lib/tasks/update_pulls.rake` calls a `Commit.api_update_pulls`
      that no longer exists.

    Two ways to add it:
    - Subscribe the `MESAHub/mesa` webhook to `pull_request` events
      (opened, synchronize, reopened, closed) and store open PRs'
      head branch and SHA.
    - Poll the public `pulls` API.

    Either way, delete or replace the dead rake task and column.
  - **Token and access (resolved Dec 2026):**
    - `GIT_TOKEN` is a classic token (`ghp_`) on the `MESA-testhub` bot
      account, with no expiration date. It used to carry `repo`,
      `admin:org`, `workflow` and a dozen other scopes. Its scopes were
      narrowed in place to **`repo:status` only**, so the token string
      didn't change and nothing on Railway had to change either.
    - Everything else the hub does is a read of the public
      `MESAHub/mesa` repo (`compare`, `content`, `commits`, `commit`,
      `branches`, and `issues` for the digest), which needs no scope.
    - Posting statuses also needs the *account* to have the Write role
      on `MESAHub/mesa`. `MESA-testhub` only had Read, so the first
      backfill got 404s, until it was given Write.
    - With `repo:status` alone, the token can post statuses but can't
      push code or touch workflows, even though the account has Write.
    - All three checks passed after the change: scopes header, a forced
      status post, and a read.
    - Editing a classic token's scopes takes effect immediately.
      Unchecking `repo` on GitHub's page is locked until `workflow`
      (and, on older tokens, the packages scopes) is unchecked first.
  - **Status:** shipped (PRs #163 and #164, Dec 2026) and switched on in
    production with `GITHUB_STATUSES_ENABLED=1`. See
    [`docs/github-status.md`](github-status.md) for the implemented
    rules and rollout steps. Testhub-only: no `mesa_test` change.
    - One rule changed while building it: build failures are judged per
      computer *and toolchain*, so a failed build that the same
      computer and toolchain later built successfully (a retry) doesn't
      count. A failure on one SDK next to a success on another still
      does.

## External dependencies (no code action required)

- ~~**CORS for build-log / test-log HEAD probes from Railway.**~~
  Resolved by the DNS cutover: `testhub.mesastar.org` now points at
  Railway (through Cloudflare), and that hostname is already on the
  Flatiron CORS allowlist. The probes still 404 on the raw
  `*.up.railway.app` hostname, which is expected.

## Bugs surfaced by Phase 1 specs (fixed in Phase 3)

All three landed at the head of the `perf-github-sync` branch, each with a
regression spec:

- `Commit.test_candidate` no longer infinite-recurses when `Branch.main` is
  nil. Drive-by: removed three stale debug `puts`, one of which referenced
  an undefined `Submissions` constant and crashed the fallback path.
- `_commit.json.jbuilder` now skips the `url` field when a commit has no
  branch memberships yet, instead of raising on `commit_url(nil, ...)`.
- `Branch#nearby_test_case_commits` returns just the seed TCC when the
  membership has a `nil` position, instead of raising on `position + 1`.

## Bugs/UX issues surfaced during Phase 1.5 smoke testing

All preexisting (present on Heroku too); not regressions from the JS
conversion. Captured here so they don't get lost.

- ~~**`test_instances#search` is broken.**~~ Fixed in Phase 3. Four bugs
  in `TestInstance.query`: empty input raised `NoMethodError`, the
  `runtime` option pointed at a non-existent column, and bad date /
  datetime values crashed instead of going on the failures list. The
  documented `version` option is still commented out in the model
  (no `mesa_version` column exists any more) — the help text should
  drop that bullet during Phase 4.
- ~~**Column visibility on `test_case_commits#show` does not persist across
  reloads.**~~ Fixed by the Phase 4 / Step 7 port — the modern test-on-commit
  page persists its column picker state to
  `localStorage["mesa.test_on_commit.columns.v1"]` instead of relying on
  the legacy cookie machinery.
- ~~**`#passing` / `#missing` collapse animation feels clunky.**~~
  Obsolete — the legacy Bootstrap `.collapse` markup these bullets
  referred to was removed alongside the rest of the
  Bootstrap+jQuery stack in Phase 4 / Step 9b. The Tailwind +
  Stimulus rewrites of those panels don't have the animation
  glitch.

The build-log / test-log CORS probe note moved up to the
"External dependencies" section above — it's not a code bug we
own, just something that resolves when DNS cuts over.

## Done

- **Solid Cache for `Rails.cache`** (Nov 2026, PR #142). Production's
  `Rails.cache` moved from the process-local `:memory_store` to
  DB-backed Solid Cache in the primary DB, alongside Solid Queue
  (`config/cache.yml`, `solid_cache_entries` table). Cached commit
  states now survive deploys and would be shared if Puma ever runs
  more than one process.
  - `CommitStateCache` is keyed on a digest of the files that define
    the status rules, not the deploy's git SHA, so only deploys that
    change those rules invalidate it.
  - Rack::Attack's throttle counters stay on their own memory store in
    production, to avoid a DB write per request. They are still
    per-process, so a second Puma worker or Railway replica would
    still split them.
  - `Branch.recently_tested` caches its ranking for a minute.
  - Drive-by: Solid Queue's idle worker polls once a second instead
    of every 0.1 s.
  - This doesn't speed up the hot pages: the `commits#show` matrix is
    still uncached.

- **Email provider migration** (off-phase, May 2026). The
  Heroku-Mailgun add-on path was retired ahead of the eventual
  Heroku shutdown by swapping the mailer onto Resend's HTTPS API
  (PRs #85–#89; final wiring in
  [`app/mailers/application_mailer.rb`](../app/mailers/application_mailer.rb)).
  Resend's SMTP endpoints were unreachable from Railway egress —
  both 465 and 587 timed out at TCP-connect — which forced the
  HTTP-API path. `Resend.api_key` is set globally on the class
  (the `resend` gem ignores `resend_settings:` per-delivery
  overrides). Env vars: `RESEND_API_KEY` for auth, the From
  address is configured in the mailer rather than per-deploy.
- **Frontend modernization** (Phase 4). Multi-session work on the
  `frontend-tailwind` branch. Replaced Bootstrap + jQuery +
  Sprockets-driven JS + Turbolinks + custom SCSS with
  Tailwind v4 + Turbo + Stimulus + Importmap, page by page,
  then ripped out the entire legacy stack in Step 9b. Added the
  shared `_field` / `_form_errors` form primitives, a Kaminari
  `modern` paginator theme, and a curated SVG icon set in
  `CommitsHelper#mesa_icon`. Drive-by fixes that landed during
  the phase: user-deletion cascade was finally wired up
  (`User has_many :computers, dependent: :destroy` + FK with
  `ON DELETE CASCADE`); the broken `Computer.platforms`
  reference was replaced with a `Computer::PLATFORMS` constant;
  the dead `computers#test_instances_index` page (and the dead
  `users/computers_index.html.haml` template, and the dead
  `submissions#show` HTML view) were deleted. Suite grew from
  158 to 263 specs.
- **GitHub sync overhaul** (Phase 3.5). Topology-driven sync built on
  a new `commit_relations` join table. Webhook → `BranchSyncJob`
  consumes the payload, calls `api.compare(before, after)` once,
  bulk-ingests commits + parent edges + memberships, and uses the
  webhook's per-commit file-change list to decide between copying
  test cases from the parent (zero API calls) or re-fetching via
  `api.content` (three calls). `Branch#ordered_commits` uses a
  recursive CTE for the canonical reverse-chronological listing.
  `branch_memberships.position` dropped; rake tasks for
  `topology:backfill`, `branches:sync`, and `test_cases:populate`
  cover backfill, missed-webhook recovery, and existing-state cleanup.
  Suite grew from 78 to 158 specs.
- **Performance and bug fixes** (Phase 3). Fifteen commits on the
  `perf-github-sync` branch covering the four roadmap items plus four
  queued bugs: the three Phase-1-spec-discovered bugs (test_candidate
  recursion, jbuilder branchless crash, branch nearby_test_case_commits
  nil position), the test_instances#search regression suite, the
  branch-deletion regression specs, Octokit 4 → 10, the webhook → ActiveJob
  cut-over, and the commits#show N+1 elimination. Suite grew from 24 to
  78 specs.
- **Rails 6.1 → 8.0 upgrade** (Phase 2). Eight commits on the
  `rails-upgrade` branch: Phase 0 (`update_attributes` → `update`),
  Phases 1–3 (flip `load_defaults` 5.1 → 5.2 → 6.0 → 6.1), Phase 4
  (Rails 7.0 + `load_defaults` 7.0), Phase 5 (Rails 7.1 + Rack 3
  `:unprocessable_entity` → `:unprocessable_content` rename), Phase 6
  (Rails 7.2, drop `config/secrets.yml`, `show_exceptions = :none`,
  bump `database_cleaner` for the `schema_migration` API change),
  Phase 7 (Rails 8.0, bump `jbuilder` for the `ProxyObject` removal,
  drop the Cucumber gems that were holding the resolver back). All
  24 specs green throughout. Smoke-tested in dev on Rails 8.0.5.
- Migrate from Heroku to Railway hosting
- Set up Railway Postgres and restore Heroku snapshot
- Strip Heroku-specific gems (`barnes`, `scout_apm`, `rails_12factor`)
- Patch ~30 of 44 Dependabot advisories by bumping non-Rails gems
- Stop committing precompiled assets (`public/assets/` was tracked,
  causing stale-bundle serving)
- Add `faraday-retry` for Octokit retry middleware
- Remove unused `sinatra` gem
- Fix hardcoded `testhub.mesastar.org` URL in `commits.coffee`
