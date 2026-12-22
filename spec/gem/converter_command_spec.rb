# frozen_string_literal: true

require_relative 'render_spec_helper'
require 'open3'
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

  # Neither a template nor a file it would replace may be lost.
  describe 'the files that are there' do
    def files
      paths = Dir.glob('**/*', File::FNM_DOTMATCH).select { |path| File.file?(path) }.sort
      paths.zip(paths.map { |path| File.read(path) }).to_h
    end

    # Runs the block while the command converts, before it writes.
    def meanwhile
      allow(Ruby2html::Converter).to receive(:new).and_wrap_original do |original, *arguments, **options|
        yield
        original.call(*arguments, **options)
      end
    end

    it 'stay when two templates would become the same file' do
      before = { 'a.htm' => '<p>1</p>', 'a.html' => '<p>2</p>', 'c/B.html' => '<p>3</p>', 'c/b.erb' => '<p>4</p>', 'd.html' => '<p>5</p>', 'a.html.rb' => 'mine' }
      write(before)
      expect(run('.', '--write', '--force', '--delete')).to eq(1)
      expect(files).to eq(before.except('d.html').merge('d.html.rb' => "p '5'\n"))
      expect(stderr.string).to eq(<<~TEXT)
        a.htm: a.html is converted to a.html.rb as well: rename one of them
        a.html: a.htm is converted to a.html.rb as well: rename one of them
        c/B.html: c/b.erb is converted to c/b.html.rb as well: rename one of them
        c/b.erb: c/B.html is converted to c/B.html.rb as well: rename one of them
        1 converted, 4 failed
      TEXT
      expect(run('a.htm', 'a.html', '--check')).to eq(1)
    end

    # On macOS `É.html` and `é.htm` have one target. No comparison of names
    # knows that for sure, so here they pass it.
    it 'stay when only the file system knows that two targets are one' do
      write('a.htm' => '<p>1</p>', 'a.html' => '<p>2</p>', 'a.html.rb' => 'old')
      command = described_class.new(StringIO.new, stdout, stderr)
      allow(command).to receive(:rivals).and_return({})
      expect(command.run(%w[. --write --force --delete])).to eq(1)
      expect(files).to eq('a.html' => '<p>2</p>', 'a.html.rb' => "p '1'\n")
      expect(stderr.string).to eq("a.html: a.html.rb is what a.htm was converted to: rename one of them\n1 converted, 1 failed\n")
    end

    it 'are converted once, however often they are given' do
      write('b/a.html' => '<p>a</p>')
      expect(run('b/a.html', './b/a.html', 'b', '--write')).to eq(0)
      expect(stderr.string).to start_with('1 converted, 0 failed')
    end

    it 'stay when the code cannot be written' do
      skip 'no file size limit' unless RUBY_ENGINE == 'ruby' && Process.const_defined?(:RLIMIT_FSIZE)
      before = { 'a.html' => "<p>#{'a' * 5000}</p>", 'a.html.rb' => 'mine', 'b.html' => "<p>#{'b' * 5000}</p>" }
      write(before)
      lib = File.expand_path('../../lib/gem', __dir__)
      code = "trap('XFSZ', 'IGNORE'); require 'ruby2html'; exit Ruby2html::CLI.run(%w[convert . --write --force --delete])"
      _, error, status = Open3.capture3(RbConfig.ruby, "-I#{lib}", '-e', code, rlimit_fsize: 2000)
      expect(status.exitstatus).to eq(1)
      expect(error).to match(/^a.html: File too large.*^b.html: File too large.*^0 converted, 2 failed$/m)
      expect(files).to eq(before)
    end

    it 'stay when the command is interrupted' do
      before = { 'a.html' => '<p>a</p>', 'a.html.rb' => 'mine' }
      write(before)
      allow(File).to receive(:rename).and_raise(Interrupt)
      expect { run('a.html', '--write', '--force', '--delete') }.to raise_error(Interrupt)
      expect(files).to eq(before)
    end

    it 'keep their permissions when they are replaced' do
      skip 'no permissions on Windows' if Gem.win_platform?
      write('a.html' => '<p>a</p>', 'a.html.rb' => 'mine')
      File.chmod(0o640, 'a.html.rb')
      expect(run('a.html', '--write', '--force')).to eq(0)
      expect(File.stat('a.html.rb').mode & 0o777).to eq(0o640)
      expect(files).to eq('a.html' => '<p>a</p>', 'a.html.rb' => "p 'a'\n")
    end

    it 'stay when they are read-only, or in a directory that is' do
      skip 'no permissions' if Gem.win_platform? || Process.uid.zero?
      before = { 'a.html' => '<p>a</p>', 'a.html.rb' => 'mine', 'b/c.html' => '<p>c</p>', 'b/d.html' => '<p>d</p>', 'b/d.html.rb' => 'mine' }
      write(before)
      File.chmod(0o444, 'a.html.rb')
      File.chmod(0o555, 'b')
      expect(run('.', '--write', '--force', '--delete')).to eq(1)
      expect(stderr.string).to match(%r{\Aa.html: a.html.rb is read-only\nb/c.html: Permission denied.*\nb/d.html: Permission denied.*\n0 converted, 3 failed})
      expect(files).to eq(before)
    ensure
      File.chmod(0o755, 'b') if File.exist?('b')
    end

    it 'stay when a symbolic link leads to them' do
      skip 'no symbolic links' if Gem.win_platform?
      before = { 'a.html' => '<p>a</p>', 'b.html' => '<p>b</p>', 'c.txt' => 'mine' }
      write(before)
      File.symlink('a.html', 'a.html.rb')
      File.symlink('c.txt', 'b.html.rb')
      File.symlink('nowhere', 'd.html.rb')
      write('d.html' => '<p>d</p>')
      expect(run('.', '--write', '--force', '--delete')).to eq(1)
      expect(stderr.string).to include("a.html: a.html.rb is not a regular file\n", "b.html: b.html.rb is not a regular file\n", 'd.html: d.html.rb is not')
      expect(files).to include(before)
      expect(File.readlink('b.html.rb')).to eq('c.txt')
    end

    it 'stay when they appear while the template is converted' do
      write('a.html' => '<p>a</p>')
      meanwhile { File.write('a.html.rb', 'mine') }
      expect(run('a.html', '--write', '--delete')).to eq(1)
      expect(files).to eq('a.html' => '<p>a</p>', 'a.html.rb' => 'mine')
    end

    it 'stay when the template changes while it is converted' do
      write('a.html' => '<p>a</p>')
      meanwhile { File.write('a.html', '<p>edited</p>') }
      expect(run('a.html', '--write', '--delete')).to eq(1)
      expect(files).to eq('a.html' => '<p>edited</p>', 'a.html.rb' => "p 'a'\n")
      expect(stderr.string).to start_with("a.html: changed while it was converted: not deleted\n")
    end
  end

  describe 'a template that is saved while it is deleted' do
    def files
      Dir.children('.').sort.to_h { |path| [path.sub(/(?<=ruby2html-)\w+/, 'x'), File.read(path)] }
    end

    before { write('a.html' => '<p>a</p>') }

    it 'stays when the editor put another file in its place' do
      # Right after the command has read it for the last time
      allow(File).to receive(:binread).and_wrap_original do |original, path|
        original.call(path).tap do
          next if path == 'a.html'

          File.write('new', '<p>saved</p>')
          File.rename('new', 'a.html')
        end
      end
      expect(run('a.html', '--write', '--delete')).to eq(1)
      expect(files).to eq('a.html' => '<p>saved</p>', 'a.html.rb' => "p 'a'\n")
      expect(stderr.string).to start_with("a.html: changed while it was converted: not deleted\n")
    end

    it 'stays when the command is interrupted' do
      allow(File).to receive(:delete).and_raise(Interrupt)
      expect { run('a.html', '--write', '--delete') }.to raise_error(Interrupt)
      expect(files.values).to include('<p>a</p>')
    end

    it 'stays under another name when both versions have to' do
      reads = 0
      allow(File).to receive(:binread).and_wrap_original do |original, path|
        content = original.call(path)
        next content if (reads += 1) == 1

        File.write('a.html', '<p>saved</p>') # and what was put aside is another version as well
        '<p>b</p>'
      end
      expect(run('a.html', '--write', '--delete')).to eq(1)
      expect(files).to eq('a.html' => '<p>saved</p>', 'a.html.rb' => "p 'a'\n", 'a.html.ruby2html-x' => '<p>a</p>')
      expect(stderr.string).to match(/^a.html: changed while it was converted: not deleted \(an older version is in a.html.ruby2html-\w+\)$/)
    end
  end

  # `ruby2html convert app --write | head -1`
  it 'converts all files when nobody reads what it says' do
    write('a.html' => '<p>a</p>', 'b.html' => '</p>', 'c.html' => '<p>c</p>')
    [stdout, stderr].each { |stream| allow(stream).to receive(:write).and_raise(Errno::EPIPE) }
    [stdout, stderr].each { |stream| allow(stream).to receive(:puts).and_raise(Errno::EPIPE) }
    expect(run('.', '--write')).to eq(1)
    expect(Dir['*.rb'].sort).to eq(%w[a.html.rb c.html.rb])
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
