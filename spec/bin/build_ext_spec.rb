# frozen_string_literal: true

require 'fileutils'
require 'open3'
require 'rbconfig'
require 'tmpdir'

# The real script in a project whose extension is one small C file.
RSpec.describe 'bin/build-ext' do
  let(:project) { Dir.mktmpdir('build-ext') }

  before do
    FileUtils.mkdir_p([File.join(project, 'bin'), File.join(project, 'ext/ruby2html')])
    FileUtils.cp(File.expand_path('../../bin/build-ext', __dir__), File.join(project, 'bin'))
    File.write(File.join(project, 'ext/ruby2html/extconf.rb'), "require 'mkmf'\ncreate_makefile('ruby2html/ruby2html')\n")
    File.write(File.join(project, 'ext/ruby2html/ruby2html.c'), "void Init_ruby2html(void) {}\n")
  end

  after { FileUtils.rm_rf(project) }

  it 'builds into two output directories at the same time' do
    # Each build starts by deleting its build tree, so with a shared one they break each other.
    results = %w[a b].map do |out|
      Thread.new { Open3.capture2e(RbConfig.ruby, File.join(project, 'bin/build-ext'), "--out=#{project}/#{out}") }
    end.map(&:value)

    results.each { |out, status| expect(status).to be_success, out }
    expect(Dir.children(File.join(project, 'tmp/ext-build')).size).to eq(2)
    expect(Dir[File.join(project, "{a,b}/ruby2html.#{RbConfig::CONFIG['DLEXT']}")].size).to eq(2)
  end
end
