# frozen_string_literal: true

require 'date'
require 'fileutils'
require 'open3'
require 'rbconfig'
require 'tmpdir'

# CHANGELOG.md is an index of docs/changelog/, one page per release. The release workflow takes the
# notes of the GitHub release from those pages, so a page that is missing or misnamed fails here
# first, not in the middle of a release.
RSpec.describe 'the changelog' do
  let(:root) { File.expand_path('../..', __dir__) }
  let(:index) { File.read(File.join(root, 'CHANGELOG.md'), encoding: 'UTF-8') }
  let(:rows) { index.scan(%r{^\| \[([^\]]+)\]\(docs/changelog/([^)]+)\.md\) \| (\S*) ?\|}) }
  let(:pages) { Dir.children(File.join(root, 'docs/changelog')).map { |file| File.basename(file, '.md') } }
  let(:version) { File.read(File.join(root, 'lib/gem/ruby2html/version.rb'))[/VERSION = '([^']+)'/, 1] }

  def run_script(name, *args, env: {})
    Open3.capture2e(env, RbConfig.ruby, File.join(root, 'bin', name), *args)
  end

  it 'links every page once, and only pages that exist' do
    expect(index.scan(%r{^\| \[[^\]]+\]\(docs/changelog/([^)]+)\.md\)}).flatten).to match_array(pages)
  end

  it 'lists the releases newest first, under the version and date of their page' do
    releases = rows.select { |name, _page, _date| name.match?(/\A\d+\.\d+\.\d+\z/) }
    versions = releases.map(&:first)
    expect(versions).to eq(versions.sort_by { |name| Gem::Version.new(name) }.reverse)
    releases.each do |name, page, date|
      title = File.open(File.join(root, "docs/changelog/#{page}.md"), &:gets).chomp
      expect([page, title]).to eq([name, "# #{name} - #{date}"])
    end
  end

  it 'has notes for the current version' do
    notes, status = run_script('changelog-notes', "v#{version}")
    expect(status).to be_success, notes
    expect(notes).not_to start_with('# ')
    expect(notes).to match(/^## (Added|Changed|Fixed|Removed|Security)$/)
  end

  it 'refuses a version without a page, and a path' do
    expect(run_script('changelog-notes', '99.0.0')).to match(['docs/changelog/99.0.0.md not found' + "\n", have_attributes(success?: false)])
    expect(run_script('changelog-notes', '../../README')).to match([/not a version/, have_attributes(success?: false)])
  end

  describe 'bin/prepare-release' do
    around { |example| Dir.mktmpdir('prepare-release') { |dir| @copy = dir; example.run } }

    before do
      %w[CHANGELOG.md Gemfile.lock .ruby-version lib/gem/ruby2html/version.rb docs/changelog .github/ISSUE_TEMPLATE/bug_report.yml].each do |name|
        FileUtils.mkdir_p(File.dirname(copy(name)))
        FileUtils.cp_r(File.join(root, name), copy(name))
      end
      File.write(copy('docs/changelog/unreleased.md'), "# Unreleased\n\n## Fixed\n\n- A \\1 bug.\n")
    end

    def copy(name) = File.join(@copy, name)
    def prepare(*args) = run_script('prepare-release', *args, env: { 'RUBY2HTML_ROOT' => @copy })
    def snapshot = Dir.glob("#{@copy}/**/*", File::FNM_DOTMATCH).select { |file| File.file?(file) }.sort.map { |file| [file, File.read(file)] }

    it 'moves the notes to a page of their own and bumps the version' do
      out, status = prepare('99.1.0', 'A bug less')
      expect(status).to be_success, out

      today = Date.today.iso8601
      expect(File.read(copy('lib/gem/ruby2html/version.rb'))).to include("VERSION = '99.1.0'")
      expect(File.read(copy('docs/changelog/99.1.0.md')))
        .to eq("# 99.1.0 - #{today}\n\n## Fixed\n\n- A \\1 bug.\n\n[All commits since #{version}](https://github.com/sebyx07/ruby2html/compare/v#{version}...v99.1.0)\n")
      expect(File.read(copy('docs/changelog/unreleased.md'))).to eq("# Unreleased\n")
      expect(File.read(copy('CHANGELOG.md'))).to include("not on RubyGems yet |\n| [99.1.0](docs/changelog/99.1.0.md) | #{today} | A bug less |\n| [#{version}]")
      expect(File.read(copy('.github/ISSUE_TEMPLATE/bug_report.yml'))).to include('ruby2html 99.1.0, ruby ')
    end

    it 'changes nothing when it cannot do all of it' do
      before = snapshot
      [['1.0.0', 'x'], [version, 'x'], ['99.1', 'x'], ['99.1.0', ' '], ['99.1.0', 'a | b'], ['99.1.0']].each do |args|
        expect(prepare(*args).last).not_to be_success, args.inspect
      end
      expect(snapshot).to eq(before)

      ["# Unreleased\n", "# Unreleased\n\n## Changed\n\n<!--\n- nothing yet\n-->\n"].each do |empty|
        File.write(copy('docs/changelog/unreleased.md'), empty)
        expect(prepare('99.1.0', 'x')).to match([/nothing to release/, have_attributes(success?: false)])
      end
    end
  end
end
