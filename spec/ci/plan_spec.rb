# frozen_string_literal: true

require 'json'
require 'open3'
require 'tmpdir'
require 'yaml'

# The two decisions of ci.yml that can turn a red change green: which jobs the `plan` job skips, and
# which skipped jobs "CI OK" accepts. Both are shell steps, so they are run here as written, the
# plan in a throwaway git repository that stands in for the checkout.
RSpec.describe 'CI plan and CI OK' do
  before { skip 'needs jq' unless ENV['GITHUB_ACTIONS'] || system('jq', '--version', out: File::NULL) }

  let(:jobs) do
    YAML.safe_load_file(File.expand_path('../../.github/workflows/ci.yml', __dir__), aliases: true).fetch('jobs')
  end
  # The jobs by the output of the plan they wait for: "code", "ext", or nil for the ones that always run.
  let(:gated_by) do
    jobs.except('ci-ok').group_by { |_name, job| job['if'].to_s[/\Aneeds\.plan\.outputs\.(\w+) == 'true'\z/, 1] }
        .transform_values { |pairs| pairs.map(&:first) }
  end

  # The script of the only step of that job with one, run the way the runner does.
  def run_step_of(job, env, chdir: Dir.pwd)
    scripts = jobs.fetch(job).fetch('steps').filter_map { |step| step['run'] }
    raise "expected one script in #{job}" unless scripts.one?

    Open3.capture2e(env, 'bash', '-e', '-c', scripts.first, chdir: chdir)
  end

  describe 'the plan job' do
    around { |example| Dir.mktmpdir('ci-plan') { |dir| @dir = dir; example.run } }

    let(:origin) { File.join(@dir, 'origin') }

    def git(*args, chdir: origin)
      identity = %w[-c user.name=ci -c user.email=ci@example.com -c commit.gpgsign=false -c init.defaultBranch=main]
      out, status = Open3.capture2e('git', *identity, *args, chdir: chdir)
      raise "git #{args.join(' ')}: #{out}" unless status.success?

      out.strip
    end

    def write(path, content)
      file = File.join(origin, path)
      FileUtils.mkdir_p(File.dirname(file))
      File.write(file, content)
      File.chmod(0o755, file) if path.start_with?('bin/')
    end

    def commit(files)
      files.each { |path, content| content ? write(path, content) : File.delete(File.join(origin, path)) }
      git('add', '--all')
      git('commit', '--quiet', '--allow-empty', '-m', 'change')
      git('rev-parse', 'HEAD')
    end

    before do
      FileUtils.mkdir_p(origin)
      git('init', '--quiet')
      commit('.ruby-version' => "4.0.10\n",
             'bin/ruby-versions' => "#!/bin/sh\necho '[\"3.1\",\"3.4\",\"4.0\"]'\n",
             'bin/rails-versions' => "#!/bin/sh\n[ \"$2\" = --jruby ] && echo '[\"7.2\",\"8.0\"]' || echo '[\"7.2\",\"8.0\",\"8.1\"]'\n",
             'lib/moved.rb' => "a = 1\n")
    end

    # The step's outputs after the event, from a clone as shallow as the job's checkout.
    def plan(event, before: '', depth: 2)
      git('clone', '--quiet', "--depth=#{depth}", "file://#{origin}", File.join(@dir, 'checkout'), chdir: @dir)
      outputs = File.join(@dir, 'outputs')
      log, status = run_step_of('plan', { 'EVENT' => event, 'BEFORE' => before, 'GITHUB_OUTPUT' => outputs },
                                chdir: File.join(@dir, 'checkout'))
      raise "the plan failed: #{log}" unless status.success?

      File.readlines(outputs, chomp: true).to_h { |line| line.split('=', 2) }
    end

    # What GitHub checks out for a pull request: the merge of the branch into main, which may have
    # moved since the branch left it.
    def plan_pull_request(files)
      git('switch', '--quiet', '-c', 'topic')
      commit(files)
      git('switch', '--quiet', 'main')
      commit('ext/ruby2html/on_main.c' => "int moved;\n")
      git('merge', '--quiet', '--no-ff', '-m', 'merge', 'topic')
      plan('pull_request')
    end

    def matrices(plan) = [JSON.parse(plan.fetch('rubies')), JSON.parse(plan.fetch('rails'))]

    it 'skips everything it can for a docs-only change, and looks up no version' do
      expect(plan_pull_request('README.md' => 'x', 'docs/a.svg' => 'x')).to eq('code' => 'false', 'ext' => 'false')
    end

    it 'skips the native jobs of a pull request that cannot reach the C extension' do
      plan = plan_pull_request('lib/gem/ruby2html/rails_components/x.rb' => 'x', 'app/a.rb' => 'x', 'README.md' => 'x')
      expect(plan).to include('code' => 'true', 'ext' => 'false')
    end

    %w[ext/ruby2html/a.c lib/gem/ruby2html/render/pure_ruby.rb spec/gem/render_spec.rb spec/ci/gc_stress.rb
       .github/workflows/ci.yml gemfiles/standalone.gemfile bin/build-ext Gemfile.lock brand/new.txt
       docs.rb app.rb lib/README.md.rb].each do |path|
      it "runs the native jobs of a pull request that touches #{path}" do
        expect(plan_pull_request(path => 'x', 'README.md' => 'x')).to include('code' => 'true', 'ext' => 'true')
      end
    end

    it 'counts a renamed file under its old name' do
      expect(plan_pull_request('lib/moved.rb' => nil, 'docs/moved.md' => "a = 1\n")).to include('code' => 'true', 'ext' => 'true')
    end

    it 'gives a pull request the ends of each matrix' do
      expect(matrices(plan_pull_request('lib/a.rb' => 'x'))).to eq(
        [%w[3.1 4.0 jruby truffleruby],
         [{ 'ruby' => '4.0.10', 'rails' => '7.2' }, { 'ruby' => '4.0.10', 'rails' => '8.1' },
          { 'ruby' => 'jruby', 'rails' => '8.0' }, { 'ruby' => 'truffleruby', 'rails' => '8.1' }]]
      )
    end

    it 'gives main every line, and the native jobs whatever changed' do
      before = git('rev-parse', 'HEAD')
      commit('app/a.rb' => 'x')
      commit('README.md' => 'x')
      result = plan('push', before: before)
      rubies, rails = matrices(result)

      expect(result).to include('code' => 'true', 'ext' => 'true')
      expect(rubies).to include('3.1', '3.4', '4.0', 'jruby', 'truffleruby', 'truffleruby+graalvm')
      expect(rails.group_by { |entry| entry['ruby'] }.transform_values { |entries| entries.map { |entry| entry['rails'] } })
        .to eq('4.0.10' => %w[7.2 8.0 8.1], 'jruby' => %w[7.2 8.0], 'truffleruby' => %w[7.2 8.0 8.1])
    end

    it 'skips a docs-only push' do
      before = git('rev-parse', 'HEAD')
      commit('README.md' => 'x')
      expect(plan('push', before: before)).to eq('code' => 'false', 'ext' => 'false')
    end

    it 'runs everything when it cannot tell what changed' do
      commit('README.md' => 'x')
      expect(plan('workflow_dispatch')).to include('code' => 'true', 'ext' => 'true')
    end

    it 'runs everything when the commit before a push is gone' do
      commit('README.md' => 'x')
      expect(plan('push', before: '0' * 40)).to include('code' => 'true', 'ext' => 'true')
    end

    it 'runs everything when a pull request checkout has no base' do
      commit('README.md' => 'x')
      expect(plan('pull_request', depth: 1)).to include('code' => 'true', 'ext' => 'true')
    end

    it 'fails when a version list cannot be read' do
      commit('bin/rails-versions' => "#!/bin/sh\nexit 1\n")
      expect { plan('workflow_dispatch') }.to raise_error(/the plan failed/)
    end
  end

  describe 'the CI OK job' do
    # The status of the job, given the plan and the jobs that did not succeed.
    def ci_ok?(code: 'true', ext: 'true', **results)
      needs = {}
      jobs.fetch('ci-ok').fetch('needs').each { |job| needs[job] = { 'result' => 'success', 'outputs' => {} } }
      needs['plan']['outputs'] = { 'code' => code, 'ext' => ext }.compact
      results.each { |job, result| needs.fetch(job.to_s)['result'] = result }
      _log, status = run_step_of('ci-ok', { 'NEEDS' => JSON.generate(needs) })
      status.success?
    end

    def skipped(names) = names.to_h { |name| [name.to_sym, 'skipped'] }

    it 'waits for every other job, and always reports' do
      expect(jobs.fetch('ci-ok').fetch('needs')).to match_array(jobs.keys - ['ci-ok'])
      expect(jobs.fetch('ci-ok').fetch('if')).to eq('always()')
    end

    it 'waits for jobs that run always or by the plan, never by a condition of their own' do
      expect(gated_by.keys).to contain_exactly(nil, 'code', 'ext')
      expect(gated_by[nil]).to match_array(%w[plan workflows check])
      expect(gated_by[nil].filter_map { |job| jobs.fetch(job)['if'] }).to be_empty
    end

    # A change of the Rails integration skips the jobs gated by `ext`.
    it 'runs the Rails specs on every build of the extension, whatever changed' do
      rails_specs = %r{\brspec spec/gem\b(?!/)|\brake spec:gem\b|\bspec/gem/rails\b}
      jobs_with_rails_specs = jobs.select { |_name, job| job['steps'].any? { |step| step['run'].to_s.match?(rails_specs) } }.keys

      expect(jobs_with_rails_specs).to include('rails', 'strict-ext', 'sanitizers')
      expect(gated_by['ext'] & jobs_with_rails_specs).to be_empty
    end

    it 'passes when every job succeeded, and fails when any did not' do
      expect(ci_ok?).to be(true)
      jobs.fetch('ci-ok').fetch('needs').product(%w[failure cancelled skipped]) do |job, result|
        expect(ci_ok?(job.to_sym => result)).to be(false), "#{job}: #{result}"
      end
    end

    it 'accepts exactly the jobs a docs-only plan skips' do
      expect(ci_ok?(code: 'false', ext: 'false', **skipped(gated_by['code'] + gated_by['ext']))).to be(true)
      gated_by[nil].each { |job| expect(ci_ok?(code: 'false', ext: 'false', **skipped([job]))).to be(false), job }
    end

    it 'accepts exactly the native jobs when the plan skips those' do
      expect(ci_ok?(ext: 'false', **skipped(gated_by['ext']))).to be(true)
      gated_by['code'].each { |job| expect(ci_ok?(ext: 'false', **skipped([job]))).to be(false), job }
    end

    it 'never accepts a failure, whatever the plan says' do
      expect(ci_ok?(code: 'false', ext: 'false', native: 'failure')).to be(false)
    end

    it 'accepts nothing skipped when the plan gave no answer' do
      expect(ci_ok?(code: nil, ext: nil, **skipped(gated_by['code'] + gated_by['ext']))).to be(false)
    end
  end
end
