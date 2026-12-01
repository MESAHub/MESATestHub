# The last status GithubStatusJob posted to GitHub for one commit and
# one context (`testhub/build` or `testhub/tests`). Lets the job skip
# posts that wouldn't change anything. See docs/github-status.md.
class GithubCommitStatus < ApplicationRecord
  belongs_to :commit

  STATES = %w[pending success failure error].freeze

  validates :context, presence: true, uniqueness: { scope: :commit_id }
  validates :state, inclusion: { in: STATES }
  validates :description, presence: true
end
