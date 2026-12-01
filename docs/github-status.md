# GitHub commit statuses

The testhub reports two statuses on each MESA commit it tests. A PR
shows its head commit's statuses in the checks box beside the merge
button, next to MESA's GitHub Actions checks, so reviewers can see
whether a PR is ready to merge as far as testing goes. This is
dispatcher Phase F
([`dispatcher-and-claims.md`](dispatcher-and-claims.md)). The
decisions behind it are recorded in the roadmap's backlog entry
([`roadmap.md`](roadmap.md)).

## How GitHub statuses work

- GitHub attaches statuses to a commit SHA, not to a PR. A PR shows the
  statuses of its current head commit, so each push starts over with a
  fresh set.
- A status has a **context** (its name), a **state** (`pending`,
  `success`, `failure` or `error`), a description of up to 140
  characters, and a link (`target_url`). Posting the same context again
  replaces what the PR shows.
- The testhub uses the plain Commit Statuses API, not the Checks API,
  because Checks need a GitHub App. Statuses are posted with
  `GIT_TOKEN`, so they show as posted by its account (`MESA-testhub`).
  Two things are needed:
  - the token's **`repo:status`** scope, which is its only scope (every
    read the hub makes is of the public repo and needs none);
  - the **Write** role for `MESA-testhub` on `MESAHub/mesa`. Without
    it, GitHub answers status posts with 404.
- These statuses are advisory. MESA maintainers can make either one
  "required" in `main`'s branch protection, and GitHub then blocks
  merging until it's green.

## The two statuses

Rules live in [`app/services/github_status.rb`](../app/services/github_status.rb).

**`testhub/build`**
- **success:** at least one computer built the commit and none failed.
  A computer that submitted test results counts as built, because
  per-test clients never send a build flag.
- **failure:** some computer and toolchain (platform, SDK, math
  backend, compiler and version) only ever failed to build. A computer
  that fails with one SDK and builds with another has a real failure.
  A failed build that the same computer and toolchain later built
  successfully (a retry) doesn't count.
- **pending:** no build reported yet.

**`testhub/tests`**
- **success:** both of these hold:
  - One computer has run every test on the commit with full inlists.
    If the commit asks for `[ci fpe]` or `[ci converge]`, one computer
    (not necessarily the same one) has also run every test in that
    mode. This is the same single-computer coverage rule as the
    `*_satisfied_at` columns (`Commit#ci_coverage`).
  - No matrix cell on any computer is a failure.
- **failure:** any cell is `:fail`. FPE failures count. A `:mixed` cell
  doesn't: that's one computer's repeat runs of a test in the *same*
  configuration disagreeing, which almost always means a spurious
  failure got re-run. A pass in one configuration next to a failure in
  another is `:fail`, as in the matrix (`CommitState#_cell_for`).
  Checksum disagreements are informational and don't affect the status.
- **pending:** otherwise. The description says what's missing, such as
  `full inlists 412/530 (tycho)` or `waiting for a [ci fpe] run`.

`[ci skip]` commits get no statuses. PRs from forks get none either,
because the testhub only syncs branches pushed to `MESAHub/mesa`.
Maintainers re-push forked PRs as internal branches anyway.

## When statuses are posted

[`GithubStatusJob`](../app/jobs/github_status_job.rb) computes and
posts them. It's enqueued:
- **After `CommitRefreshJob`.** That job already runs a few seconds
  after a burst of results settles, so a busy run costs one status
  check per burst, not one per result.
- **After `BranchSyncJob` moves a branch head on a push.** A new PR
  head shows `pending` right away instead of nothing.

The job posts a context only when its state or description differs from
the last one posted, which is stored in `github_commit_statuses`. GitHub
keeps every status ever posted, capped at 1,000 per SHA and context.
Network errors, 5xx responses and rate limits are retried. Other 4xx
errors (a SHA GitHub doesn't know after a force-push, a bad token) are
logged and dropped. Links point at the commit page on the branch the
commit heads, falling back to `main`.

## Turning it on and off

It's off unless `GITHUB_STATUSES_ENABLED=1` is set on the Railway
service (`config.x.github_statuses`). With the variable unset, nothing
is enqueued or posted.

To turn it on:
1. Deploy, which runs the `github_commit_statuses` migration the same
   way as previous migrations.
2. Set `GITHUB_STATUSES_ENABLED=1` on the `MESATestHub` service in
   Railway. The service redeploys.
3. Optionally, post statuses for recent branch heads right away instead
   of waiting for the next push or result. Run this on the service
   (e.g. `railway ssh`), not locally:

   ```bash
   bundle exec rake github_statuses:heads           # heads committed in the last 30 days
   bundle exec rake github_statuses:post BRANCH=x   # one branch's head
   bundle exec rake github_statuses:post SHA=abc1234 FORCE=1
   ```

To turn it off, unset the variable. Statuses already on GitHub stay
there.
