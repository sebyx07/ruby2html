# frozen_string_literal: true

require 'digest'
require 'json'
require 'open3'
require 'tmpdir'
require 'yaml'

# release.yml publishes to places that cannot be undone, and a run that failed half way must be able
# to run again. The steps that decide what is still missing are shell, so they are run here as
# written, with stubs for the programs that talk to RubyGems and GitHub.
RSpec.describe 'the release workflow' do
  before { skip 'needs jq' unless ENV['GITHUB_ACTIONS'] || system('jq', '--version', out: File::NULL) }
  around { |example| Dir.mktmpdir('release') { |dir| @dir = dir; example.run } }

  let(:jobs) do
    YAML.safe_load_file(File.expand_path('../../.github/workflows/release.yml', __dir__), aliases: true).fetch('jobs')
  end
  let(:steps) { jobs.fetch('release').fetch('steps') }
  let(:java_gem) { 'ruby2html-9.8.7-java.gem' }
  let(:ruby_gem) { 'ruby2html-9.8.7.gem' }

  def path(name) = File.join(@dir, name)

  # A program that logs its arguments and then runs the given shell lines.
  def stub_program(name, script)
    FileUtils.mkdir_p(path('stubs'))
    File.write(path("stubs/#{name}"), "#!/bin/bash\necho \"#{name} $*\" >> '#{path('calls')}'\n#{script}\n")
    File.chmod(0o755, path("stubs/#{name}"))
  end

  def calls = File.exist?(path('calls')) ? File.readlines(path('calls'), chomp: true) : []

  def run_step(step, env = {})
    FileUtils.touch(path('outputs'))
    env = { 'PATH' => "#{path('stubs')}:#{ENV['PATH']}", 'GITHUB_OUTPUT' => path('outputs'), 'TAG' => 'v9.8.7' }.merge(env)
    log, status = Open3.capture2e(env, 'bash', '-e', '-c', step.fetch('run'), chdir: @dir)
    outputs = File.readlines(path('outputs'), chomp: true).to_h { |line| line.split('=', 2) }
    [status.success?, outputs, log]
  end

  describe 'the gems still to publish' do
    let(:step) { steps.find { |candidate| candidate['id'] == 'unpublished' } }

    before { [java_gem, ruby_gem].each { |gem| File.write(path(gem), "bytes of #{gem}") } }

    # What RubyGems serves: gem file => its content, or an HTTP status.
    def rubygems_serves(served)
      cases = { 'java' => java_gem, 'ruby' => ruby_gem }.map do |platform, gem|
        answer = served[gem]
        status = answer.is_a?(Integer) ? answer : (answer ? 200 : 404)
        "*platform=#{platform}*) echo '#{JSON.generate(sha: Digest::SHA256.hexdigest(answer.to_s))}' > published.json; printf #{status} ;;"
      end
      stub_program('curl', "case \"$*\" in\n#{cases.join("\n")}\nesac")
    end

    it 'are both on the first run, the -java gem first' do
      rubygems_serves({})
      expect(run_step(step)).to match([true, { 'gems' => "#{java_gem} #{ruby_gem}" }, anything])
    end

    it 'leave out one that an earlier run published' do
      rubygems_serves(java_gem => File.read(path(java_gem)))
      expect(run_step(step)).to match([true, { 'gems' => ruby_gem }, anything])
    end

    it 'are none when both are out' do
      rubygems_serves(java_gem => File.read(path(java_gem)), ruby_gem => File.read(path(ruby_gem)))
      expect(run_step(step)).to match([true, { 'gems' => '' }, anything])
    end

    it 'stop the release when RubyGems serves another file under that version' do
      rubygems_serves(ruby_gem => 'something else')
      expect(run_step(step)).to match([false, {}, /::error::RubyGems serves #{ruby_gem} with SHA-256 .* cannot be replaced/])
    end

    it 'stop the release when RubyGems gives no clear answer' do
      rubygems_serves(java_gem => 503)
      expect(run_step(step)).to match([false, {}, /::error::RubyGems answered HTTP 503/])
    end

    it 'are known, and both gems attested, before anything is pushed' do
      push = steps.index { |candidate| candidate['run'].to_s.include?('gem push') }
      expect(steps.index(step)).to be < push
      expect(steps.index { |candidate| candidate['uses'].to_s.start_with?('actions/attest@') }).to be < steps.index(step)
      expect(steps[push]).to include('if' => "steps.unpublished.outputs.gems != ''", 'env' => { 'GEMS' => '${{ steps.unpublished.outputs.gems }}' })
    end

    it 'are pushed one by one, stopping at the first failure' do
      push = steps.find { |candidate| candidate['run'].to_s.include?('gem push') }
      stub_program('gem', 'exit 1')
      expect(run_step(push, 'GEMS' => "#{java_gem} #{ruby_gem}").first).to be(false)
      expect(calls).to eq(["gem push #{java_gem}"])
    end
  end

  # GitHub's answer to `gh release view --json isDraft`: true, false, or nil for no release.
  def github_release(draft:)
    stub_program('gh', "[ \"$2\" = view ] || exit 0\n#{draft.nil? ? 'exit 1' : "echo #{draft}"}")
  end

  describe 'the GitHub release' do
    let(:step) { steps.last }

    before do
      FileUtils.mkdir_p(path('bin'))
      File.write(path('bin/changelog-notes'), "#!/bin/sh\necho notes\n", perm: 0o755)
      File.write(path(ruby_gem), '')
    end

    def created? = calls.any? { |call| call.start_with?('gh release create v9.8.7') }

    it 'is created when it is missing or was left a draft, and only then' do
      { nil => true, true => true, false => false }.each do |draft, expected|
        FileUtils.rm_f(path('calls'))
        github_release(draft: draft)
        expect(run_step(step, 'GITHUB_SHA' => 'abc').first).to be(true)
        expect(created?).to be(expected), "draft: #{draft.inspect}"
      end
    end
  end

  describe 'the question whether a release is due' do
    let(:step) { jobs.fetch('version').fetch('steps').find { |candidate| candidate['id'] == 'v' } }

    def due(tagged:, draft:)
      github_release(draft: draft)
      stub_program('ruby', 'printf 9.8.7')
      stub_program('git', "exit #{tagged ? 0 : 1}")
      ok, outputs, log = run_step(step)
      raise log unless ok

      outputs.fetch('due')
    end

    it 'is answered no only when both the tag and the GitHub release exist' do
      expect(due(tagged: true, draft: false)).to eq('false')
      expect(due(tagged: true, draft: nil)).to eq('true')
      expect(due(tagged: true, draft: true)).to eq('true')
      expect(due(tagged: false, draft: nil)).to eq('true')
    end
  end
end
