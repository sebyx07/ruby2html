# frozen_string_literal: true

require 'fileutils'
require 'open3'
require 'tmpdir'

# The real script in a small repository, with a stub `docker`: it logs its arguments one per line,
# `docker build` also the Dockerfile and `docker cp` also the names in the archive it gets on stdin.
RSpec.describe 'bin/engine' do
  let(:root) { File.expand_path('../..', __dir__) }
  let(:dir) { Dir.mktmpdir('bin-engine') }
  let(:project) { File.join(dir, 'project') }
  let(:log) { File.join(dir, 'log') }

  before do
    %w[bin/engine .gitignore .ruby-version].each do |file|
      write(file, File.read(File.join(root, file)))
    end
    FileUtils.chmod(0o755, File.join(project, 'bin/engine'))
    write('lib/tracked.rb')
    write('lib/deleted.rb')
    git('init', '--quiet')
    git('add', '.')
    FileUtils.rm(File.join(project, 'lib/deleted.rb'))
    write('lib/new file.rb')

    File.write(File.join(dir, 'docker'), <<~'SH')
      #!/bin/sh
      [ "$1" != info ] || exit "${R2H_DOCKER_INFO:-0}"
      printf '%s\n' "== $1" "$@" >> "$R2H_LOG"
      case "$1" in
        build) cat >> "$R2H_LOG"; echo "sha256:image of $4" ;;
        create) echo container-1 ;;
        cp) tar -tf - >> "$R2H_LOG" && exit "${R2H_DOCKER_CP:-0}" ;;
        start) exit 7 ;;
      esac
    SH
    FileUtils.chmod(0o755, File.join(dir, 'docker'))
  end

  after { FileUtils.rm_rf(dir) }

  def write(path, content = '')
    FileUtils.mkdir_p(File.dirname(File.join(project, path)))
    File.write(File.join(project, path), content)
  end

  def git(*args)
    out, status = Open3.capture2e('git', '-C', project, *args)
    raise out unless status.success?
  end

  # Returns [exit status, { docker subcommand => the lines it logged }].
  def engine(*args, **env)
    FileUtils.rm_f(log)
    env = { 'PATH' => "#{dir}:#{ENV.fetch('PATH')}", 'R2H_LOG' => log }.merge(env.transform_keys(&:to_s))
    _out, status = Open3.capture2e(env, File.join(project, 'bin/engine'), *args)
    calls = File.exist?(log) ? File.read(log).split(/^== /).drop(1).to_h { |call| call.split("\n", 2) } : {}
    [status.exitstatus, calls.transform_values { |lines| lines.lines(chomp: true) }]
  end

  it 'runs the command in a copy of the checkout and returns its status' do
    status, calls = engine('jruby', 'bundle', 'exec', 'rspec', 'spec with space')

    expect(status).to eq(7)
    expect(calls['create'].last(5)).to eq(['sh', 'bundle', 'exec', 'rspec', 'spec with space'])
    expect(calls['create']).to include('type=volume,source=ruby2html-jruby-gems,target=/gems')
    expect(calls['cp']).to include('container-1:/work', 'lib/tracked.rb', 'lib/new file.rb')
    expect(calls['cp']).not_to include('lib/deleted.rb')
    expect(calls['start']).to include('container-1')
  end

  it 'gives the container neither the checkout nor what git ignores: secrets and build output' do
    secrets = %w[.env .env.local config/master.key]
    built = %w[lib/ruby2html/ruby2html.so lib/gem/ruby2html/ruby2html_jruby.jar gemfiles/standalone.gemfile.lock log/test.log]
    (secrets + built).each { |file| write(file) }
    _status, calls = engine('jruby')

    expect(calls['cp'] & (secrets + built)).to be_empty
    expect(calls['create'].grep(/bind|#{Regexp.escape(project)}/)).to be_empty
    expect(calls['create'] & %w[-v --volume]).to be_empty
  end

  it 'hands over no ignored file of a directory that took the place of a tracked file' do
    write('lib/deleted.rb/ignored.so')
    write('lib/deleted.rb/kept.rb')
    _status, calls = engine('jruby')

    expect(calls['cp']).to include('lib/deleted.rb/kept.rb')
    expect(calls['cp'].grep(/ignored/)).to be_empty
  end

  it 'follows no link to another place that took the place of a tracked directory' do
    Dir.mktmpdir('elsewhere') do |elsewhere|
      File.write(File.join(elsewhere, 'tracked.rb'), 'private')
      FileUtils.rm_rf(File.join(project, 'lib'))
      File.symlink(elsewhere, File.join(project, 'lib'))
      _status, calls = engine('jruby')

      expect(calls['cp']).to include('lib', 'bin/engine') # the link itself
      expect(calls['cp'].grep(%r{\Alib/})).to be_empty
    end
  end

  it 'removes the container when the files cannot be copied into it' do
    status, calls = engine('jruby', R2H_DOCKER_CP: '1')

    expect(status).not_to eq(0)
    expect(calls).not_to include('start')
    expect(calls['rm']).to include('--force', 'container-1')
  end

  it 'asks for no terminal when there is none' do
    _status, calls = engine('truffleruby')

    expect((calls['create'] + calls['start']) & %w[-t -i -it --tty --interactive]).to be_empty
  end

  it 'takes the image tag from the engine, .ruby-version for alpine and the newest release otherwise' do
    ruby = File.read(File.join(root, '.ruby-version')).strip
    images = %w[jruby jruby:10.0 truffleruby alpine alpine:3.3].map { |name| engine(name).last['build'].grep(/^FROM /).first }

    expect(images).to eq(['FROM jruby:latest', 'FROM jruby:10.0', 'FROM ghcr.io/truffleruby/truffleruby:latest',
                          "FROM ruby:#{ruby}-alpine", 'FROM ruby:3.3-alpine'])
  end

  it 'runs the image it built, so a run with another tag at the same time cannot swap it' do
    first, second = %w[jruby jruby:10.0].map { |name| engine(name).last }

    expect(first['create'].grep(/^sha256:/)).to eq(['sha256:image of ruby2html-jruby:latest'])
    expect(second['create'].grep(/^sha256:/)).to eq(['sha256:image of ruby2html-jruby:10.0'])
  end

  it 'exits 2 for an unknown engine and 75 without a docker daemon' do
    expect([engine.first, engine('perl').first, engine('jruby', R2H_DOCKER_INFO: '1').first]).to eq([2, 2, 75])
  end
end
