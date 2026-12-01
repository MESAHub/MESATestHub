# The last status the testhub posted to GitHub for each (commit,
# context), so GithubStatusJob posts only when a state or description
# actually changes. See docs/github-status.md.
class CreateGithubCommitStatuses < ActiveRecord::Migration[8.0]
  def change
    create_table :github_commit_statuses do |t|
      t.references :commit, null: false, foreign_key: { on_delete: :cascade }, index: false
      t.string :context, null: false
      t.string :state, null: false
      t.string :description, null: false
      t.datetime :posted_at, null: false
      t.timestamps
    end
    add_index :github_commit_statuses, %i[commit_id context], unique: true
  end
end
