require 'rails_helper'

RSpec.describe GithubStatusJob do
  include ActiveJob::TestHelper

  let(:client) { instance_double(Octokit::Client, create_status: {}) }
  let(:branch) { create(:branch, name: 'my-feature') }
  let(:commit) { create(:commit) }

  around do |example|
    Rails.configuration.x.github_statuses = true
    example.run
  ensure
    Rails.configuration.x.github_statuses = false
  end

  before do
    allow(Commit).to receive(:api).and_return(client)
    create(:branch_membership, branch: branch, commit: commit)
    branch.update!(head_id: commit.id)
  end

  it 'posts both statuses, linking to the commit page on the branch it heads' do
    described_class.perform_now(commit.id)

    expect(client).to have_received(:create_status).twice
    expect(client).to have_received(:create_status).with(
      'MESAHub/mesa', commit.sha, 'pending',
      context: 'testhub/build', description: 'Waiting for a build report',
      target_url: "http://localhost:3000/my-feature/commits/#{commit.short_sha}"
    )
    expect(commit.github_commit_statuses.pluck(:context, :state))
      .to contain_exactly(%w[testhub/build pending], %w[testhub/tests pending])
  end

  it 'posts only the contexts whose state or description changed' do
    described_class.perform_now(commit.id)
    create(:submission, commit: commit, compiled: true)
    described_class.perform_now(commit.id)

    expect(client).to have_received(:create_status).exactly(3).times
    expect(client).to have_received(:create_status)
      .with('MESAHub/mesa', commit.sha, 'success', hash_including(context: 'testhub/build'))
  end

  it 're-posts unchanged statuses when forced' do
    described_class.perform_now(commit.id)
    described_class.perform_now(commit.id, force: true)
    expect(client).to have_received(:create_status).exactly(4).times
  end

  it 'posts nothing for a [ci skip] commit' do
    commit.update!(ci_skip: true)
    described_class.perform_now(commit.id)
    expect(client).not_to have_received(:create_status)
  end

  it 'posts nothing while the feature is off' do
    Rails.configuration.x.github_statuses = false
    described_class.perform_now(commit.id)
    expect(client).not_to have_received(:create_status)
  end

  it 'gives up quietly on a SHA GitHub rejects, without recording a post' do
    allow(client).to receive(:create_status).and_raise(Octokit::UnprocessableEntity)
    expect { described_class.perform_now(commit.id) }.not_to raise_error
    expect(commit.github_commit_statuses).to be_empty
  end

  it 'retries when GitHub rate-limits it' do
    allow(client).to receive(:create_status).and_raise(Octokit::TooManyRequests)
    described_class.perform_now(commit.id)
    expect(enqueued_jobs.count { |j| j['job_class'] == 'GithubStatusJob' }).to eq(1)
  end

  describe '.enqueue' do
    it 'enqueues when on' do
      expect { described_class.enqueue(commit.id) }.to have_enqueued_job(described_class).with(commit.id)
    end

    it 'does nothing when off' do
      Rails.configuration.x.github_statuses = false
      expect { described_class.enqueue(commit.id) }.not_to have_enqueued_job(described_class)
    end
  end

  it 'is enqueued after CommitRefreshJob recomputes a commit' do
    expect { CommitRefreshJob.perform_now(commit.id) }
      .to have_enqueued_job(described_class).with(commit.id)
  end
end
