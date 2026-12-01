# Posts a commit's testhub/build and testhub/tests statuses (GithubStatus)
# to MESAHub/mesa on GitHub, where a PR shows its head commit's statuses
# beside the merge button. See docs/github-status.md.
#
# Enqueued after CommitRefreshJob recomputes a commit (so a burst of
# results costs one run, a few seconds after it settles) and after a
# push moves a branch head (so a new PR head shows "pending" right
# away). Does nothing unless config.x.github_statuses is on.
#
# Each context is posted only when its state or description differs
# from the last one posted (GithubCommitStatus). GitHub keeps every
# status ever posted and caps them at 1,000 per commit and context, so
# re-posting the same thing would be wasted calls and, on a busy
# commit, could hit that cap.
class GithubStatusJob < ApplicationJob
  queue_as :default

  limits_concurrency to: 1, key: ->(commit_id, **) { "github_status_#{commit_id}" }, duration: 5.minutes

  # GitHub or network trouble: try again later. Anything else from
  # GitHub (a SHA it doesn't know after a force-push, a revoked token)
  # won't fix itself, so log it and move on. Order matters: Rails tries
  # the last-declared handler first, and TooManyRequests is a
  # ClientError that should retry, so retry_on comes after discard_on.
  discard_on Octokit::ClientError do |job, error|
    Rails.logger.warn("GithubStatusJob(#{job.arguments.first}) gave up: #{error.class}: #{error.message}")
  end
  retry_on Octokit::ServerError, Faraday::ConnectionFailed, Faraday::TimeoutError,
           Octokit::TooManyRequests, wait: :polynomially_longer, attempts: 5

  # Where status links point. Same canonical host as the morning digest.
  HOST = Rails.env.production? ? 'testhub.mesastar.org' : 'localhost:3000'
  PROTOCOL = Rails.env.production? ? 'https' : 'http'

  def self.enabled?
    Rails.configuration.x.github_statuses
  end

  # Enqueue unless the feature is off (keeps the queue clean when it is).
  def self.enqueue(commit_id)
    perform_later(commit_id) if commit_id && enabled?
  end

  # force: post every context even if it matches what was last posted
  # (rake github_statuses:post FORCE=1, e.g. after statuses were lost).
  def perform(commit_id, force: false)
    return unless self.class.enabled?

    commit = Commit.find_by(id: commit_id)
    return if commit.nil? || commit.ci_skip

    url = target_url(commit)
    GithubStatus.for(commit).each do |status|
      record = GithubCommitStatus.find_or_initialize_by(commit_id: commit.id, context: status.context)
      next if !force && record.persisted? &&
              record.state == status.state && record.description == status.description

      Commit.api.create_status(Commit.repo_path, commit.sha, status.state,
                               context: status.context, description: status.description,
                               target_url: url)
      record.update!(state: status.state, description: status.description, posted_at: Time.current)
    end
  end

  private

  # The commit's page. Commit URLs name a branch; prefer one this commit
  # heads (a PR's branch), then main, then any.
  def target_url(commit)
    branches = commit.branches.to_a
    branch = branches.find { |b| b.head_id == commit.id && b.name != 'main' } ||
             branches.find { |b| b.name == 'main' } ||
             branches.min_by(&:name)
    return nil unless branch

    Rails.application.routes.url_helpers.commit_url(
      branch: branch.name, sha: commit.short_sha, host: HOST, protocol: PROTOCOL
    )
  end
end
