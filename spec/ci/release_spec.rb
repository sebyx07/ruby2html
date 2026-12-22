# frozen_string_literal: true

require 'digest'
require 'json'
require 'open3'
require 'rbconfig'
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

  describe 'the tag' do
    let(:step) { steps.find { |candidate| candidate['run'].to_s.include?('git ls-remote') } }
    let(:origin) { path('origin') }

    def git(*args)
      identity = %w[-c user.name=ci -c user.email=ci@example.com -c commit.gpgsign=false -c tag.gpgsign=false]
      out, status = Open3.capture2e('git', '-C', @dir, *identity, *args)
      raise "git #{args.join(' ')}: #{out}" unless status.success?

      out.strip
    end

    # The checkout of the run, whose origin has one more commit. Returns both: this run's, the other.
    before do
      git('init', '--quiet', origin)
      @commit, @other = Array.new(2) do |number|
        git('-C', origin, 'commit', '--quiet', '--allow-empty', '-m', number.to_s)
        git('-C', origin, 'rev-parse', 'HEAD')
      end
      git('init', '--quiet')
      git('remote', 'add', 'origin', origin)
    end

    def accepted? = run_step(step, 'GITHUB_SHA' => @commit).first

    it 'may be missing' do
      expect(accepted?).to be(true)
    end

    { 'a lightweight tag' => [], 'an annotated tag' => %w[-m notes] }.each do |kind, options|
      it "may be #{kind} on the commit of this run, not on another one" do
        git('-C', origin, 'tag', *options, 'v9.8.7', @commit)
        expect(accepted?).to be(true)

        git('-C', origin, 'tag', '--force', *options, 'v9.8.7', @other)
        expect(run_step(step, 'GITHUB_SHA' => @commit)).to match([false, {}, /::error::Tag v9\.8\.7 is on commit #{@other}/])
      end
    end

    it 'stops the release when it cannot be read' do
      FileUtils.rm_rf(origin)
      expect(accepted?).to be(false)
    end

    it 'is checked before anything is published' do
      expect(steps.index(step)).to be < steps.index { |candidate| candidate['id'] == 'unpublished' }
    end
  end

  # A run that failed after `gem push` builds the C-extension gem again, and skips it when RubyGems
  # serves the same bytes.
  it 'builds the same gem from the same commit, whenever and wherever it is built' do
    root = File.expand_path('../..', __dir__)
    gemspec = File.join(root, 'ruby2html.gemspec')
    checksums = Array.new(2) do |number|
      checkout = path("checkout-#{number}")
      Gem::Specification.load(gemspec).files.push('ruby2html.gemspec').each do |file|
        FileUtils.mkdir_p(File.dirname(File.join(checkout, file)))
        FileUtils.cp(File.join(root, file), File.join(checkout, file))
        File.utime(Time.at(0), Time.at(number * 1_000_000), File.join(checkout, file))
      end
      env = { 'SOURCE_DATE_EPOCH' => nil, 'RUBYOPT' => nil }
      out, status = Open3.capture2e(env, Gem.ruby, '-S', 'gem', 'build', 'ruby2html.gemspec', '--output', 'built.gem', chdir: checkout)
      raise out unless status.success?

      Digest::SHA256.file(File.join(checkout, 'built.gem')).hexdigest
    end

    expect(checksums.uniq.size).to eq(1)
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

  # A `gh` that keeps the releases of the tag in a file. As the real one, `create` refuses only when
  # one is public: next to a draft it makes a second release.
  def github_has(*releases)
    File.write(path('github.json'), JSON.generate(releases))
    stub_program('gh', <<~BASH)
      exec #{RbConfig.ruby} --disable-gems '#{path('gh.rb')}' "$@"
    BASH
    File.write(path('gh.rb'), <<~RUBY)
      require 'json'
      action, _tag, *rest = ARGV.drop(1)
      gems = rest.grep(/\\.gem\\z/)
      releases = JSON.parse(File.read('#{path('github.json')}'))
      release = releases.first
      case action
      when 'create'
        abort 'a release with the same tag name already exists' if releases.any? { |other| !other['draft'] }
        releases << { 'draft' => rest.include?('--draft'), 'gems' => gems }
      else
        abort 'release not found' unless release
        puts release['draft'] if action == 'view'
        abort 'asset under the same name already exists' if (release['gems'] & gems).any? && !rest.include?('--clobber')
        release['gems'] |= gems
        release['draft'] = false if rest.include?('--draft=false')
      end
      File.write('#{path('github.json')}', JSON.generate(releases))
    RUBY
  end

  def github_releases = JSON.parse(File.read(path('github.json')))
  def github_release(draft:, gems: []) = { 'draft' => draft, 'gems' => gems }

  describe 'the GitHub release' do
    let(:step) { steps.last }
    let(:complete) { github_release(draft: false, gems: [java_gem, ruby_gem]) }

    before do
      FileUtils.mkdir_p(path('bin'))
      File.write(path('bin/changelog-notes'), "#!/bin/sh\necho notes\n", perm: 0o755)
      [java_gem, ruby_gem].each { |gem| File.write(path(gem), '') }
    end

    def releases_after(*releases)
      github_has(*releases)
      ok, _outputs, log = run_step(step, 'GITHUB_SHA' => 'abc')
      raise log unless ok

      github_releases.map { |release| release.merge('gems' => release['gems'].sort) }
    end

    it 'is public and has both gems after the first run' do
      expect(releases_after).to eq([complete])
    end

    it 'is finished when an earlier run left it a draft, with or without a gem' do
      expect(releases_after(github_release(draft: true))).to eq([complete])
      expect(releases_after(github_release(draft: true, gems: [java_gem]))).to eq([complete])
    end

    it 'is left alone once it is public' do
      expect(releases_after(complete)).to eq([complete])
      expect(calls.grep(/\Agh release (?!view)/)).to be_empty
    end
  end

  describe 'the question whether a release is due' do
    let(:step) { jobs.fetch('version').fetch('steps').find { |candidate| candidate['id'] == 'v' } }

    def due(tagged:, draft:)
      github_has(*(draft.nil? ? [] : [github_release(draft: draft)]))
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

  it 'releases nothing from another branch than main' do
    step = jobs.fetch('version').fetch('steps').first
    expect(run_step(step, 'GITHUB_REF' => 'refs/heads/main').first).to be(true)
    ok, _, log = run_step(step, 'GITHUB_REF' => 'refs/heads/feat/x')
    expect(ok).to be(false)
    expect(log).to include('Releases are made from main')
    expect(jobs.except('version').values).to all(satisfy { |job| Array(job['needs']).intersect?(%w[version]) })
  end
end
