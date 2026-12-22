# frozen_string_literal: true

require_relative 'render_spec_helper'
require 'open3'
require 'tmpdir'

RSpec.describe Ruby2html::CLI do
  let(:stdout) { StringIO.new }
  let(:stderr) { StringIO.new }

  def run(*argv, stdin: '')
    described_class.run(argv, stdin: StringIO.new(stdin), stdout:, stderr:)
  end

  it 'lists the commands with help, and explains one with help COMMAND or --help' do
    [['help'], ['--help'], ['-h']].each do |argv|
      stdout.truncate(0)
      expect(run(*argv)).to eq(0)
      expect(stdout.string).to include('convert', 'lint', 'render', 'version')
    end
    { %w[help convert] => 'Usage: ruby2html convert', %w[render --help] => 'Usage: ruby2html render',
      %w[help version] => 'Usage: ruby2html version' }.each do |argv, usage|
      stdout.truncate(0)
      expect(run(*argv)).to eq(0)
      expect(stdout.string).to include(usage)
    end
    expect(stderr.string).to eq('')
  end

  it 'exits 2 without a command or with an unknown one, naming the nearest' do
    expect(run).to eq(2)
    expect(run('xyzzy')).to eq(2)
    expect(run('help', 'xyzzy')).to eq(2)
    expect(stderr.string).not_to include('Did you mean')
    expect(run('convrt')).to eq(2)
    expect(stderr.string).to include('unknown command "convrt". Did you mean "convert"?')
    expect(stdout.string).to eq('')
  end

  it 'passes the arguments, the streams and the exit status of a command on' do
    expect(run('convert', '-', stdin: '<p>a</p>')).to eq(0)
    expect(stdout.string).to eq("p 'a'\n")
    expect(run('convert', '-', stdin: '</p>')).to eq(1)
    expect(run('convert')).to eq(2)
  end

  it 'shows the version, the implementation in use and the Ruby' do
    expect(run('version')).to eq(0)
    expect(run('--version')).to eq(0)
    expect(stdout.string.lines.uniq.size).to eq(1)
    implementation = Ruby2html.native? ? 'native: C extension' : 'pure Ruby'
    expect(stdout.string).to include("ruby2html #{Ruby2html::VERSION} (#{implementation}", "Ruby #{RUBY_VERSION}")
    engine = RUBY_ENGINE == 'ruby' ? '; Ruby ' : "; #{RUBY_ENGINE} #{RUBY_ENGINE_VERSION}, Ruby "
    expect(stdout.string).to include(engine)
  end

  describe 'render' do
    it 'renders ruby2html code from stdin or a file' do
      expect(run('render', '-', stdin: "h1 'a < b'\n2.times { |i| br id: i }")).to eq(0)
      expect(stdout.string).to eq("<h1>a &lt; b</h1><br id=\"0\" /><br id=\"1\" />\n")

      Dir.mktmpdir do |dir|
        File.write("#{dir}/page.html.rb", "p File.basename(__FILE__), title: 'é'\n")
        expect(run('render', "#{dir}/page.html.rb")).to eq(0)
      end
      expect(stdout.string).to end_with("<p title=\"é\">page.html.rb</p>\n")
    end

    it 'runs the code without any variable of the command in it' do
      expect(run('render', '-', stdin: 'plain local_variables.grep_v(/\\A__/).inspect')).to eq(0)
      expect(stdout.string).to eq("[]\n")
    end

    it 'indents with --pretty' do
      expect(run('render', '-', '--pretty', stdin: "div { p 'a' }")).to eq(0)
      expect(stdout.string).to eq("<div>\n  <p>a</p>\n</div>\n")
    end

    it 'says how to get --pretty when htmlbeautifier is missing' do
      cli = described_class.new(StringIO.new("p 'a'"), stdout, stderr)
      allow(cli).to receive(:require).with('htmlbeautifier').and_raise(LoadError)
      expect(cli.run(%w[render - --pretty])).to eq(1)
      expect(stderr.string).to eq("ruby2html render: --pretty needs the htmlbeautifier gem: gem install htmlbeautifier\n")
      expect(stdout.string).to eq('')
    end

    it 'reports what is wrong with the code, and where' do
      expect(run('render', '-', stdin: "p 'a'\n\nnope")).to eq(1)
      expect(stderr.string).to start_with('ruby2html render: stdin:3: undefined local variable or method').and include('NameError')
      expect(run('render', '-', stdin: 'p (')).to eq(1)
      expect(stderr.string).to match(/^ruby2html render: .*stdin:1/)
      expect(stdout.string).to eq('')
    end

    it 'takes exactly one file' do
      expect(run('render')).to eq(2)
      expect(run('render', 'a', 'b')).to eq(2)
      expect(run('render', '-', '--nope')).to eq(2)
      expect(stderr.string).to eq(<<~TEXT)
        ruby2html render: it takes one file, or - for stdin (0 given)
        Usage: ruby2html render FILE|- [--pretty]
        ruby2html render: it takes one file, or - for stdin (2 given)
        Usage: ruby2html render FILE|- [--pretty]
        ruby2html render: invalid option: --nope
        Usage: ruby2html render FILE|- [--pretty]
      TEXT
    end

    it 'reports a file it cannot read without the names of C functions' do
      Dir.mktmpdir { |dir| expect(run('render', dir)).to eq(1) }
      expect(stderr.string).to match(/\Aruby2html render: \S.* - \S+\n\z/)
      expect(stderr.string).not_to include('@')
    end
  end

  it 'exits 2 for a file that does not exist, whatever the command' do
    %w[convert lint render].each do |command|
      stderr.truncate(0)
      stderr.rewind
      expect(run(command, 'no/such.html.rb')).to eq(2)
      expect(stderr.string).to start_with("ruby2html #{command}: no such file or directory: no/such.html.rb\n")
    end
    expect(stdout.string).to eq('')
  end

  describe 'the executable' do
    let(:command) { [RbConfig.ruby, "-I#{File.expand_path('../../lib/gem', __dir__)}", File.expand_path('../../exe/ruby2html', __dir__)] }

    it 'exits with the status of the command' do
      _, error, status = Open3.capture3(*command, 'convrt')
      expect(status.exitstatus).to eq(2)
      expect(error).to include('Did you mean "convert"?')
      output, = Open3.capture2(*command, 'convert', '-', stdin_data: '<p>a</p>')
      expect(output).to eq("p 'a'\n")
    end

    # In this process Rails may be loaded, and hide a call to one of its core extensions.
    it 'converts and renders in a process without Rails' do
      root = File.expand_path('../..', __dir__)
      paths = Ruby2html::Converter::RubyCode.prism? ? %w[app/views public] : %w[public]
      code, error, status = Open3.capture3(*command, 'convert', *paths, '--stdout', chdir: root)
      expect(error).to match(/^\d+ converted, 0 failed$/)
      expect(status.exitstatus).to eq(0)
      expect(code).to include('# public/404.html.rb')

      code, = Open3.capture2(*command, 'convert', 'public/404.html', chdir: root)
      html, error, status = Open3.capture3(*command, 'render', '-', stdin_data: code)
      expect([error, status.exitstatus]).to eq(['', 0])
      expect(html).to start_with('<!DOCTYPE html>').and include('<div class="dialog">')
    end

    { 'a little' => 'p 1', 'a lot' => "20_000.times { p 'a line of text' }" }.each do |much, code|
      it "ends quietly when its reader has gone, with #{much} to print" do
        Open3.popen3(*command, 'render', '-') do |stdin, stdout, stderr, process|
          stdout.close
          stdin.write(code)
          stdin.close
          expect(stderr.read).to eq('')
          # TruffleRuby lets the signal end the process.
          expect(process.value.exitstatus || Signal.signame(process.value.termsig)).to eq(0).or eq('PIPE')
        end
      end
    end

    it 'keeps the status of a command that is done when its reader has gone' do
      Dir.mktmpdir do |dir|
        { 'a.html' => 'a', 'b.html' => '</p>', 'c.html' => 'c' }.each { |name, html| File.write("#{dir}/#{name}", html) }
        reader, writer = IO.pipe
        reader.close
        system(*command, 'convert', dir, '--write', out: writer, err: File::NULL)
        skip 'TruffleRuby lets the signal end the process' if $?.signaled?

        expect($?.exitstatus).to eq(1)
        expect(Dir.children(dir).grep(/rb/).sort).to eq(%w[a.html.rb c.html.rb])
      end
    end

    it 'reports output that cannot be written' do
      skip 'no /dev/full' unless File.exist?('/dev/full')

      reader, writer = IO.pipe
      system(*command, 'help', out: '/dev/full', err: writer)
      writer.close
      expect(reader.read).to match(/\Aruby2html: No space left on device.*\n\z/)
      expect($?.exitstatus).to eq(1)
    end
  end
end
