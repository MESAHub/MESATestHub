# Post testhub/build and testhub/tests statuses to GitHub by hand
# (docs/github-status.md). Normally GithubStatusJob does this on its own
# after results and pushes; these are for switching the feature on,
# catching up after an outage, or checking one commit. Both run inline
# and need GITHUB_STATUSES_ENABLED=1, like the job.
#
#   bundle exec rake github_statuses:post SHA=abc1234           # one commit
#   bundle exec rake github_statuses:post BRANCH=my-feature     # a branch's head
#   bundle exec rake github_statuses:post SHA=abc1234 FORCE=1   # re-post unchanged
#   bundle exec rake github_statuses:heads                      # heads pushed in the last 30 days
#   bundle exec rake github_statuses:heads DAYS=90
namespace :github_statuses do
  def github_statuses_enabled!
    return if GithubStatusJob.enabled?

    abort 'GitHub statuses are off. Set GITHUB_STATUSES_ENABLED=1 to post them.'
  end

  def report_github_statuses(commit)
    commit.github_commit_statuses.reload.order(:context).each do |s|
      puts "  #{s.context}: #{s.state} - #{s.description}"
    end
  end

  desc 'Post GitHub statuses for one commit (SHA=...) or a branch head (BRANCH=...).'
  task post: :environment do
    github_statuses_enabled!
    commit =
      if ENV['SHA'].present? then Commit.parse_sha(ENV['SHA'])
      elsif ENV['BRANCH'].present? then Branch.named(ENV['BRANCH'])&.get_head
      end
    abort 'Give SHA=<sha> or BRANCH=<name> for a commit the testhub knows.' unless commit

    GithubStatusJob.perform_now(commit.id, force: ENV['FORCE'] == '1')
    puts "#{commit.short_sha}:"
    report_github_statuses(commit)
  end

  desc 'Post GitHub statuses for every branch head committed in the last DAYS (default 30) days.'
  task heads: :environment do
    github_statuses_enabled!
    since = ENV.fetch('DAYS', '30').to_i.days.ago
    heads = Commit.where(id: Branch.where.not(head_id: nil).select(:head_id))
                  .where('commit_time >= ?', since)
    heads.find_each do |commit|
      GithubStatusJob.perform_now(commit.id, force: ENV['FORCE'] == '1')
      puts "#{commit.short_sha}:"
      report_github_statuses(commit)
    end
  end
end
