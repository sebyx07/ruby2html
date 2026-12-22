# frozen_string_literal: true

require 'fileutils'
require 'open3'
require 'rbconfig'
require 'tmpdir'

RSpec.describe 'bin/setup' do
  # The script runs as a subprocess with a PATH that contains only stub
  # executables. Each stub appends its command line to a shared log and exits
  # 0, so no real mise, bundler, rake or lefthook work happens and .git is
  # never touched; --skip-db keeps the Rails database step out of the picture.
  # `mise exec -- ruby ...` really runs Ruby, marked in the environment as the
  # one mise resolved, and every stub logs that mark.
  def run_setup(*stub_names)
    Dir.mktmpdir do |dir|
      stub_names.each { |name| write_stub(dir, name) }
      log = File.join(dir, 'calls.log')
      env = { 'PATH' => dir, 'R2H_STUB_LOG' => log, 'RUBYOPT' => nil }
      # From another directory: the script finds the checkout by its own path.
      stdout, status = Open3.capture2(env, RbConfig.ruby, script_path, '--skip-db', chdir: dir)
      [stdout, status, File.readlines(log, chomp: true)]
    end
  end

  def write_stub(dir, name)
    path = File.join(dir, name)
    File.write(path, <<~'SH')
      #!/bin/sh
      printf '%s%s\n' "${R2H_RUBY_OF:+[$R2H_RUBY_OF] }" "${0##*/} $*" >> "$R2H_STUB_LOG"
    SH
    File.write(path, <<~SH, mode: 'a') if name == 'mise'
      [ "$1" = exec ] || exit 0
      shift 3
      R2H_RUBY_OF=mise exec '#{RbConfig.ruby}' "$@"
    SH
    FileUtils.chmod(0o755, path)
  end

  let(:script_path) { File.expand_path('../../bin/setup', __dir__) }

  it 'runs mise install when the version check succeeds, before the first bundle call' do
    _stdout, status, calls = run_setup('bundle', 'bundle-audit', 'mise')

    expect(status).to be_success
    expect(calls.take(2)).to eq(['mise --version', 'mise install'])
    first_bundle_call = calls.find_index { |call| call.include?('bundle ') }
    expect(first_bundle_call).to be > 1
  end

  it 'runs every step after the toolchain once, under the Ruby mise resolves' do
    stdout, status, calls = run_setup('bundle', 'bundle-audit', 'mise')

    expect(status).to be_success
    expect(calls[2]).to eq("mise exec -- ruby #{script_path} --skip-db")
    expect(calls.drop(3)).to eq([
      '[mise] bundle check',
      '[mise] bundle-audit version',
      '[mise] bundle exec rake compile',
      '[mise] bundle exec lefthook install'
    ])
    expect(stdout.scan('== Installing the toolchain').size).to eq(1)
    expect(stdout).to include(RbConfig.ruby)
  end

  it 'prints a skip note and continues when mise is absent' do
    stdout, status, calls = run_setup('bundle', 'bundle-audit')

    expect(status).to be_success
    expect(stdout).to include('mise not found: skipped (using the active Ruby)')
    expect(calls.first).to eq('bundle check')
  end

  it 'leaves an installed bundler-audit alone' do
    _stdout, status, calls = run_setup('bundle', 'bundle-audit', 'gem')

    expect(status).to be_success
    expect(calls).to include('bundle-audit version')
    expect(calls.grep(/\Agem /)).to be_empty
  end

  it 'installs bundler-audit when it is missing, since bin/check audits Gemfile.lock with it' do
    _stdout, status, calls = run_setup('bundle', 'gem')

    expect(status).to be_success
    expect(calls).to include('gem install --no-document bundler-audit')
  end

  it 'prints its usage instead of setting anything up when it does not know an argument' do
    { '--help' => 0, '--bogus' => 2 }.each do |argument, code|
      output, status = Open3.capture2e({ 'PATH' => '' }, RbConfig.ruby, File.expand_path('../../bin/setup', __dir__), argument)
      expect([output, status.exitstatus]).to match([a_string_starting_with('usage: bin/setup [--skip-db]'), code])
    end
  end
end
