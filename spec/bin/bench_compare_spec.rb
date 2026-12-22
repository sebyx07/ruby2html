# frozen_string_literal: true

require 'fileutils'
require 'json'
require 'open3'
require 'rbconfig'
require 'tmpdir'

RSpec.describe 'bin/bench-compare' do
  let(:root) { File.expand_path('../..', __dir__) }

  # The script defines top-level methods and constants, so it is loaded in a process of its own.
  def compare(cases)
    code = 'load ARGV.shift; puts JSON.generate(JSON.parse(ARGV.shift).map { |base, work| BenchCompare.compare(base, work) })'
    out, status = Open3.capture2(RbConfig.ruby, '-rjson', '-e', code, File.join(root, 'bin/bench-compare'), JSON.generate(cases))
    raise 'bin/bench-compare did not load' unless status.success?

    JSON.parse(out)
  end

  describe 'the verdict' do
    it 'needs rounds that separate and a median that moved' do
      base = [100, 101, 99, 100, 102, 98]
      results = compare([
        [base, base.map { |ips| ips * 1.1 }],
        [base, base.map { |ips| ips * 0.9 }],
        [base, base.map { |ips| ips + 0.5 }],          # overlaps
        [base, [150, 160, 97, 98, 170, 99]],           # half of the rounds were not faster
        [[100, 100.1, 100.2, 100.3, 100.4], [100.5, 100.6, 100.7, 100.8, 100.9]], # separate, but 0.5%
        [base.first(4), base.first(4).map { |ips| ips * 2 }], # too few rounds to tell
        [(100..109).to_a, [50] + (131..139).to_a]      # ten rounds outvote one the machine stalled
      ])

      expect(results.map { |result| result['verdict'] }).to eq(%w[faster slower noise noise noise noise faster])
      expect(results.first).to include('change' => 0.1, 'p' => 0.0022)
      expect(results.first['base']).to eq('ips' => 100.0, 'spread' => 0.0075, 'samples' => base)
    end
  end

  describe 'the significance of tied rounds' do
    it 'comes from the exact distribution with ties' do
      # By hand: of the 252 ways to deal the ten rounds of the first case, 2 are this far apart on
      # each side; in the second, the eight rounds of one side are 8 of the 10 slow ones in 45 of
      # 12,870 ways, on each side.
      results = compare([
        [[96, 97, 98, 99, 100], [100, 110, 111, 112, 113]],
        [[100] * 8, ([100] * 2) + ([110] * 6)],
        [[100] * 8, [100] * 8]
      ])

      expect(results.map { |result| result.values_at('p', 'verdict') })
        .to eq([[(4 / 252.0).round(4), 'noise'], [(90 / 12_870.0).round(4), 'faster'], [1.0, 'noise']])
    end
  end

  describe 'a benchmark process' do
    it 'runs without YJIT when the report says so, also where the environment turns it on' do
      skip 'this Ruby has no YJIT' unless defined?(RubyVM::YJIT)

      Dir.mktmpdir do |dir|
        script = File.join(dir, 'empty_bench.rb')
        File.write(script, '')
        code = 'load ARGV.shift; puts JSON.generate([yjit?, bench_process([ARGV.shift], group: %(spec))[%(yjit)]])'
        runs = ['1', nil].map do |no_yjit|
          out, = Open3.capture2({ 'BENCH_NO_YJIT' => no_yjit, 'RUBY_YJIT_ENABLE' => '1' },
                                RbConfig.ruby, '-e', code, File.join(root, 'bin/bench-report'), script)
          JSON.parse(out)
        end

        expect(runs).to eq([[false, false], [true, true]])
      end
    end
  end

  # A repository with the real scripts around a one-function extension that differs per side.
  describe 'a comparison' do
    let(:project) { File.realpath(Dir.mktmpdir('bench-compare')) }

    before do
      %w[bin/bench-compare bin/bench-report bin/build-ext Gemfile Gemfile.lock].each do |file|
        FileUtils.mkdir_p(File.dirname(File.join(project, file)))
        FileUtils.cp(File.join(root, file), File.join(project, file))
      end
      write('.gitignore', "tmp/\n*.so\n*.bundle\n")
      write('ext/ruby2html/extconf.rb', "require 'mkmf'\ncreate_makefile('ruby2html/ruby2html')\n")
      write_extension(milliseconds: 100)
      write('lib/gem/ruby2html.rb', <<~RUBY)
        require 'ruby2html/ruby2html'
        module Ruby2html
          def self.native? = true
        end
      RUBY
      write_bench('delay_bench', <<~RUBY)
        x.report('delay') { sleep(Ruby2html::Native::MILLISECONDS / 1000.0) }
        x.report('other') { nil }
      RUBY
      git('init', '--quiet')
      git('add', '.')
      git('-c', 'user.name=spec', '-c', 'user.email=spec@example.com', 'commit', '--quiet', '-m', 'base')
    end

    after { FileUtils.rm_rf(project) }

    def write(path, content)
      FileUtils.mkdir_p(File.dirname(File.join(project, path)))
      File.write(File.join(project, path), content)
    end

    # The warmup is far above what the example may take: bench-compare has to replace it.
    def write_bench(name, reports)
      write("bench/#{name}.rb", <<~RUBY)
        $LOAD_PATH.unshift(File.expand_path('../lib', __dir__))
        require_relative '../lib/gem/ruby2html'
        require 'benchmark/ips'
        Benchmark.ips do |x|
          x.config(time: Float(ENV.fetch('BENCH_TIME')), warmup: 60)
          #{reports}
        end
      RUBY
    end

    def write_extension(milliseconds:)
      write('ext/ruby2html/ruby2html.c', <<~C)
        #include <ruby.h>
        void Init_ruby2html(void) {
          rb_define_const(rb_define_module_under(rb_define_module("Ruby2html"), "Native"), "MILLISECONDS", INT2FIX(#{milliseconds}));
        }
      C
    end

    def git(*args)
      out, status = Open3.capture2e('git', '-C', project, *args)
      raise out unless status.success?

      out
    end

    def bench_compare(*args)
      Open3.capture3(RbConfig.ruby, File.join(project, 'bin/bench-compare'), 'HEAD', '--rounds', '1', '--time', '0.1', *args)
    end

    # A script that uses what only the working tree has cannot run on the ref.
    def write_new_bench
      write('lib/gem/ruby2html/added.rb', '')
      write_bench('new_bench', "require 'ruby2html/added'; x.report('new') { nil }")
    end

    it 'measures each side with its own extension and leaves the checkout alone' do
      write_extension(milliseconds: 1)
      write_new_bench
      before = git('status', '--porcelain')

      out, err, status = bench_compare('--json', '--only', 'bench delay|new')
      raise err unless status.success?

      report = JSON.parse(out)
      expect(report['results'].map { |row| row.values_at('script', 'label') }).to eq([%w[delay_bench delay]])
      base, work = report['results'].first.values_at('base', 'work').map { |side| side['ips'] }
      # A sleep bounds i/s from above, a busy machine lowers them: 10 can only be the ref's 100 ms.
      expect(base).to be <= 10
      expect(work).to be > 20
      expect(report['skipped']).to match('new_bench.rb' => /\Adoes not run on HEAD: .*cannot load such file/)
      expect(git('status', '--porcelain')).to eq(before)
      expect(Dir.children(File.join(project, 'tmp/bench-compare'))).to be_empty
    end

    it 'fails when nothing could be compared, and says why' do
      write_new_bench
      out, _err, status = bench_compare('--only', 'new')

      expect(status.exitstatus).to eq(1)
      expect(out).to include('not compared: new_bench.rb (does not run on HEAD: ')
    end

    it 'refuses an unknown ref' do
      out, status = Open3.capture2e(RbConfig.ruby, File.join(project, 'bin/bench-compare'), 'no-such-ref')

      expect(status.exitstatus).to eq(1)
      expect(out).to include('unknown ref no-such-ref')
    end
  end
end
