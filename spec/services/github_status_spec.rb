require 'rails_helper'

# The rules behind the testhub/build and testhub/tests GitHub statuses
# (docs/github-status.md).
RSpec.describe GithubStatus do
  let(:commit) { create(:commit) }
  let(:test_cases) { %w[pisn wd_aic].map { |n| create(:test_case, name: n, module: 'star') } }
  let!(:tccs) { test_cases.map { |tc| create(:test_case_commit, commit: commit, test_case: tc) } }
  let(:alpha) { create(:computer, name: 'alpha') }
  let(:beta)  { create(:computer, name: 'beta') }

  # One per-test submission, as current clients send them.
  def run!(tcc, on:, **attrs)
    sub = Submission.new(commit: commit, computer: on, entire: false, empty: false)
    sub.test_instances.build(attributes_for(:test_instance).merge(
      commit: commit, computer: on, test_case: tcc.test_case, **attrs
    ))
    sub.save!
  end

  def build!(on:, compiled:, **attrs)
    create(:submission, commit: commit, computer: on, compiled: compiled, entire: false, empty: true, **attrs)
  end

  def status(context)
    described_class.for(commit.reload).find { |s| s.context == context }
  end

  describe 'testhub/build' do
    it 'is pending until a build is reported' do
      expect(status(described_class::BUILD).state).to eq('pending')
    end

    it 'succeeds once a computer builds and none has failed' do
      build!(on: alpha, compiled: true)
      s = status(described_class::BUILD)
      expect(s.state).to eq('success')
      expect(s.description).to eq('Built on 1 computer')
    end

    it 'counts a computer that only sent test results as built' do
      run!(tccs[0], on: alpha)
      expect(status(described_class::BUILD).state).to eq('success')
    end

    it 'fails when any computer fails to build, even if another built' do
      build!(on: alpha, compiled: true)
      build!(on: beta, compiled: false)
      s = status(described_class::BUILD)
      expect(s.state).to eq('failure')
      expect(s.description).to eq('Build failed on beta')
    end

    it 'fails when a computer builds with one SDK and fails with another' do
      build!(on: alpha, compiled: true, sdk_version: '24.7.1')
      build!(on: alpha, compiled: false, sdk_version: '25.1.1')
      expect(status(described_class::BUILD).state).to eq('failure')
    end

    it 'forgives a failed build the same computer and toolchain later fixed' do
      build!(on: alpha, compiled: false)
      build!(on: alpha, compiled: true)
      expect(status(described_class::BUILD).state).to eq('success')
    end
  end

  describe 'testhub/tests' do
    it 'is pending, saying what it waits for, before any results' do
      s = status(described_class::TESTS)
      expect(s.state).to eq('pending')
      expect(s.description).to eq('No failures so far; waiting for a full inlists run')
    end

    it 'stays pending while only default (skip-optional) runs are in' do
      tccs.each { |tcc| run!(tcc, on: alpha) }
      expect(status(described_class::TESTS).state).to eq('pending')
    end

    it 'shows full-inlists progress for the closest computer' do
      run!(tccs[0], on: alpha, run_optional: true)
      expect(status(described_class::TESTS).description)
        .to eq('No failures so far; full inlists 1/2 (alpha)')
    end

    it 'does not pool full-inlists coverage across computers' do
      run!(tccs[0], on: alpha, run_optional: true)
      run!(tccs[1], on: beta, run_optional: true)
      expect(status(described_class::TESTS).state).to eq('pending')
    end

    it 'succeeds once one computer ran every test with full inlists and nothing failed' do
      tccs.each { |tcc| run!(tcc, on: alpha, run_optional: true) }
      run!(tccs[0], on: beta)
      s = status(described_class::TESTS)
      expect(s.state).to eq('success')
      expect(s.description).to eq('All 2 tests pass; full inlists on alpha')
    end

    it 'fails when any computer fails a test, even after a full passing run elsewhere' do
      tccs.each { |tcc| run!(tcc, on: alpha, run_optional: true) }
      run!(tccs[1], on: beta, passed: false, failure_type: 'run_checksum')
      s = status(described_class::TESTS)
      expect(s.state).to eq('failure')
      expect(s.description).to eq('1 test failing: wd_aic (beta)')
    end

    it 'names each failing test once, with every computer it failed on' do
      [alpha, beta].each do |computer|
        tccs.each { |tcc| run!(tcc, on: computer, passed: false, failure_type: 'run_checksum') }
      end
      expect(status(described_class::TESTS).description)
        .to eq('2 tests failing: pisn (alpha, beta), wd_aic (alpha, beta)')
    end

    it 'counts the tests left out of the description, not cells' do
      extra = %w[a_one b_two c_three].map { |n| create(:test_case, name: n, module: 'star') }
      extra.each do |tc|
        tcc = create(:test_case_commit, commit: commit, test_case: tc)
        run!(tcc, on: alpha, passed: false, failure_type: 'run_checksum')
        run!(tcc, on: beta, passed: false, failure_type: 'run_checksum')
      end
      run!(tccs[0], on: alpha, passed: false, failure_type: 'run_checksum')
      expect(status(described_class::TESTS).description)
        .to eq('4 tests failing: a_one (alpha, beta), b_two (alpha, beta), c_three (alpha, beta), +1 more')
    end

    it 'ignores a mixed cell: one computer re-ran a test in the same configuration and it passed' do
      tccs.each { |tcc| run!(tcc, on: alpha, run_optional: true) }
      run!(tccs[0], on: alpha, run_optional: true, passed: false, failure_type: 'run_checksum')
      expect(commit.reload.test_computer_matrix.dig(test_cases[0].id, alpha.id, :status)).to eq(:mixed)
      expect(status(described_class::TESTS).state).to eq('success')
    end

    it 'counts a failure in one configuration next to a pass in another' do
      tccs.each { |tcc| run!(tcc, on: alpha, run_optional: true) }
      run!(tccs[0], on: alpha, fpe_checks: true, passed: false, failure_type: 'run_checksum')
      expect(status(described_class::TESTS).state).to eq('failure')
    end

    it 'requires a [ci fpe] run of every test when the commit asks for one' do
      commit.update!(wants_fpe: true)
      tccs.each { |tcc| run!(tcc, on: alpha, run_optional: true) }
      s = status(described_class::TESTS)
      expect(s.state).to eq('pending')
      expect(s.description).to eq('No failures so far; waiting for a [ci fpe] run')

      tccs.each { |tcc| run!(tcc, on: beta, fpe_checks: true) }
      s = status(described_class::TESTS)
      expect(s.state).to eq('success')
      expect(s.description).to eq('All 2 tests pass; full inlists on alpha, [ci fpe] on beta')
    end

    it 'requires a [ci converge] run when the commit asks for one' do
      commit.update!(wants_converge: true)
      tccs.each { |tcc| run!(tcc, on: alpha, run_optional: true) }
      expect(status(described_class::TESTS).state).to eq('pending')

      tccs.each { |tcc| run!(tcc, on: alpha, resolution_factor: 0.5) }
      expect(status(described_class::TESTS).state).to eq('success')
    end

    it 'is pending on a commit with no test cases yet' do
      empty = create(:commit)
      s = described_class.for(empty).find { |x| x.context == described_class::TESTS }
      expect(s.state).to eq('pending')
      expect(s.description).to eq('No test cases on this commit yet')
    end

    it 'keeps descriptions within GitHub\'s 140 characters' do
      many = Array.new(8) { |i| create(:test_case, name: "a_very_long_test_case_name_#{i}", module: 'star') }
      many.each do |tc|
        tcc = create(:test_case_commit, commit: commit, test_case: tc)
        run!(tcc, on: alpha, passed: false, failure_type: 'run_checksum')
      end
      expect(status(described_class::TESTS).description.length).to be <= 140
    end
  end
end
