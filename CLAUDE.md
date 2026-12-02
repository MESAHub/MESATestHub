# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project orientation

MESATestHub is a Ruby on Rails app that tracks test results for the MESA
(Modules for Experiments in Stellar Astrophysics) stellar evolution code. Test
clients submit results via a JSON API; the web interface shows results
organized by commits, branches, computers, and test cases. GitHub webhooks
drive commit ingestion from `MESAHub/mesa`.

- **Production**: Railway (`mesatesthub-production.up.railway.app`),
  Postgres service. `testhub.mesastar.org` now points at Railway
  through Cloudflare; the Heroku app no longer serves the domain.
- **Solo maintainer**, low-but-important traffic (the MESA dev community).
  Downtime of a few days is tolerable; data integrity is not negotiable.

## Where context lives

Before doing non-trivial work, read the appropriate doc:

- **[`docs/roadmap.md`](docs/roadmap.md)** — historical record of the
  sequenced modernization (test foundation → Rails upgrade → perf →
  GitHub sync rewrite → frontend). **All planned phases complete**;
  the file is now a reference for *why* the architecture looks the
  way it does, plus a `Feature backlog` section for future work.
  Check it before proposing structural changes — the rationale you
  need is often already captured under one of the phase summaries.
- **[`docs/rails-upgrade.md`](docs/rails-upgrade.md)** — record of the
  Rails 6.1 → 8.0 upgrade (now complete on the `rails-upgrade` branch),
  including the deviations from the original phased plan that actually
  needed code changes.
- **[`docs/sync-overhaul.md`](docs/sync-overhaul.md)** — Phase 3.5
  GitHub sync rewrite (topology-driven ordering, webhook payload-driven
  sync). Complete on the `perf-sync-topology` branch.
- **[`docs/frontend-modernization.md`](docs/frontend-modernization.md)**
  — record of the Phase 4 frontend rewrite (Bootstrap + jQuery
  + Sprockets + Turbolinks → Tailwind + Turbo + Stimulus +
  Importmap). **Complete** as of the legacy purge in Step 9b
  on the `frontend-tailwind` branch. The doc lists every step,
  every page, and every architectural decision; consult it when
  you need history on why a given layout / partial / helper
  looks the way it does. Active design tokens live in
  `app/assets/tailwind/application.css` and the Stimulus
  controllers under `app/javascript/controllers/`.
- **[`docs/morning-mailer.md`](docs/morning-mailer.md)** —
  daily mesa-developers digest: data shape, anomaly-detection
  thresholds, in-browser preview, and the Solid Queue recurring
  task that fires it at 8 AM US Eastern.
- **[`docs/solid-queue-migration.md`](docs/solid-queue-migration.md)**
  — Solid Queue adoption (in-Puma supervisor, single DB). Recurring
  schedules live in [`config/recurring.yml`](config/recurring.yml)
  and replaced the old per-task Railway cron services. Idle workers
  poll for ready jobs once a second (`config/queue.yml`; the 0.1s
  default was ~10 queries a second all day). Production's
  `Rails.cache` is **Solid Cache**, in the same primary DB
  ([`config/cache.yml`](config/cache.yml), table
  `solid_cache_entries`).
- **[`docs/dispatcher-and-claims.md`](docs/dispatcher-and-claims.md)**
  — dispatcher API + `claims` model. Phases A (schema + CI flag
  parsing) and B (claims endpoint, sweeper, claims as the
  "pending" signal) and C (`POST /api/v1/dispatch`,
  `WorkDispatcher` service, CI-request satisfaction tracking) are
  merged; Phase D, the `mesa_test` client, is done as **mesa_test
  2.0.0** (Oct 2026: `best`, run modes, parallel tests, per-test
  claims and submissions, API keys required), released on RubyGems
  Oct 25, 2026.
- **[`docs/api-keys.md`](docs/api-keys.md)** — per-computer API
  keys (`Authorization: Bearer mth_…`) accepted on every client
  endpoint alongside the legacy email + password, which keeps working.
- **[`docs/github-status.md`](docs/github-status.md)** — the
  `testhub/build` and `testhub/tests` commit statuses posted to MESA
  PRs (dispatcher Phase F, Dec 2026): pass rules, when they post, the
  token/Write-role requirements, and the on/off switch.

When changes invalidate the plan, update the relevant doc in the same commit
that makes the change.

## Frontend architecture (post-Phase 4)

Single layout: [`app/views/layouts/modern.html.haml`](app/views/layouts/modern.html.haml).
Stack: Tailwind v4 (standalone CLI, output at
`app/assets/builds/tailwind.css`), Turbo, Stimulus, Importmap.
Sprockets-rails still in place to serve the Tailwind build and
wire `tailwindcss:build` into `assets:precompile` at deploy.

Shared design primitives:

- **Reusable form fields** —
  [`app/views/shared/_field.html.haml`](app/views/shared/_field.html.haml)
  wraps label + input + inline error for `:text` / `:email` /
  `:password` / `:select` / `:checkbox` / `:textarea` /
  `:number` / `:url` / `:tel`. Top-of-form summary banner at
  [`app/views/shared/_form_errors.html.haml`](app/views/shared/_form_errors.html.haml).
- **CSS vocabulary** in
  [`app/assets/tailwind/application.css`](app/assets/tailwind/application.css):
  `.mesa-input` (with `.is-invalid` / `[aria-invalid="true"]`
  error state), `.mesa-checkbox`, `.mesa-label`, `.mesa-btn`,
  `.mesa-btn-primary`. Rules apply directly to elements + class
  names without any additional scope (the `.mesa-modern` body
  prefix from the dual-stack era was removed in Phase 4 wrap-up).
- **Inline SVG icons** via `mesa_icon(name, size:, css:)` in
  [`CommitsHelper`](app/helpers/commits_helper.rb) — small
  curated set (check / x / chevron / arrow_left / search / warn
  / plus / file / github / etc.). Replaces font-awesome.
- **Pagination** via the `modern` Kaminari theme at
  [`app/views/kaminari/modern/`](app/views/kaminari/modern/).
  Pages opt in with `paginate @scope, theme: "modern"`.
- **Turbo wrinkles** the agent will hit:
  - Form re-renders on validation failure MUST use
    `status: :unprocessable_content` (or `:unprocessable_entity`
    on Rack 2). Turbo silently no-ops the default 200 + render
    pattern and the user sees no feedback.
  - Destructive actions use `button_to` (Turbo-aware) instead of
    `link_to method: :delete` — the legacy `data-method=delete`
    via rails-ujs is no longer loaded.

The detailed history of how each page was migrated lives in
[`docs/frontend-modernization.md`](docs/frontend-modernization.md).
Reach for it when you need to understand *why* a particular
helper or partial exists.

## Reality checks (things the codebase *looks* like but isn't)

- The app runs on **Rails 8.0** with `config.load_defaults 8.0`. The
  6.1 → 8.0 upgrade landed on the `rails-upgrade` branch as eight
  sequential commits (Phase 0 prep through Phase 7). See
  [`docs/rails-upgrade.md`](docs/rails-upgrade.md) for the deviations
  from the original plan — Rack 3's `:unprocessable_entity` →
  `:unprocessable_content` rename, `show_exceptions` becoming an enum,
  and the gems that needed bumps or removal for the resolver to settle.
- **The test suite is small but real.** 434 specs (request + model +
  helper + job) cover auth, submissions API, GitHub webhook (now
  async via `BranchSyncJob`, payload-driven), branch deletion, the
  Octokit middleware wiring, `TestInstance.query`,
  `Commit#computer_info`, `Commit#preferred_branch`, the Phase 3.5
  ingestion + topology + ordering + reconcile path, the
  test_cases#show branch-scoped helpers (`#commit_window`,
  `#status_summary_for`, `#trend_payload`) + the
  `TestCasesHelper#submissions_payload` picker logic, the
  computers#show bulk-delete + filter + permissions matrix, the
  Submission destroy cascade scalar refresh, the User destroy
  cascade chain, the singleton-submission visibility fallback in
  `_build_stati_by_computer`, the branch-mismatch redirect in
  commits#show + test_case_commits#show, and high-traffic page
  renders. They are the regression safety net for upcoming work —
  build on this rather than starting fresh.
- **No Cucumber.** The old Cucumber suite is preserved at
  `features.deprecated/` and `spec/features.deprecated/`. RSpec request
  specs replace it. Do not add `.feature` files.
- **No CoffeeScript / Bootstrap / jQuery / Turbolinks / Sprockets-pipeline
  legacy.** All `.coffee` files were converted to plain ES2015+
  JavaScript in the `frontend/drop-coffeescript` branch. The
  Bootstrap + jQuery + Sprockets + Turbolinks stack itself was
  ripped out in Phase 4 Step 9b (commits leading up to `bf21d3f`
  on `frontend-tailwind`). The only frontend stack now is the
  one described in the "Frontend architecture" section above.
- **Tailwind rebuild after class changes.** Tailwind v4's standalone
  CLI scans view files at build time and only emits utilities it
  actually saw. After adding new utility classes to a view, run
  `DISABLE_SPRING=1 bin/rails tailwindcss:build`. The Rails dev
  server *will not* pick up new class names on its own — Sprockets
  serves the existing `tailwind.css` build until it's rewritten.
- **HAML class shorthand can't hold Tailwind brackets *or* decimal
  class names.** `.text-[10px]` in the dotted-shorthand fails to parse
  (HAML thinks `[` opens an attribute), and `.h-1\.5` doesn't work
  either — `\.` is not a valid escape; HAML eats `h-1` as one class
  and dumps the rest of the line as text content. Any utility with
  brackets (`text-[10px]`, `grid-cols-[12px_minmax(0,2.4fr)]`) or
  decimal names (`h-1.5`, `w-2.5`, `gap-0.5`) must live in the
  explicit `{ class: "…" }` hash. Same goes for empty tags — write
  `%span &nbsp;` or give the tag content; bare `%span` followed by
  sibling tags trips an "illegal nesting" error.
- **Branch order is `corrected_time`, not `commit_time`.**
  `commit_time` (the committer date) is for display. Anything that walks a
  branch in order sorts by `commits.corrected_time`: `ordered_commits`,
  neighbors, windows, the Diff baseline, test-case history, and index
  cursors.
  - **What it is:** Git's corrected commit date, max(commit_time, latest
    parent + 1s). It's set by `Commit.correct_times_from` on every edge
    insert. It equals commit_time while dates follow the history.
  - **Why:** in Nov 2026 a rebase onto main's `e669d81` kept the stack's
    older committer dates, and the index put `e669d81` above all 28
    rebased commits. Same-second stacks also came out child-below-parent,
    and some old rows still carry author dates.
  - Time-window filters (dispatcher, morning digest, calendar
    `?center_date`) and cross-branch lookups stay on commit_time.
- **Force-pushes take commits off branches (`CommitRewrite`).**
  `BranchSyncJob` treats `forced`, or a compare status of `diverged` or
  `behind`, as a rewrite. It removes the dropped commits' memberships,
  which before this only ever grew, so pre-rebase SHAs stayed in
  home-page sections, "Also on" lists, and `preferred_branch`.
  - Each dropped commit gets a `commit_rewrites` row, paired by author +
    message (author date breaks ties) with its replacement when one
    matches.
  - A dropped commit still renders on its old branch with a "no longer on
    this branch" banner and no neighbors, instead of 404ing. Its
    replacement shows "Rebased from …" with the old SHA's results
    (`shared/_rewrite_banners`).
  - `db:cleanup_orphaned_commits` keeps commits that have a rewrite row.
  - A compare truncated at 250 commits falls back to `BranchBackfillJob`.
  - Rewrites from before this landed: `rake branches:prune_rewritten`
    (dry run unless `APPLY=1`; skips main, whose unreachable members are
    2020–21 history with missing edges).
- **Cursor pagination on the commits index, two URL params.**
  `commits#index` accepts two mutually-exclusive cursors:
  `?before=X` (show commits with `corrected_time < X`, newest first —
  the "Older" link and every calendar pick) and `?after=Y` (show the
  oldest page of commits with `corrected_time > Y`, then reversed —
  the "Newer" link, so paging back lands on exactly the adjacent
  page). Parsing helpers: `parse_before_param` (end-of-day default)
  and `parse_after_param` (beginning-of-day) in
  [`commits_controller.rb`](app/controllers/commits_controller.rb).
  No Kaminari for this index; no `?page=` param. The index no
  longer has a subway map: each row's
  [`commit_status_ring`](app/helpers/commits_helper.rb) carries
  build status (core) and one equal arc per kind of test result
  present (worst-first from 12 o'clock), with a dashed open gap
  (min 50°) while any test is unreported — a closed ring means every
  test has a result.
  Above the list, up to three cards link to the branches tested most
  recently (`Branch.recently_tested`, 30-day window, excluding the
  branch on screen).
- **The home page (`/`, `commits#root`) is one section per branch
  pushed to recently**, newest push first (`?days=N`, default 10).
  `Branch.recently_pushed` decides membership: a commit counts as
  pushed when it was first ingested (`commits.created_at`), not by
  `commit_time` (a rebase can keep old commit dates). Non-main
  sections leave out commits that are also on main, so a branch that
  only merged main drops out, and `WorkDispatcher::EXCLUDED_BRANCHES`
  (`shields`) never shows. Headings render from one pluck.
  `recently_pushed` is cached, because every section frame asks for the
  whole list. The key is a freshness fingerprint: max membership id,
  newest commit `created_at`, and branch count + newest `updated_at`.
  That way a push shows up on the next request. A 5-minute TTL only
  bounds how far the window's edge drifts. A write path that changes
  memberships without inserting rows, or without touching a branch,
  would go unseen for up to those 5 minutes. In the branch view
  `main` always leads, in a brand-tinted panel
  (`CommitsController#trunk_first`). That holds even with no pushes in
  the window: its frame then pads to the 3 newest commits by
  `corrected_time`, read from memberships. Each
  section's table (the shared `commits/_commit_table` partial, same
  rows as the index) is a lazy Turbo Frame from `commits#home_section`,
  showing 3 commits with a "Show N more" toggle that re-fetches the
  frame with `?expanded=1` (up to 25). Rendering every section inline
  took several seconds: a busy week puts 150+ commits on screen, and
  commit_state costs a few queries each. Repeats across sections
  (stacked or rebased branches) are kept, not hidden. A chain-link
  marker by the SHA (`shared_commit_marker`) names the other sections
  that list the commit. A View toggle (`?view=unified`) swaps the
  sections for one list of the same commits, deduplicated, newest
  *push* first (corrected_time breaks ties within a push, so rebases
  surface as new work). The When column and age buckets read push
  time (`time_attr: :created_at`). Each row's chip names its branches,
  and the row links through the most recently pushed one. Pages of 25
  come from `commits#home_unified`, each ending in a nested frame
  whose "Show more" link fetches the next page into it. Rows are the
  `commits/_commit_rows` partial, split out of `_commit_table` so
  pages can stack under one header. `prefetch_frames_controller.js`
  on the page flips each lazy frame to `loading="eager"` once it's
  within one viewport height, since Turbo's lazy loading waits for
  actual intersection and left blank placeholders while scrolling.
  It skips frames already on screen: Turbo is fetching those, and
  flipping one to eager mid-request cancels and resends it, so the
  server did that section's work twice.
- **List pages read commit states through `CommitStateCache`.**
  [`CommitStateCache.fetch(commits)`](app/services/commit_state_cache.rb)
  returns `{ id => commit_state }` from `Rails.cache`. It preloads and
  computes only the commits that missed. This covers the commits index,
  the home sections and unified view, the recent-branch cards, the hero
  subway map, the diff tab's clean-baseline walk, and the morning
  digest.
  - **The key is a fingerprint, not a TTL.** It holds the row count and
    newest `updated_at` of the commit's submissions, test_instances,
    TCCs and claims, all fetched in one query per page. Claims change
    through `insert_all` / `update_all`, which skip callbacks, so
    callback-driven expiry would miss them.
  - **Keep commit_state a pure function of those rows.** Don't make it
    read the clock or the viewer. Any write path that changes what it
    reads must change a count or an `updated_at`.
  - **Code changes:** the key carries a digest of
    `CommitStateCache::RULES_FILES` (CommitState, ChecksumComparison,
    TestInstance, …). Deploys that touch those start cold; others keep
    the cache. If status logic moves into another file, add it to the
    list, or bump `CommitStateCache::VERSION`.
  - **Don't add eager loads to list-page queries.** On a warm cache they
    load thousands of test instances nothing reads.
  - In production the store is Solid Cache, so cached states survive
    deploys and would be shared by multiple Puma processes. Rack-attack
    is the exception: it keeps a per-process memory store so throttle
    counters aren't a DB write per request.
- **Commit detail tabs are server-pre-rendered, EXCEPT Diff.**
  `commits#show` renders the Summary / Computers / Logs panels on
  each request; the `tabs_controller.js` Stimulus controller toggles
  `hidden` between them and replaceState's the URL to `?tab=<id>`.
  Banner action buttons route through the same controller via
  `data-action="click->tabs#switchFromLink"`. The controller's
  `aria-selected` + border-brand updates have to stay in sync with
  `_show_tab_strip.html.haml`'s class list — both control the
  underline. The **Diff panel is the exception**: it's a lazy
  `turbo_frame_tag "commit_diff"` whose `src` points at
  `commits#diff` (route `commit_diff_path`) with `loading: "lazy"`,
  so the expensive last-clean-commit walk only runs when the user
  actually opens the tab — not on every show render. See PR #101.
- **`Branch#last_clean_commit_before` is bounded at 25 commits.**
  Walking the recursive-CTE result and calling `commit_state` on
  each is several queries per step (~250ms / 120+ queries worst
  case, and ~half the time it finds no clean baseline at all), so
  it's deferred to the lazy Diff frame (`commits#diff`) rather than
  run on every page load. The `_tab_diff` partial renders "No prior
  passing commit available within the lookback window." when the
  walk turns up nothing — the empty state lives in the panel, so the
  tab strip no longer needs to disable the tab upfront.
- **Multi-line Ruby in HAML attribute hashes does not work.**
  Each `- …` line is its own Ruby statement; assignments,
  conditionals, and arrays must fit on one line or move to a
  helper. The tab strip's badge logic + array of tab specs lives
  in
  [`app/helpers/commits_helper.rb`](app/helpers/commits_helper.rb)
  (`tests_tab_badge`, `computers_tab_badge`,
  `computer_state_color`, etc.) precisely because trying to inline
  multi-line `case` and ternaries in HAML threw "indented N levels
  deeper than the previous line" errors.
- **No user-facing Active Storage**. The default `:local` service is
  scaffolding only. The high-severity Active Storage CVEs are unreachable
  in this codebase.
- **The Sprockets asset pipeline does not have committed compiled assets**
  any more. `public/assets/` is gitignored. Sprockets compiles fresh on
  every Railway deploy.
- **Bootsnap caches load paths** in `tmp/cache/bootsnap`. If you remove or
  rename a gem and immediately see `cannot load such file`, clear the cache
  with `rm -rf tmp/cache/bootsnap`.
- **Singleton submissions count as built.** Clients that POST one
  test result per submission (no `entire`/`empty` flag) leave
  `Submission#compiled` nil — the controller only records
  compile status for the two batch shapes. The matrix aggregate at
  [`_build_stati_by_computer`](app/models/concerns/commit_state.rb)
  used to drop those computers entirely, hiding their results from
  the per-computer summary and the matrix column even though the
  test_instances were in the database. It now treats any computer
  with test_instances on this commit as implicitly built when no
  explicit compile signal exists; an empty singleton submission
  with no instances still falls through to `:unknown`. Running a
  test implies a successful build. See PR #92 and
  [`spec/models/commit_state_spec.rb`](spec/models/commit_state_spec.rb)
  for the regression coverage.
- **Branch-mismatch URLs redirect to a containing branch.**
  `CommitsController#show` and `TestCaseCommitsController#show`
  include
  [`BranchMismatchRedirect`](app/controllers/concerns/branch_mismatch_redirect.rb)
  and redirect any URL whose `:branch` segment either doesn't
  exist or doesn't contain the SHA. The redirect target comes
  from `Commit#preferred_branch` — main first, then most-recent-
  head, alphabetical tiebreaker. A warning flash names the
  requested branch + the chosen target + an "Also on:" list of
  the commit's other branches. A commit on zero branches 404s.
  Search-result links use the same precedence via
  `TestInstancesHelper#best_branch_name_for` so the redirect is
  the fallback, not the primary path. See PR #93.
- **Runtime data lives in `runtime_minutes` only.** The schema
  also has `runtime_seconds`, `re_time`, and `total_runtime_seconds`
  columns, but the ingest factory in `TestInstance.build_instance`
  only writes `runtime_minutes` (summed from
  `instance_inlists.runtime_minutes`). All 870k+ rows have NULL
  in the other three columns. Anywhere that reads or filters
  runtime — the popover, the test_case_commit cell, the search
  view, the `runtime:` SearchOption, and the
  `test_instances/search.json` envelope — should hit
  `runtime_minutes`. `parse_runtime` returns seconds; divide by
  60 when feeding it into a `runtime_minutes` query. The JSON
  surface used to emit `rn_runtime` / `re_runtime` / `runtime`
  (all always null); it now emits `runtime_minutes` directly.
- **Stored scalars refresh in a background job, a few seconds late.**
  Results no longer recompute TCC and commit counts/statuses in the
  request. Each result's 50–68 queries were redone 30+ times a minute
  on one commit during a run.
  - **How:** `TestInstance` and `Submission` after_commit callbacks call
    `Commit.mark_scalars_stale(commit_id, tcc_ids:)`. That sets
    `test_case_commits.needs_refresh` and `commits.scalars_dirty`, and
    enqueues [`CommitRefreshJob`](app/jobs/commit_refresh_job.rb), 5s
    later, only when the commit's flag flips.
  - **The job** clears the flags *before* reading, so nothing committed
    in between is lost. It refreshes the flagged TCCs, then the commit
    (whose `before_save :update_scalars` counts their statuses), then CI
    satisfaction. On an error it puts the flags back. A `stale_scalars`
    recurring task re-enqueues any commit left flagged.
  - **What lags:** stored counts (index meta line, test-case history,
    the TCC statuses behind the digest's problem-test lists), by up to
    ~5s. Matrices, rings and pills read
    `test_instances` directly and don't.
  - **In tests:** `config.x.defer_scalar_refresh` is false, so the
    refresh runs inline (`perform_now`). `spec/jobs/commit_refresh_job_spec.rb`
    covers the deferred path.
  - **Don't call `update_and_save_scalars` / `update_scalars` from a
    request path.** Flag them instead.
- **Submission destroy flags TCC + Commit scalars in a specific
  order.** `Submission` carries `before_destroy
  :remember_affected_tcc_ids, prepend: true` (the `prepend` is
  load-bearing — without it the capture fires AFTER the
  `dependent: :destroy` cascade and the through-association is
  already empty). `after_commit :update_commit` then flags the
  captured TCCs for CommitRefreshJob, which refreshes them before
  the commit — order matters since the commit's counts read TCC
  statuses. Don't
  re-add `dependent: :destroy` to associations under Submission
  without thinking about whether the capture needs extending.
  And don't write `self.status ||= :untested` in any
  scalar-recompute method — `||=` won't reset a previously-set
  status; use `self.status = :untested` then override based on
  outcomes.
- **User destroy cascades all the way down.** `User has_many
  :computers, dependent: :destroy`, which chains through
  computers → submissions → test_instances → instance_inlists →
  inlist_data. Belt-and-suspenders: `computers.user_id` carries a
  real FK with `ON DELETE CASCADE`, so even a callback-bypassing
  `User.where(id: X).delete_all` keeps the table consistent. The
  Submission scalar-refresh cascade above fires once per
  destroyed submission during this walk, so a heavy user can
  produce thousands of after_commit invocations — slow but
  correct. See [`spec/models/user_destroy_cascade_spec.rb`](spec/models/user_destroy_cascade_spec.rb).
- **Two proxy layers hide the real client IP: Cloudflare in front of
  Railway.** Neither is in Rails' default trusted-proxy list, so
  `request.remote_ip` (and Rack's raw `req.ip`) resolves to a proxy
  address unless both ranges are trusted. Railway's edge is the RFC 6598
  carrier-grade NAT range (`100.64.0.0/10`); Cloudflare fronts
  `testhub.mesastar.org` and its edge lands in published ranges like
  `162.158.0.0/15` and `172.64.0.0/13`. The hop chain at Rails is
  `REMOTE_ADDR = Railway 100.64 proxy`, `X-Forwarded-For = "<real client>,
  <Cloudflare edge>"`. `config/application.rb` trusts BOTH (Railway's
  single CIDR plus `CLOUDFLARE_PROXY_RANGES`, the published
  https://www.cloudflare.com/ips/ list) via
  `config.action_dispatch.trusted_proxies`, so `ActionDispatch::RemoteIp`
  strips both hops and recovers the real client. Trusting only Railway
  (the original fix) left remote_ip stuck on a Cloudflare edge IP — the
  same throttle/blocklist breakage, one layer up. rack-attack
  ([`config/initializers/rack_attack.rb`](config/initializers/rack_attack.rb))
  keys every throttle + the IP-range blocklist off a `Request#remote_ip`
  override (`env["action_dispatch.remote_ip"]`), NOT `req.ip` — using
  `req.ip` silently bucketed all anonymous traffic into a few proxy IPs
  and made the `47.79.*`/`159.138.*`/… scraper blocklist dead. If
  Cloudflare ever rotates its published ranges, update
  `CLOUDFLARE_PROXY_RANGES`. Regression coverage:
  [`spec/requests/rack_attack_client_ip_spec.rb`](spec/requests/rack_attack_client_ip_spec.rb).
  (Secondary, not yet addressed: rack-attack counters live in
  `:memory_store`, so throttle state is per-process and resets on
  deploy; and `Commit#show` is excluded from lograge, so the heaviest
  page is invisible in production request logs.)
- **Checksum mismatches are judged within comparison groups, not
  per TCC.** [`ChecksumComparison`](app/services/checksum_comparison.rb)
  only compares passing instances with a real checksum that ran the
  same number of inlists (`test_instances.inlist_count`, set at
  ingest — never trust `run_optional` for this) on the same toolchain
  class (MESA SDK vs. not; SDK *versions* pool together) at the same
  `resolution_factor`: convergence runs are compared only with runs at
  the same factor (`ChecksumComparison.factor_key`; nil ≡ 1). FPE-checking
  runs and the all-zeros `.ignore_checksum` placeholder are excluded. The plurality checksum
  by distinct computer is the consensus; only instances off it get
  the cell-level `checksum` flag (a tie flags everyone).
  `test_case_commits.checksum_count` stores the largest distinct
  count within any group, so `> 1` still means "mismatch". Stored
  counts only refresh on submission — after changing the rules, run
  `rake checksums:recompute`. `Commit#status` ranks uniform failures
  (1) above mixed (3), matching `CommitState` and the mailer.
- **Failure modes have their own colors and buckets (#107).**
  `CommitState` classifies each test worst-first as `:fail` (fails
  everywhere it ran) → `:mixed` (pass/fail split) → `:fpe` (every
  failure was a trapped floating-point exception, `failure_type:
  'fpe'`, cell flag `fpe_failure`) → `:checksum` (passing, but some
  cell disagrees with its comparison group) → pending/pass. Colors:
  danger red, warning amber, `--color-fpe` magenta,
  `--color-checksum` violet (blue `info` stays "pending"). The hero
  tiles and index chips count *tests* (`tests[:fpe_tests]`,
  `tests[:checksum_tests]`), not cells. `flags[:fpe]` means only
  "FPE checks were on" — informational like `inlists_full`, never a
  warning. Stored TCC/Commit statuses still say failing/mixed for
  FPE failures; the split is view-level. Until MESA reports
  `failure_type: 'fpe'`, FPE failures are mostly *inferred*:
  `TestInstance.fpe_failure_kind` returns `:likely` when a run failed
  with FPE checks on and the same computer passed the same test on the
  same commit with them off (flag `fpe_likely`; the digest mirrors it
  in SQL). A lone FPE-on failure with no such rerun stays an ordinary
  failure.
- **A matrix cell is one of six states: untested, pending, pass, mixed,
  FPE fail, fail.** Pending is a promise, and only a claim makes one.
  - **Mixed (amber, `~`) means one computer's repeat runs in the *same*
    comparison pool disagree on pass/fail** (`CommitState#_cell_for`,
    `_same_config_disagreement?`). The test then counts as mixed, even
    with one computer. A pass and a failure in different pools (FPE on
    vs. off, default vs. full) stay `:fail`. The popover tallies the runs
    and lists each one's environment, emphasizing fields that differ.
  `CommitState#_unrun_cell_status` marks a built computer's missing
  result `:pending` only while that computer holds an open claim on the
  test. Otherwise it's `:not_run`, whichever client the computer uses.
  - **Build failures look the same as untested at cell level.** A failed
    build (`:no_build`) renders identically: the build failure is a fact
    about the computer (column summary, build banners), not the test.
  - **Checksum ≠ and full-inlists are overlays, not states.** They're
    comparisons between runs, drawn on passing cells.
  - **Why:** before this, a build report alone made every unreported
    test pending. Corvus's build plus two claimed tests showed ~100
    pending tests in Oct 2026. Older clients that never claim now show
    untested until each result lands.
  - A pending cell's popover, and the test-on-commit page's "In progress"
    strip, show when the claim was made, when it expires, and the run's
    environment (`Claim#environment_label`: SDK, compiler, threads, …),
    as reported with the claim.
  - **Test categories (chips and hero tiles):**
    - *Passing:* every submitted result passed, even if other computers
      are untested or pending.
    - *Pending:* inclusive. Any test still claimed by some computer,
      whatever others reported, including a claim from a computer with
      no submissions here yet and so no matrix column.
    - *Untested:* no results anywhere and no open claims.
  - **"All passing" (`:all_pass`) means every test has a passing result**
    and none failed. Some passed with the rest untested and unclaimed is
    `:partial`, whose pill reads e.g. "104/107 passing". Before this,
    one passing test made a commit "all passing" once untested tests
    stopped counting as pending.
  - The hero subway map's stations use the index's
    `commit_status_ring` (arcs per result kind, dashed gap for
    unreported tests), not a single color.
  - **A computer with open claims but no submissions yet** (a whole-suite
    run claims every test up front and submits once at the end) still
    gets a matrix column (pending where claimed, untested elsewhere) and
    a Computers card reading "Testing in progress" or "Build in
    progress". It's neither built nor failed
    (`CommitState#_in_progress_computers`). Tests status `:pending`
    renders as a blue "Pending" pill, not "Untested".
  - The computer summary reads "N ok · M untested". The morning digest
    words its pills like `test_status_pill` (Untested / Pending /
    "104/107 passing" / N failing …), from the same CommitState.
- **The commit matrix draws columns, not computers.**
  `CommitState#matrix_columns` gives a computer one column per
  comparison pool it has runs in (LLNL_Dane default + full, delorean
  with/without FPE checks, and one pool per convergence factor, e.g.
  `:"converge_0.5"` drawn as "×0.5"; order and labels come from
  `CommitState.pool_sort_key` / `.pool_label`), and `#column_matrix`
  builds each cell from
  only that pool's runs (`:not_in_pool` when it didn't run a test that
  way; `runs` counts repeat submissions for the badge). Popover keys
  are `"<test_id>-<column key>"` (column key = computer id when
  unsplit) and list every run behind the cell. `test_computer_matrix`
  stays per-computer and still feeds summaries, filters, and statuses.
- **Per-inlist results live in `TestCaseCommit#inlist_breakdown`.**
  Multi-inlist tests get an inlist switch on the test-on-commit page
  (`inlist_view_controller.js`) swapping in one table per inlist,
  including the test-specific `inlist_data` columns.
- **One TestCaseCommit per (commit, test case), enforced by a unique
  index.** There wasn't one until Sept 2026: two sync jobs populating
  the same commit at once each inserted a full set (e87d3be got 214
  for 107 tests), and the matrix read the empty copy, so results
  showed under the wrong computers or not at all. Creation paths now
  skip conflicts (`insert_all … unique_by`, `create_or_find_by!`);
  don't add a TCC-creating path that checks-then-inserts without one.
- **One submission row = one build report or one test result.** A
  combined (`entire`) submission is split on arrival
  (`SubmissionsController#create_split`) into a build row (`empty`,
  carrying `compiled`) plus one row per test, all in one transaction.
  Each row's after_commit refresh is skipped via
  `Submission#skip_scalar_refresh`, and every touched TCC is flagged
  once at the end (see the scalar-refresh bullet above). So
  `entire: true` rows only exist from before Oct 2026, and every result
  can be deleted on its own.
  - **Fingerprints:** clients may send a top-level `fingerprints` hash
    (`"build"` / `"<module>/<test>"` → a hash of `build.log` /
    `testhub.yml`). A result whose fingerprint this computer already has
    on this commit is skipped but still answered 201, so retries and
    head-node re-uploads are safe. There's a partial unique index on
    `[computer_id, commit_id, fingerprint]`; a concurrent duplicate
    retries once.
  - Fingerprints live outside the instance hashes because instances are
    built straight from their params (`permit!`), so an unknown key would
    make an older server reject the submission.
- **Client API auth is two-track: per-computer API key or email +
  password.** `ApiKeyAuthentication` (included in
  ApplicationController) reads `Authorization: Bearer`. No key means
  the legacy credential path runs unchanged. A key is judged alone:
  an unknown key is a 401 even when a valid password rides along, so
  revoking a key really cuts the machine off. Only a SHA-256 digest
  is stored (`computers.api_key_digest`). The plaintext is rendered
  once by `computers#create_api_key` and never put in the flash. Don't
  add a client endpoint that checks only passwords. See
  [`docs/api-keys.md`](docs/api-keys.md).
- **The submission API is exempt from the per-IP throttles.** The
  test client authenticates with `submitter[:email]` +
  `submitter[:password]` in the JSON body (bcrypt-verified in
  `SubmissionsController#submission_authenticated?`), NOT a browser
  session — so the `safelist('allow authenticated users')` (which
  checks `req.session[:user_id]`) never fires for it. A computer
  running the MESA suite POSTs one result per test case (hundreds in
  a burst from one IP), which used to blow past the generic `req/ip`
  (100/5min) and `api/ip` (100/10min) throttles and return 429s.
  `rack_attack.rb` now matches any `/submissions`-prefixed path with
  `SUBMISSION_PATH` (which also covers `/api/v1/` — claims burst
  the same way — and `/check_computer`, which `mesa_test` calls
  before every `test`/`submit`; a 429 there made the client exit
  before submitting, so results vanished silently), excludes it from both generic throttles, and
  gives it a generous `submissions/ip` backstop (`SUBMISSION_LIMIT =
  1000` / 5min) that exists only to bound a pathological flood — the
  real access control is the credential + computer-ownership check in
  the controller. Bump `SUBMISSION_LIMIT` if a large NAT'd cluster
  ever trips it. Requests carrying a valid API key are safelisted
  outright. Regression coverage in
  [`spec/requests/rack_attack_client_ip_spec.rb`](spec/requests/rack_attack_client_ip_spec.rb)
  — the test env's cache is `:null_store`, so that spec swaps in a
  `MemoryStore`; without it no throttle ever fires in tests.

## Development commands

### Setup
- `bundle install` — Ruby gems
- `yarn install` — JS deps (Node 18.x, Yarn 1.22.x)
- `bundle exec rails db:setup` — Postgres in all environments

### Run
- `bundle exec rails server` — development server
- Local DB is `development` (Postgres on `localhost:5432`). Most recent
  prod snapshot has been restored to it.

### Test
- `bundle exec rspec` — full suite. **Aim for green on every commit to
  feature branches.**
- `bundle exec rspec spec/requests/auth_spec.rb` — single file.
- CI runs the same command on push + PR via `.github/workflows/test.yml`.
- Request specs render the layout, so they need a built
  `tailwind.css`: run `bin/rails tailwindcss:build` first, or ~44 of
  them fail with `The asset "tailwind.css" is not present`. If macOS
  kills the Tailwind binary (exit 137 / SIGKILL), re-sign it ad hoc:
  `codesign --force -s - $(bundle exec ruby -e 'print Gem::Specification.find { _1.name.start_with?("tailwindcss-ruby") }.gem_dir')/exe/*/tailwindcss`.

### Database
- `bundle exec rails db:migrate`
- `bundle exec rails db:reset` — drop, create, migrate, seed
- `bundle exec rake db:pull_prod` — sync local dev DB from Railway
  production. Reads `DATABASE_PUBLIC_URL` from `railway variables`
  (`-s Postgres` by default; override with `RAILWAY_DB_SERVICE`),
  dumps via `pg_dump -Fc`, drops + recreates the local
  `development` DB, restores, and runs migrations. Refuses to run
  outside `RAILS_ENV=development`. Override the source URL with
  `PROD_DATABASE_URL=...` if you don't have the Railway CLI; skip
  the confirmation prompt with `OVERWRITE=1`. Defined in
  [`lib/tasks/db_pull_prod.rake`](lib/tasks/db_pull_prod.rake).
  (Local Postgres is via Postgres.app at
  `/Applications/Postgres.app/Contents/Versions/18/bin/`. Match
  the local major version to Railway's — `pg_dump` refuses to read
  a server newer than itself. Railway is currently on **Postgres
  18**; if it bumps to 19, the local install needs to follow.
  Postgres.app supports multiple major versions side-by-side, so
  the upgrade is `Download → Stop old server → Start new server`.
  If the GUI Stop button leaves a phantom postmaster running
  against a now-deleted binary, signal the PID directly:
  `kill -INT $(lsof -i :5432 -t | head -1)`. The `pg` gem links
  against one Postgres.app version's `libpq`; after switching
  versions, Rails fails with "Library not loaded: …/Versions/NN/lib/
  libpq.5.dylib" until you rebuild it with that version's `bin` first
  on `PATH` (`gem pristine` ignores `-- --with-pg-config=…`, so the
  build only finds `pg_config` through `PATH`):
  `PATH="/Applications/Postgres.app/Contents/Versions/18/bin:$PATH" gem pristine pg --version <locked version>`.
  Use rbenv's `gem` (`~/.rbenv/shims/gem`) if the shell hasn't run
  `rbenv init`.)

### Custom Rake tasks (in `lib/tasks/`)
- `morning_mailer:daily` — daily mesa-developers digest (production
  fires it via the `MorningMailerJob` recurring task instead)
- `commits:reparse_ci_flags` — re-read every commit's `[ci ...]`
  directives after a parser change (e.g. `[ci converge 0.5]`'s factor)
- `claims:sweep` — expire stale pending claims (production runs
  `ClaimSweeperJob` every 5 min via Solid Queue)
- `dev:client_fixture:{setup,report,teardown}` — throwaway user /
  computer / commit in the dev DB for driving a local `mesa_test`
  end to end (development only; see `docs/dispatcher-and-claims.md`)
- `github_statuses:post` (`SHA=` / `BRANCH=`, `FORCE=1`) and
  `github_statuses:heads` (`DAYS=30`) — post GitHub commit statuses by
  hand (needs `GITHUB_STATUSES_ENABLED=1`)
- `db:pull_prod` — sync local dev DB from Railway production
- `update_pulls` — **dead**: calls `Commit.api_update_pulls`, which no
  longer exists, and the `commits.pull_request` column it fed is never
  written. Remove or replace it if PR awareness is ever added (see the
  roadmap's GitHub-status entry).
- `compute_delays`
- `cleanup_orphaned_commits`

## Architecture

### Core models
- **Commit** — Git commits from the MESA repo
- **Branch**, **BranchMembership** — branches and the join table
- **TestCase** — a single test that can run
- **TestCaseCommit** — aggregate test-case state per commit
- **TestInstance** — one execution of a test case on a specific commit + computer
- **TestDatum**, **InlistDatum**, **InstanceInlist** — per-instance metric data
- **Computer** — machines that run tests
- **Submission** — a batch of test instances from a computer
- **User** — operator of one or more computers; some are admins

### Data flow
1. GitHub webhooks (`GithubWebhooksController`) ingest commits.
2. Test clients POST results to `SubmissionsController#create` (JSON).
3. Web UI (`CommitsController`, `TestCasesController`,
   `TestCaseCommitsController`) reads from the DB.

### GitHub integration
- `octokit` for the API, `faraday-http-cache` for caching, `faraday-retry`
  for transient-error resilience.
- `GIT_TOKEN` env var = classic personal access token on the
  `MESA-testhub` bot account, scoped to **`repo:status` only** (Dec
  2026). Every read the hub makes is of the public repo and needs no
  scope; `repo:status`, plus the account's Write role on `MESAHub/mesa`,
  covers posting commit statuses. Don't widen it without a reason: the
  account has Write, so a broader scope would let the token push code.
- Hard-coded to `MESAHub/mesa`.
- Posts `testhub/build` and `testhub/tests` commit statuses back to
  GitHub (`GithubStatus` rules, `GithubStatusJob`) when
  `GITHUB_STATUSES_ENABLED=1`. See
  [`docs/github-status.md`](docs/github-status.md).

## Conventions

- **Branches**: kebab-case, prefix by purpose: `tests/`, `rails-upgrade`,
  `perf-`, `frontend-`, `fix-`, `feature-`.
- **Doc-only changes can go straight to `master`.** Updating a Markdown
  file, fixing a typo in a comment, bumping a docs link — no PR
  ceremony required. Just commit and push. Save the branch + PR
  workflow for anything that touches application code, tests, or
  schema.
- **Commits**: short imperative subject, present-tense verb. Match style of
  existing `git log` (e.g., "Restrict most pages to logged-in users to
  reduce traffic"). Body when the *why* needs explanation.
- **No Co-Authored-By trailers** in commits unless explicitly requested.
- **Never commit precompiled assets** (`public/assets/`). Sprockets does this
  at deploy time.
- **Never commit DB dumps**. They get UUID-style names and slip through;
  `.dump` is gitignored.

## Environment variables

Production (Railway service):
- `RAILS_ENV`, `RACK_ENV` = `production`
- `RAILS_LOG_TO_STDOUT`, `RAILS_SERVE_STATIC_FILES` = `enabled`
- `SECRET_KEY_BASE` — random, regenerate with `bundle exec rails secret`
- `DATABASE_URL` — reference to Railway Postgres service
- `GIT_TOKEN`, `GITHUB_WEBHOOK_SECRET` — GitHub API + webhook
  (`GIT_USERNAME` is also set but nothing in the code reads it)
- `GITHUB_STATUSES_ENABLED` = `1` to post commit statuses to GitHub
  (off when unset; [`docs/github-status.md`](docs/github-status.md))
- `RESEND_API_KEY` — outbound mail via Resend's HTTPS API (Railway
  blocks outbound SMTP; see
  [`app/mailers/application_mailer.rb`](app/mailers/application_mailer.rb))
- `DISABLE_SPRING` = `1` — Spring binstubs are present but must not run in
  production
- `MISE_RUBY_COMPILE` = `false` (optional) — skip from-source Ruby build
  on Railway

## Quick gotchas

- Spring is in the dev Gemfile and writes binstubs. Production runs Spring
  by accident if invoked through `bin/rails` without `DISABLE_SPRING`.
- Mail goes through the `resend` gem's ActionMailer adapter, not SMTP.
  `Resend.api_key` is set globally — the gem ignores per-delivery
  `resend_settings`.
- `app/mailers/morning_mailer.rb` hardcodes `testhub.mesastar.org` as the
  production link host on purpose — it's the canonical domain and now
  resolves to Railway.

## When in doubt

- Pull `docs/roadmap.md` to see what phase is active and whether the work
  in question belongs to that phase or a different one.
- Don't write tests for code that isn't on the active branch's critical
  path. The test foundation is intentionally small.
- Don't mix the upgrade with frontend changes. One axis of change per
  branch.
