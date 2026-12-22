# frozen_string_literal: true

require 'fileutils'
require 'open3'
require 'timeout'
require 'tmpdir'

# The real script in an empty project where every command it runs is a stub. A stub writes
# "start <call>" and "end <call>" to a log; `hook` is shell code that runs in between.
RSpec.describe 'bin/check' do
  let(:script) { File.expand_path('../../bin/check', __dir__) }
  let(:project) { Dir.mktmpdir('bin-check') }

  before do
    FileUtils.mkdir_p(%w[bin path spec/bin spec/ci spec/features spec/gem].map { |dir| File.join(project, dir) })
    FileUtils.cp(script, File.join(project, 'bin/check'))
    %w[bin/repo-guards bin/rubocop bin/brakeman path/bundle path/bundle-audit].each { |path| write_stub(path) }
    hook('')
  end

  after { FileUtils.rm_rf(project) }

  def write_stub(path)
    File.write(File.join(project, path), <<~'SH')
      #!/bin/sh
      call="${0##*/} $*"
      echo "start $call" >> calls.log
      echo "output of $call"
      . ./hook.sh
      echo "end $call" >> calls.log
    SH
    FileUtils.chmod(0o755, File.join(project, path))
  end

  # `await FILE` succeeds once another step has created FILE.
  def hook(shell)
    File.write(File.join(project, 'hook.sh'), <<~SH)
      await() { for _ in $(seq 100); do [ -e "$1" ] && return 0; sleep 0.05; done; echo "no $1"; exit 1; }
      #{shell}
    SH
  end

  def env
    { 'PATH' => "#{project}/path:#{ENV.fetch('PATH')}", 'RUBY2HTML_DISABLE_EXT' => nil }
  end

  def check(*args, **extra)
    Open3.capture2e(env.merge(extra.transform_keys(&:to_s)), File.join(project, 'bin/check'), *args)
  end

  def calls
    File.readlines(File.join(project, 'calls.log'), chomp: true) - ['start bundle check', 'end bundle check']
  end

  def started
    calls.grep(/\Astart /).map { |line| line.delete_prefix('start ') }
  end

  let(:full_gate) do
    [
      'repo-guards ', 'bundle exec rake compile',
      'bundle exec rspec spec/gem --exclude-pattern spec/gem/rails/**/*_spec.rb',
      'bundle exec rspec spec/gem/rails spec/features', 'bundle exec rspec spec/bin', 'bundle exec rspec spec/ci', 'bundle exec rake smoke',
      'bundle-audit check --update', 'brakeman --no-pager', 'rubocop --parallel'
    ]
  end

  it 'runs every step once and prints one line for each that passes' do
    out, status = check

    expect(status.exitstatus).to eq(0)
    expect(started).to match_array(full_gate)
    expect(out.scan(/^  ✔ (\S+) +\d+\.\ds$/).flatten)
      .to match_array(%w[guards compile rspec rspec-rails rspec-bin rspec-ci smoke audit brakeman rubocop])
    expect(out).to match(/^bin\/check full: GREEN in \d+\.\ds$/)
    expect(out).not_to include('output of')
  end

  it 'runs the inner loop with `fast`' do
    out, status = check('fast')

    expect(status.exitstatus).to eq(0)
    expect(started).to match_array([
      'repo-guards ', 'bundle exec rake compile', 'bundle exec rspec spec/gem --exclude-pattern spec/gem/rails/**/*_spec.rb',
      'bundle exec rspec spec/gem/rails', 'rubocop --parallel'
    ])
    expect(out).to include('bin/check fast: GREEN')
  end

  it 'includes a spec directory the script does not know' do
    FileUtils.mkdir_p(File.join(project, 'spec/brand_new'))
    check

    expect(started).to include('bundle exec rspec spec/brand_new spec/gem --exclude-pattern spec/gem/rails/**/*_spec.rb')
  end

  it 'prints the log of a failing step and the command to rerun, and still runs the others' do
    hook('case "$call" in "bundle exec rake compile") echo "broken C"; exit 3 ;; esac')
    out, status = check

    expect(status.exitstatus).to eq(1)
    expect(started).to match_array(full_gate)
    expect(out).to match(/✗ compile +\d+\.\ds  exit 3: bundle exec rake compile\n    \| output of bundle exec rake compile\n    \| broken C\n/)
    expect(out).to include('bin/check full: FAILED (1 of 10 steps)', "✗ compile\n      rerun: CI=1 bundle exec rake compile\n")
    expect(out.scan('output of').size).to eq(1)
  end

  it 'prints a rerun command the shell does not expand' do
    hook('case "$call" in *exclude-pattern*) exit 1 ;; esac')
    out, = check

    expect(out).to include('rerun: CI=1 bundle exec rspec spec/gem --exclude-pattern spec/gem/rails/\*\*/\*_spec.rb')
  end

  it 'never reports green when a step was killed' do
    hook('case "$call" in brakeman*) kill -9 $$ ;; esac')
    out, status = check

    expect(status.exitstatus).to eq(1)
    expect(out).to match(/✗ brakeman +\S+  exit 137/)
  end

  it 'runs independent steps at the same time, and the specs only after the build' do
    # Each of the two waits for a file of the other: one after the other, both would give up.
    hook(<<~SH)
      case "$call" in
        brakeman*) touch brakeman; await rubocop ;;
        rubocop*) touch rubocop; await brakeman ;;
        "bundle exec rake compile") sleep 0.3 ;;
      esac
    SH
    _out, status = check('--jobs', '8')

    expect(status.exitstatus).to eq(0)
    expect(calls.index('end bundle exec rake compile')).to be < calls.index { |line| line.start_with?('start bundle exec rspec spec/gem') }
  end

  it 'runs one step at a time with --jobs 1' do
    _out, status = check('--jobs', '1')

    expect(status.exitstatus).to eq(0)
    expect(calls.each_slice(2).map { |from, to| [from.delete_prefix('start '), to.delete_prefix('end ')] })
      .to all(satisfy { |from, to| from == to })
    expect(calls.size).to eq(2 * full_gate.size)
  end

  it 'streams the output of every step with --verbose, and keeps the exit status of the step' do
    hook('case "$call" in brakeman*) exit 4 ;; esac')
    out, status = check('--verbose')

    expect(status.exitstatus).to eq(1)
    expect(out).to include("rspec-bin | output of bundle exec rspec spec/bin\n")
    expect(out).to match(/✗ brakeman +\S+  exit 4/)
    expect(out.scan('output of brakeman').size).to eq(1)
  end

  it 'exits 75 and grades nothing when the bundle is not installed' do
    hook('case "$call" in "bundle check") exit 1 ;; esac')
    out, status = check

    expect(status.exitstatus).to eq(75)
    expect(started).to be_empty
    expect(out).to include('the bundle is not installed for ', 'fix: bin/setup')
  end

  it 'refuses to grade the pure-Ruby renderer' do
    out, status = check(RUBY2HTML_DISABLE_EXT: '1')

    expect(status.exitstatus).to eq(2)
    expect(out).to include('RUBY2HTML_DISABLE_EXT=1 is set')
  end

  it 'rejects an unknown argument' do
    expect(%w[quick --jobs].map { |arg| check(arg).last.exitstatus }).to eq([2, 2])
  end

  [[[], 'INT', 130], [['--verbose'], 'TERM', 143]].each do |args, signal, code|
    it "stops the steps and what they started on SIG#{signal}#{' with --verbose' if args.any?}" do
      hook('case "$call" in rubocop*) sleep 60 & echo $! > sleeper; wait ;; esac')
      sleeper = File.join(project, 'sleeper')
      Open3.popen2e(env, File.join(project, 'bin/check'), *args) do |_stdin, out, waiter|
        Timeout.timeout(20) do
          sleep 0.05 until File.size?(sleeper)
          Process.kill(signal, waiter.pid)
          expect(waiter.value.exitstatus).to eq(code)
        end
        expect(out.read).to include('INTERRUPTED, nothing was graded')
      end
      expect { Process.kill(0, Integer(File.read(sleeper))) }.to raise_error(Errno::ESRCH)
    end
  end

  it 'stops a step that was just launched when the signal comes before the script has noted its pid' do
    path = File.join(project, 'bin/check')
    source = File.read(path)
    noted = "  pid_of[$name]=$!\n"
    expect(source.scan(noted).size).to eq(1)
    File.write(path, source.sub(noted) { "  [ $name != rubocop ] || { while [ ! -s sleeper ]; do sleep 0.02; done; kill -INT $$; }\n#{noted}" })
    hook('case "$call" in rubocop*) sleep 60 & echo $! > sleeper; wait ;; esac')

    _out, status = check

    expect(status.exitstatus).to eq(130)
    expect { Process.kill(0, Integer(File.read(File.join(project, 'sleeper')))) }.to raise_error(Errno::ESRCH)
  end
end
