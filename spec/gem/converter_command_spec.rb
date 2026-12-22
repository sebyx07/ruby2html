# frozen_string_literal: true

require_relative 'render_spec_helper'
require 'tmpdir'

RSpec.describe Ruby2html::Converter::Command do
  around { |example| Dir.mktmpdir { |dir| Dir.chdir(dir) { example.run } } }

  let(:stdout) { StringIO.new }
  let(:stderr) { StringIO.new }

  def run(*argv, stdin: '')
    described_class.run(argv, stdin: StringIO.new(stdin), stdout:, stderr:)
  end

  def write(files)
    files.each do |path, content|
      FileUtils.mkdir_p(File.dirname(path))
      File.write(path, content)
    end
  end

  it 'prints the code of one file' do
    write('a.html' => '<p>é</p>')
    expect(run('a.html')).to eq(0)
    expect(stdout.string).to eq("p 'é'\n")
    expect(stderr.string).to eq('')
    expect(Dir['*']).to eq(['a.html'])
  end

  it 'reads stdin' do
    expect(run('-', stdin: '<p>a</p>')).to eq(0)
    expect(stdout.string).to eq("p 'a'\n")
    expect(run('-', stdin: "<p>a</p>\n</b>")).to eq(1)
    expect(stderr.string).to eq("stdin:2: </b> has no start tag\n")
  end

  it 'reads <% as text in .html files only' do
    write('a.html' => '<%# x %>', 'b.html.erb' => '<%# x %>')
    run('a.html', 'b.html.erb', '--stdout')
    expect(stdout.string).to eq("# a.html.rb\nplain '<%# x %>'\n# b.html.rb\n# x\n")
  end

  describe '--write' do
    it 'writes beside each template of a directory' do
      write('app/a.html.erb' => '<p>a</p>', 'app/b/_c.html.erb' => '<p>c</p>', 'app/d.html' => '<p>d</p>',
            'app/e.html+phone.erb' => '<p>e</p>', 'app/f.turbo_stream.erb' => '<p>f</p>', 'app/g.erb' => '<p>g</p>',
            'app/mail.text.erb' => 'x', 'app/h.html.slim' => 'p x', 'app/node_modules/i.html' => '<p>i</p>')
      expect(run('app', '--write')).to eq(0)
      expect(Dir['app/**/*.rb'].sort).to eq(
        %w[app/a.html.rb app/b/_c.html.rb app/d.html.rb app/e.html+phone.rb app/f.turbo_stream.rb app/g.html.rb]
      )
      expect(File.read('app/b/_c.html.rb')).to eq("p 'c'\n")
      expect(stdout.string.lines.map(&:chomp)).to include('app/a.html.erb -> app/a.html.rb', 'app/d.html -> app/d.html.rb')
      expect(stderr.string).to start_with("6 converted, 0 failed\nRails renders the .erb file while both exist")
      expect(Dir['app/**/*.{erb,html}'].size).to eq(8)
    end

    it 'overwrites nothing without --force' do
      write('a.html' => '<p>a</p>', 'a.html.rb' => 'mine')
      expect(run('a.html', '--write')).to eq(1)
      expect(File.read('a.html.rb')).to eq('mine')
      expect(stderr.string).to eq("a.html: a.html.rb exists: --force overwrites it\n0 converted, 1 failed\n")

      expect(run('a.html', '--write', '--force')).to eq(0)
      expect(File.read('a.html.rb')).to eq("p 'a'\n")
    end

    it 'deletes what it converted, and only that, with --delete' do
      write('a.html.erb' => '<p>a</p>', 'b.html.erb' => '<p>', 'c.html.erb' => '</p>', 'd.html.erb' => 'd', 'd.html.rb' => 'mine')
      expect(run('.', '--write', '--delete')).to eq(1)
      expect(Dir['*'].sort).to eq(%w[a.html.rb b.html.rb c.html.erb d.html.erb d.html.rb])
      expect(stderr.string).to end_with("2 converted, 2 failed\n")
    end
  end

  it 'goes on after a file that fails, and exits 1' do
    write('a.html' => "\n<b>", 'b.html' => '<p>b</p>', 'c.txt' => 'c')
    expect(run('a.html', 'b.html', 'c.txt', '--stdout')).to eq(1)
    expect(stdout.string).to eq("# b.html.rb\np 'b'\n")
    expect(stderr.string).to eq(<<~TEXT)
      a.html:2: <b> is still open at the end of the file on line 2
      c.txt: not an HTML template (.html.erb or .html)
      1 converted, 2 failed
    TEXT
  end

  it 'does nothing and exits 2 when a file does not exist' do
    write('a.html' => '<p>a</p>')
    expect(run('a.html', 'no/such.html', 'nor/this', '--write')).to eq(2)
    expect(Dir['*']).to eq(%w[a.html])
    expect(stderr.string).to start_with("ruby2html convert: no such file or directory: no/such.html, nor/this\nUsage: ")
  end

  it 'exits 1 for a NUL byte, and prints no code' do
    write('a.html' => "<script>\n#\0{throw :ran}\n</script>")
    expect(run('a.html')).to eq(1)
    expect(stdout.string).to eq('')
    expect(stderr.string).to eq("a.html:2: the file has a NUL byte\n")
  end

  it 'keeps the name of a file in the comment above its code' do
    skip 'no such file name on Windows' if Gem.win_platform?
    write("a\nthrow :ran\n.html" => 'a', 'b.html' => 'b')
    expect(run('.', '--stdout')).to eq(0)
    expect(stdout.string).to eq("# ./a?throw :ran?.html.rb\nplain 'a'\n# b.html.rb\nplain 'b'\n".sub('./', ''))
  end

  it 'writes nothing with --check' do
    write('a.html' => '<p>a</p>', 'b.html' => '</p>')
    expect(run('.', '--check')).to eq(1)
    expect(stdout.string).to eq('')
    expect(stderr.string).to eq("b.html:1: </p> has no start tag\n1 can be converted, 1 failed\n")
    expect(Dir['*'].sort).to eq(%w[a.html b.html])
  end

  it 'takes bare names for locals in partials only' do
    skip 'needs Prism' unless Ruby2html::Converter::RubyCode.prism?
    write('_a.html.erb' => '<%= title %>', 'a.html.erb' => '<%= title %>')
    run('_a.html.erb', 'a.html.erb', '--stdout')
    expect(stdout.string).to eq("# _a.html.rb\nplain title\n# a.html.rb\nplain self.title\n")
    expect(stderr.string).to start_with('_a.html.erb: line 1: `title` is taken for a local variable')
  end

  it 'explains bad usage and exits 2' do
    write('a.html' => '<p>a</p>', 'b.html' => '<p>b</p>')
    {
      [] => 'a file, a directory or - for stdin',
      ['.'] => '--write, --check or --stdout for more than one file',
      %w[a.html b.html] => '--write, --check or --stdout for more than one file',
      %w[a.html --delete] => '--delete only makes sense with --write',
      %w[a.html --stdout --force] => '--force only makes sense with --write',
      %w[- --write] => '- (stdin) can only be converted to stdout',
      %w[--nope] => 'invalid option: --nope'
    }.each do |argv, message|
      stderr.truncate(0)
      expect(run(*argv)).to eq(2), argv.inspect
      expect(stderr.string).to include(message, 'Usage: ruby2html convert')
    end
    expect(Dir['*'].sort).to eq(%w[a.html b.html])
  end

  it 'shows its options with --help' do
    expect(run('--help')).to eq(0)
    expect(stdout.string).to include('Usage: ruby2html convert', '--write', '--check')
  end
end
