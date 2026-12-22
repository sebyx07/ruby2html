# frozen_string_literal: true

require 'fileutils'
require 'open3'
require 'tmpdir'

# The real script with a stub `docker`: it logs its arguments one per line, and `docker build`
# also the Dockerfile it reads from stdin.
RSpec.describe 'bin/engine' do
  let(:script) { File.expand_path('../../bin/engine', __dir__) }
  let(:dir) { Dir.mktmpdir('bin-engine') }

  before do
    File.write(File.join(dir, 'docker'), <<~'SH')
      #!/bin/sh
      [ "$1" != info ] || exit "${R2H_DOCKER_INFO:-0}"
      printf '%s\n' "== $1" "$@" >> "$R2H_LOG"
      [ "$1" != build ] || cat >> "$R2H_LOG"
      [ "$1" != run ] || exit 7
    SH
    FileUtils.chmod(0o755, File.join(dir, 'docker'))
  end

  after { FileUtils.rm_rf(dir) }

  # Returns [output, exit status, log of `docker build`, arguments of `docker run`].
  def engine(*args, **env)
    log = File.join(dir, 'log')
    env = { 'PATH' => "#{dir}:#{ENV.fetch('PATH')}", 'R2H_LOG' => log }.merge(env.transform_keys(&:to_s))
    out, status = Open3.capture2e(env, script, *args)
    _, build, run = File.exist?(log) ? File.read(log).split(/^== \w+\n/) : []
    [out, status.exitstatus, build.to_s, run.to_s.lines(chomp: true)]
  end

  it 'mounts the checkout read-only, keeps gems in a volume and returns the status of the command' do
    _out, status, _build, run = engine('jruby', 'bundle', 'exec', 'rspec', 'spec with space')

    expect(status).to eq(7)
    expect(run).to include("type=bind,source=#{File.expand_path('../..', __dir__)},target=/checkout,readonly",
                           'type=volume,source=ruby2html-jruby-gems,target=/gems')
    expect(run.last(5)).to eq(['sh', 'bundle', 'exec', 'rspec', 'spec with space'])
  end

  it 'asks for no terminal when there is none' do
    _out, _status, _build, run = engine('truffleruby')

    expect(run & %w[-t -it --tty --interactive]).to be_empty
  end

  it 'takes the image tag from the engine, .ruby-version for alpine and the newest release otherwise' do
    ruby = File.read(File.expand_path('../../.ruby-version', __dir__)).strip
    images = %w[jruby jruby:10.0 truffleruby alpine alpine:3.3].map { |name| engine(name)[2][/^FROM (.+)$/, 1].tap { FileUtils.rm(File.join(dir, 'log')) } }

    expect(images).to eq(['jruby:latest', 'jruby:10.0', 'ghcr.io/truffleruby/truffleruby:latest', "ruby:#{ruby}-alpine", 'ruby:3.3-alpine'])
  end

  it 'exits 2 for an unknown engine and 75 without a docker daemon' do
    expect([engine[1], engine('perl')[1], engine('jruby', R2H_DOCKER_INFO: '1')[1]]).to eq([2, 2, 75])
  end
end
