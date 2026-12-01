# The GitHub commit statuses the testhub reports for a commit, computed
# from its results. GithubStatusJob posts them; this class only decides
# what they say. See docs/github-status.md for the rules and why.
#
#   testhub/build  success: at least one build reported and none failed
#                  failure: some computer + toolchain only ever failed
#                  pending: no build reported yet
#
#   testhub/tests  success: one computer ran every test with full
#                           inlists (plus any [ci fpe] / [ci converge]
#                           mode the commit asks for), and no test
#                           failed on any computer
#                  failure: a test failed on some computer
#                  pending: otherwise, saying what's still missing
#
# A matrix cell that is :mixed (one computer's repeat runs of a test in
# one configuration disagree) is not a failure: that's almost always a
# spurious failure that got re-run. A pass in one configuration and a
# failure in another is still a failure, as the matrix already treats
# it (CommitState#_cell_for).
class GithubStatus
  BUILD = 'testhub/build'.freeze
  TESTS = 'testhub/tests'.freeze
  CONTEXTS = [BUILD, TESTS].freeze

  # GitHub's limit on a status description.
  MAX_DESCRIPTION = 140

  Status = Struct.new(:context, :state, :description, keyword_init: true)

  # What each always-or-requested run mode is called in descriptions.
  MODE_LABELS = { full_inlists: 'full inlists', fpe: '[ci fpe]', converge: '[ci converge]' }.freeze

  def self.for(commit)
    new(commit).statuses
  end

  def initialize(commit)
    @commit = commit
  end

  def statuses
    [build_status, tests_status]
  end

  def build_status
    failed = failed_builds
    if failed.any?
      return status(BUILD, 'failure', "Build failed on #{name_list(failed)}")
    end

    built = built_computer_ids
    return status(BUILD, 'pending', 'Waiting for a build report') if built.empty?

    status(BUILD, 'success', "Built on #{pluralize(built.size, 'computer')}")
  end

  def tests_status
    failures = failing_tests
    if failures.any?
      shown = failures.first(3).map { |name, computers| "#{name} (#{computers.join(', ')})" }
      more = failures.size > 3 ? ", +#{failures.size - 3} more" : ''
      return status(TESTS, 'failure',
                    "#{pluralize(failures.size, 'test')} failing: #{shown.join(', ')}#{more}")
    end

    total = @commit.test_case_commits.count
    return status(TESTS, 'pending', 'No test cases on this commit yet') if total.zero?

    missing = []
    done = []
    required_modes.each do |mode|
      computer_id, count = @commit.ci_coverage(mode)
      if count.to_i >= total
        done << "#{MODE_LABELS[mode]} on #{computer_name(computer_id)}"
      elsif computer_id
        missing << "#{MODE_LABELS[mode]} #{count}/#{total} (#{computer_name(computer_id)})"
      else
        missing << "waiting for a #{MODE_LABELS[mode]} run"
      end
    end

    if missing.empty?
      status(TESTS, 'success', "All #{total} tests pass; #{done.join(', ')}")
    else
      status(TESTS, 'pending', "No failures so far; #{missing.join(', ')}")
    end
  end

  # Full inlists always; FPE and converge only when the commit asks.
  def required_modes
    modes = [:full_inlists]
    modes << :fpe if @commit.wants_fpe
    modes << :converge if @commit.wants_converge
    modes
  end

  private

  def status(context, state, description)
    Status.new(context: context, state: state, description: truncate(description))
  end

  # Builds are judged per computer *and toolchain*, like the Computers
  # tab: a computer that fails with one SDK and succeeds with another
  # has a real failure, while a failed build that the same computer and
  # toolchain later built fine (a retry) is not. Returns the computer
  # ids with at least one toolchain that never built.
  def failed_builds
    rows = @commit.submissions.where.not(compiled: nil).pluck(
      :computer_id, :platform_version, :sdk_version, :math_backend,
      :compiler, :compiler_version, :compiled
    )
    rows.group_by { |row| row[0..5] }
        .select { |_spec, group| group.none?(&:last) }
        .map { |spec, _| spec.first }
        .uniq
  end

  # Computers that reported a successful build, or that submitted test
  # results (per-test clients never send `compiled`; a result implies a
  # build, as in CommitState#_build_stati_by_computer).
  def built_computer_ids
    explicit = @commit.submissions.where(compiled: true).distinct.pluck(:computer_id)
    implicit = TestInstance.where(commit_id: @commit.id).distinct.pluck(:computer_id)
    (explicit | implicit)
  end

  # [[test name, [computer names]], ...] for every test with a failed
  # matrix cell, in test-name order, each test's computers sorted.
  def failing_tests
    @commit.test_computer_matrix.filter_map do |test_case_id, row|
      computer_ids = row.select { |_cid, cell| cell[:status] == :fail }.keys
      next if computer_ids.empty?

      [test_name(test_case_id), computer_ids.map { |cid| computer_name(cid) }.sort]
    end.sort_by(&:first)
  end

  def test_name(test_case_id)
    @test_names ||= TestCase.joins(:test_case_commits)
                            .where(test_case_commits: { commit_id: @commit.id })
                            .pluck(:id, :name).to_h
    @test_names[test_case_id] || "test #{test_case_id}"
  end

  def computer_name(computer_id)
    @computer_names ||= {}
    @computer_names[computer_id] ||= Computer.where(id: computer_id).pick(:name) || "computer #{computer_id}"
  end

  def name_list(computer_ids)
    names = computer_ids.map { |cid| computer_name(cid) }.sort
    names.size > 3 ? "#{names.first(3).join(', ')}, +#{names.size - 3} more" : names.join(', ')
  end

  def pluralize(count, word)
    "#{count} #{count == 1 ? word : word.pluralize}"
  end

  def truncate(text)
    text.length > MAX_DESCRIPTION ? "#{text[0, MAX_DESCRIPTION - 1]}…" : text
  end
end
