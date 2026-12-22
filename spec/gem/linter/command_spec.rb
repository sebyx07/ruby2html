# frozen_string_literal: true

require_relative '../linter_spec_helper'
require 'json'
require 'open3'
require 'rbconfig'
require 'stringio'
require 'tmpdir'

LinterSpecHelper.describe Ruby2html::Linter::Command do
  let(:stdout) { StringIO.new }
  let(:stderr) { StringIO.new }

  around { |example| Dir.mktmpdir { |directory| Dir.chdir(directory) { example.run } } }

  def write(files)
    files.each do |path, source|
      FileUtils.mkdir_p(File.dirname(path))
      File.write(path, source)
    end
  end

  def run(*argv)
    [stdout, stderr].each { |io| io.reopen(+'') }
    described_class.run(argv, stdin: StringIO.new, stdout: stdout, stderr: stderr)
  end

  def reported
    stdout.string.scan(/^(\S+): \w+ \[/).flatten
  end

  it 'prints the place, the message, the line and the fix' do
    write('app/views/a.html.rb' => "div do\n\th1 'x'; 'y'\nend\n")
    expect(run).to eq(1)
    expect(stdout.string).to eq(<<~TEXT)
      app/views/a.html.rb:2:10: error [lost-text] nothing writes this string: only the value of a block that wrote nothing becomes content
        \th1 'x'; 'y'
        \t        ^
        fix: write it: `plain 'y'`

      1 file checked: 1 error
    TEXT
    expect(stderr.string).to be_empty
  end

  it 'exits 0 when there is nothing to report' do
    write('app/views/a.html.rb' => "h1 'x'")
    expect(run).to eq(0)
    expect(stdout.string).to eq("1 file checked, no offenses\n")
  end

  it 'sums the offenses up by severity' do
    write('a.html.rb' => "t('.a')\nt('.b')\ndiv @a.html_safe\nimg src: 'a.png'\nimg src: 'b.png'")
    run
    expect(stdout.string).to end_with("1 file checked: 2 errors, 1 warning, 2 info\n")
  end

  describe 'which files' do
    let(:offense) { "t('.x')" }

    it 'checks app when there is one, else everything below' do
      write('app/a.html.rb' => offense, 'other/b.html.rb' => offense)
      run
      expect(reported).to eq(['app/a.html.rb:1:1'])
      FileUtils.rm_r('app')
      run
      expect(reported).to eq(['other/b.html.rb:1:1'])
    end

    it 'skips vendored, temporary and hidden directories, unless asked for' do
      write('a.html.rb' => offense, 'vendor/b.html.rb' => offense, 'x/node_modules/c.html.rb' => offense, 'tmp/d.html.rb' => offense,
            '.cache/e.html.rb' => offense, 'template/f.html.rb' => offense)
      run
      expect(reported).to eq(['a.html.rb:1:1', 'template/f.html.rb:1:1'])
      run('vendor')
      expect(reported).to eq(['vendor/b.html.rb:1:1'])
    end

    it 'takes files and directories, and ignores files that are not Ruby' do
      write('x/a.html.rb' => offense, 'x/b.html.rb' => offense, 'y/c.html.rb' => offense, 'd.html.erb' => '<%= html(self) { %>')
      run('x/a.html.rb', 'y', 'x/a.html.rb', 'd.html.erb')
      expect(reported).to eq(['x/a.html.rb:1:1', 'y/c.html.rb:1:1'])
    end

    it 'follows a symbolic link it is given, but none inside a directory' do
      write('real/a.html.rb' => offense)
      begin
        File.symlink('real', 'link')
        File.symlink('.', 'real/loop')
      rescue NotImplementedError, SystemCallError
        skip 'no symbolic links here'
      end
      run('link')
      expect(reported).to eq(['link/a.html.rb:1:1'])
      run
      expect(reported).to eq(['real/a.html.rb:1:1'])
    end
  end

  describe 'across files' do
    it 'finds components through base classes in other files' do
      write('app/components/a_card.rb' => "class ACard < UI::Panel\n  def view_template = t('.a')\nend",
            'app/components/ui/panel.rb' => "module UI\n  class Panel < ApplicationComponent\n  end\nend",
            'app/components/application_component.rb' => "class ApplicationComponent < Ruby2html::Component\nend",
            'app/components/other.rb' => "class Other < Foreign::Component\n  def view_template = t('.b')\nend",
            'app/models/post.rb' => "class Post < ApplicationRecord\n  def call = t('.c')\nend")
      run
      expect(reported).to eq(['app/components/a_card.rb:2:23'])
    end

    it 'knows the methods a component gets from other files' do
      write('app/components/card.rb' => "class Card < Base\n  def view_template = div { title 'a', 'b'; button 'a', 'b' }\nend",
            'app/components/base.rb' => "class Base < Ruby2html::Component\n  include Buttons\n  def title(a, b) = h1(a)\nend",
            'app/components/concerns/buttons.rb' => "module Buttons\n  def button(text, url) = a(text, href: url)\nend")
      expect(run).to eq(0), stdout.string
    end

    # What an editor and a pre-commit hook ask for.
    describe 'for a single file' do
      before do
        write('app/components/a_card.rb' => "class ACard < UI::Panel\n  def view_template = div { button 'a', 'b'; b 'x'; t('.a') }\nend",
              'app/components/ui/panel.rb' => "module UI\n  class Panel < ApplicationComponent\n    include Buttons\n    def call = t('.p')\n  end\nend",
              'app/components/buttons.rb' => "module Buttons\n  def button(text, url) = a(text, href: url)\nend",
              'app/components/application_component.rb' => "class ApplicationComponent < Ruby2html::Component\nend",
              'app/helpers/frames.rb' => 'Ruby2html.register_output_helper :turbo_frame_tag',
              'app/views/a.html.rb' => "turbo_frame_tag('a') { p 1 }\nt('.x')")
      end

      it 'finds what a run over the app finds in it, and nothing in the others' do
        run
        expect(reported).to eq(['app/components/a_card.rb:2:53', 'app/components/ui/panel.rb:4:16', 'app/views/a.html.rb:2:1'])
        run('app/components/a_card.rb')
        expect(reported).to eq(['app/components/a_card.rb:2:53'])
        expect(stdout.string).to end_with("1 file checked: 1 error\n")
        run('app/views/a.html.rb')
        expect(reported).to eq(['app/views/a.html.rb:2:1'])
      end

      it 'knows the app of a file from any working directory' do
        path = File.expand_path('app/components/a_card.rb')
        Dir.mktmpdir { |elsewhere| Dir.chdir(elsewhere) { run(path) } }
        expect(reported).to eq(["#{path}:2:53"])
      end

      it 'reads the config of the app the file is in, as in a repository with several' do
        write('shop/app/views/a.html.rb' => "icon_tag('a') { p 1 }\nbutton_tag 'x'\ncsrf_meta_tags",
              'shop/config/initializers/a.rb' => 'Ruby2html.register_output_helper :button_tag',
              'config/initializers/b.rb' => 'Ruby2html.register_output_helper :csrf_meta_tags')
        run('shop/app/views/a.html.rb')
        expect(reported).to be_empty
      end

      it 'looks around in a project without an app directory' do
        FileUtils.mv('app', 'lib')
        write('Gemfile' => '')
        run('lib/components/a_card.rb')
        expect(reported).to eq(['lib/components/a_card.rb:2:53'])
      end

      it 'does not search a directory that is no project' do
        FileUtils.mv('app', 'lib')
        expect(run('lib/components/a_card.rb')).to eq(0)
      end
    end

    it 'reads the registered output helpers of the app' do
      write('app/views/a.html.rb' => "turbo_frame_tag('a') { p 1 }\nbutton_tag 'x'",
            'config/initializers/ruby2html.rb' => "Ruby2html.register_output_helper :turbo_frame_tag, 'other'")
      run
      expect(reported).to eq(['app/views/a.html.rb:2:1'])
      expect(run('--output-helper', 'button_tag,x')).to eq(0)
    end
  end

  describe 'options' do
    before { write('app/a.html.rb' => "t('.x')\ndiv @a.html_safe\nimg src: 'x'") }

    it 'selects rules' do
      run('--only', 'lost-output,img-alt')
      expect(reported).to eq(['app/a.html.rb:1:1', 'app/a.html.rb:3:1'])
      run('--except', 'lost-output', '--except=img-alt')
      expect(reported).to eq(['app/a.html.rb:2:8'])
    end

    it 'fails from the given severity on' do
      expect(run('--only', 'img-alt')).to eq(0)
      expect(run('--only', 'img-alt', '--fail-level', 'info')).to eq(1)
      expect(run('--only', 'unsafe-html')).to eq(1)
      expect(run('--only', 'unsafe-html', '--fail-level', 'error')).to eq(0)
      expect(run('--only', 'lost-output', '--fail-level', 'error')).to eq(1)
    end

    it 'lists the rules' do
      expect(run('--list-rules')).to eq(0)
      expect(stdout.string.lines.map { |line| line.split.first }).to eq(Ruby2html::Linter::Rules.ids)
      expect(stdout.string).to match(/^unsafe-html +warning +component, raw or html_safe/)
    end

    it 'shows the help' do
      expect(run('--help')).to eq(0)
      expect(stdout.string).to include('Usage: ruby2html lint [PATH]...', '--fail-level', 'ruby2html:disable')
    end
  end

  describe 'usage errors' do
    {
      ['--nope'] => 'invalid option: --nope',
      ['--format', 'xml'] => 'invalid argument: --format xml',
      ['--fail-level', 'fatal'] => 'invalid argument: --fail-level fatal',
      ['--only', 'nope'] => 'unknown rule: nope',
      ['nope.html.rb'] => 'no such file or directory: nope.html.rb'
    }.each do |argv, message|
      it "exits 2 for #{argv.join(' ')}" do
        expect(run(*argv)).to eq(2)
        expect(stderr.string).to eq("ruby2html lint: #{message}\nUsage: ruby2html lint [PATH]... [options]\n")
        expect(stdout.string).to be_empty
      end
    end

    it 'exits 2 without Prism' do
      allow(Ruby2html::RailsComponents::TemplateCompiler).to receive(:available?).and_return(false)
      expect(run).to eq(2)
      expect(stderr.string).to match(/\Aruby2html lint: .*needs Prism/)
    end
  end

  # The specs run with ActiveSupport loaded, the executable without.
  it 'finds one offense of every rule in a process without Rails' do
    write('app/a.html.rb' => <<~'RUBY')
      t('.title')
      div { h2 'x'; 'y' }
      li link_to('x', '/')
      h1 title
      div 'a', 'b'
      div('a') { p 'b' }
      br 'x'
      self.div 'x'
      div 'x y': 1
      div class: 'a', class: 'b'
      div aria_label: 'x'
      script 'a < b'
      svg { |s| s.script "f('#{@name}')" }
      div @name.html_safe
      form_with(url: params[:u]) { |f| f.submit }
      @links.each { |link| a link.name, href: 'javascript:x()' }
      div id: 'a'; div id: 'a'
      img src: 'a.png'
    RUBY
    root = File.expand_path('../../..', __dir__)
    script = 'abort "ActiveSupport is loaded" if defined?(ActiveSupport); load ARGV.shift'
    output, status = Open3.capture2e(RbConfig.ruby, '-I', File.join(root, 'lib/gem'), '-e', script, File.join(root, 'exe/ruby2html'), 'lint')
    expect(output.scan(/^app\/a\.html\.rb:\d+:\d+: \w+ \[([\w-]+)\]/).flatten).to match_array(Ruby2html::Linter::Rules.ids), output
    expect(status.exitstatus).to eq(1)
  end

  it 'leaves a closed pipe to the CLI' do
    allow(stdout).to receive(:print).and_raise(Errno::EPIPE)
    expect { run }.to raise_error(Errno::EPIPE)
  end

  it 'exits 2 when a file cannot be read' do
    write('app/a.html.rb' => "p 'x'")
    allow(File).to receive(:binread).and_raise(Errno::EACCES, 'app/a.html.rb')
    expect(run).to eq(2)
    expect(stderr.string).to eq("ruby2html lint: Permission denied - app/a.html.rb\n")
  end

  it 'exits 2 when a directory below the given one cannot be read' do
    write('app/a.html.rb' => "p 'x'", 'app/views/b.html.rb' => "t('.x')")
    File.chmod(0, 'app/views')
    skip 'this user can read everything' if File.readable?('app/views')
    expect(run).to eq(2)
    expect(stderr.string).to match(%r{\Aruby2html lint: Permission denied - .*app/views\n\z})
    expect(stdout.string).to be_empty
  ensure
    File.chmod(0o755, 'app/views')
  end

  describe 'formats' do
    it 'prints a file name that the locale left in another encoding' do
      write('é.html.rb' => "t('é')")
      skip 'this Ruby finds no file by such a name' unless File.exist?('é.html.rb'.b) # JRuby 10.0
      %w[text json github].each do |format|
        expect(run('é.html.rb'.b, '--format', format)).to eq(1)
        expect(stdout.string).to include('é.html.rb', "t('é')")
      end
    end

    it 'prints JSON' do
      write('app/a.html.rb' => "t('.é')")
      expect(run('--format', 'json')).to eq(1)
      report = JSON.parse(stdout.string)
      expect(report['files']).to eq(1)
      expect(report['offenses']).to match([a_hash_including('path' => 'app/a.html.rb', 'line' => 1, 'column' => 1, 'rule' => 'lost-output',
                                                            'severity' => 'error', 'source_line' => "t('.é')")])
      expect(report['offenses'].first.keys).to include('message', 'hint')
    end

    it 'prints GitHub annotations' do
      skip 'no such file name on Windows' if Gem.win_platform?
      write('app/a,b:c.html.rb' => "div { h1 'x'; \"100%\n\" }\nimg src: 'x'")
      expect(run('--format', 'github')).to eq(1)
      expect(stdout.string.lines(chomp: true)).to match([
        a_string_starting_with('::error file=app/a%2Cb%3Ac.html.rb,line=1,col=15,title=ruby2html lost-text::nothing writes this string: only')
          .and(end_with('%0Afix: write it: `plain ...`')),
        a_string_starting_with('::notice file=app/a%2Cb%3Ac.html.rb,line=3,col=1,title=ruby2html img-alt::')
      ])
    end

    it 'escapes percent signs in messages' do
      write('app/a.html.rb' => "div { h1 'x'; '100%' }")
      run('--format', 'github')
      expect(stdout.string).to include("%0Afix: write it: `plain '100%25'`")
    end
  end
end
