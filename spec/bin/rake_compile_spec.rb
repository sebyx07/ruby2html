# frozen_string_literal: true

require 'fileutils'
require 'open3'
require 'rbconfig'
require 'tmpdir'

# `rake compile` with the real Rakefile, on a copy whose extension is one small C file.
RSpec.describe 'rake compile' do
  let(:root) { File.expand_path('../..', __dir__) }
  let(:project) { Dir.mktmpdir('rake-compile') }

  before do
    %w[Rakefile ruby2html.gemspec lib/gem/ruby2html/version.rb].each do |file|
      FileUtils.mkdir_p(File.dirname(File.join(project, file)))
      FileUtils.cp(File.join(root, file), File.join(project, file))
    end
    write('ext/ruby2html/extconf.rb', "require 'mkmf'\ncreate_makefile('ruby2html/ruby2html')\n")
    write('ext/ruby2html/ruby2html.c', "void Init_something_else(void) {}\n") # builds, does not load
  end

  after { FileUtils.rm_rf(project) }

  def write(path, content)
    FileUtils.mkdir_p(File.dirname(File.join(project, path)))
    File.write(File.join(project, path), content)
  end

  def rake_compile(env: {}, ruby: [], rake: [])
    env = { 'RUBY2HTML_DISABLE_EXT' => nil, 'RUBY2HTML_NO_SIMD' => nil, 'CI' => nil }.merge(env)
    Open3.capture2e(env, RbConfig.ruby, *ruby, Gem.bin_path('rake', 'rake'), 'compile', *rake, chdir: project)
  end

  # The build tree a run would use, without building. A tree is configured once: whatever has to
  # reach the Makefile must lead to another tree.
  def build_tree(**options)
    out, status = rake_compile(rake: ['--dry-run'], **options)
    raise out unless status.success?

    trees = out.scan(%r{tmp/ext/(\w+)/}).flatten.uniq
    trees.size == 1 ? trees.first : raise("expected one build tree, got #{trees}:\n#{out}")
  end

  it 'has a build tree for each Ruby installation, build variant and set of sources, and reuses it' do
    write('other_ruby.rb', "require 'rbconfig'\nRbConfig::CONFIG['prefix'] = '/opt/another-ruby'\n")
    first, again, other_ruby, scalar = [
      {}, {}, { ruby: ['-r./other_ruby'] }, { env: { 'RUBY2HTML_NO_SIMD' => '1' } }
    ].map { |options| Thread.new { build_tree(**options) } }.map(&:value)
    write('ext/ruby2html/added.c', "int r2h_added(void) { return 1; }\n")
    new_source = build_tree

    expect(again).to eq(first)
    expect([first, other_ruby, scalar, new_source].uniq.size).to eq(4)
  end

  it 'fails when the extension was built but does not load, instead of leaving the specs to pure Ruby' do
    out, status = rake_compile

    expect(out).to include('the C extension was built but does not load')
    expect(status).not_to be_success
    expect(File).to exist(File.join(project, "lib/ruby2html/ruby2html.#{RbConfig::CONFIG['DLEXT']}"))
  end

  it 'builds nothing with RUBY2HTML_DISABLE_EXT=1' do
    out, status = rake_compile(env: { 'RUBY2HTML_DISABLE_EXT' => '1' })

    expect(status).to be_success
    expect(out).to include('skipping the C extension')
    expect(out).not_to match(/compiling|extconf/)
  end
end
