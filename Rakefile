# frozen_string_literal: true

# This Rakefile serves both the ruby2html gem and the Rails demo app around it.
#
# Gem tasks (compile, spec*, bench, build, install, release, smoke) do not boot
# Rails, so packaging works without a database or the demo app's gems loading.
# Any other task (db:*, assets:*, test, ...) loads the Rails tasks as usual.
# Set RUBY2HTML_RAILS_TASKS=1 to force loading the Rails tasks. With
# BUNDLE_GEMFILE=gemfiles/standalone.gemfile (no Rails, spec:standalone selects it) they are
# never loaded.
#
#   rake                  # quick check: compile + spec:gem
#   rake spec:standalone  # gem specs without Rails (runs on JRuby/TruffleRuby too)

require 'digest'
require 'rake/clean'
require 'rbconfig'

GEM_TASK = /\A(default|compile(:.*)?|clean|clobber|spec(:gem|:standalone)?|bench|smoke|build(:.*)?|install(:.*)?|release(:.*)?|audit(:.*)?)\z/

requested = Rake.application.top_level_tasks.map { |t| t.split('[').first }
listing = Rake.application.options.show_tasks || Rake.application.options.show_prereqs # rake -T / -D / -W / -P
rails_tasks = ENV['RUBY2HTML_RAILS_TASKS'] == '1' || listing || !requested.all? { |t| t.match?(GEM_TASK) }
standalone = File.basename(ENV['BUNDLE_GEMFILE'].to_s) == 'standalone.gemfile'
rails_tasks = false if standalone

# These specs load Rails when it is in the bundle, so in any other bundle rake starts again in the one without.
if requested.include?('spec:standalone') && !standalone
  require 'bundler'
  Bundler.with_unbundled_env do
    ENV['BUNDLE_GEMFILE'] = File.expand_path('gemfiles/standalone.gemfile', __dir__)
    system('bundle check', out: File::NULL) || system('bundle install', exception: true)
    exec('bundle', 'exec', 'rake', *ARGV)
  end
end

if rails_tasks
  require_relative 'config/application'
  Rails.application.load_tasks
end

# --- C extension -------------------------------------------------------------
# Compiles ext/ruby2html into lib/ruby2html/ruby2html.so (render.rb falls back
# to that path in a checkout); an installed gem gets it in lib/gem/ruby2html/.
# Strict/clang/sanitizer variants: bin/build-ext --help
if RUBY_ENGINE == 'jruby'
  # JRuby can't load the C extension, but it builds a tiny Java one: the HTML
  # escaper (ext/java), the renderer's hot path. Everything else stays pure
  # Ruby. Output: lib/gem/ruby2html/ruby2html_jruby.jar (on the require path in
  # a checkout and in the -java gem). render.rb requires 'ruby2html/ruby2html_jruby'.
  begin
    require 'rake/javaextensiontask'
    Rake::JavaExtensionTask.new('ruby2html_jruby') do |ext|
      ext.lib_dir = 'lib/gem/ruby2html'
      ext.ext_dir = 'ext/java'
      ext.tmp_dir = 'tmp/ext'
      ext.source_version = '8'
      ext.target_version = '8'
    end
  rescue LoadError
    desc 'Compile the Java extension (requires rake-compiler)'
    task(:compile) { abort 'rake-compiler is not installed: bundle install' }
  end
elsif RUBY_ENGINE == 'truffleruby'
  # TruffleRuby runs the C extension through Sulong but is ~28x faster on pure
  # Ruby under Graal, so extconf.rb skips the build there. rake-compiler's
  # ExtensionTask would still expect a .so and fail, so don't define it.
  desc 'No-op on TruffleRuby (the pure-Ruby implementation is faster than the C extension)'
  task(:compile) { puts 'TruffleRuby: skipping the C extension, using the pure-Ruby implementation' }
elsif ENV['RUBY2HTML_DISABLE_EXT'] == '1'
  # extconf.rb answers this with a Makefile that builds nothing, which ExtensionTask cannot install.
  desc 'No-op with RUBY2HTML_DISABLE_EXT=1'
  task(:compile) { puts 'RUBY2HTML_DISABLE_EXT=1: skipping the C extension' }
else
  # rake-compiler keys its build tree by platform and Ruby version only and never configures an
  # existing tree again. Objects built for another installation of the same version (rbenv, then
  # mise) would be linked against the wrong libruby, and a new source file or RUBY2HTML_NO_SIMD=1
  # would not reach the Makefile. Everything the Makefile was generated from is in this key.
  build_key = Digest::SHA256.hexdigest(
    [RbConfig::CONFIG.sort, RUBY_REVISION, ENV['RUBY2HTML_NO_SIMD'], Dir['ext/ruby2html/*.{c,h}'].sort].inspect
  )[0, 12]

  begin
    require 'rake/extensiontask'
    Rake::ExtensionTask.new('ruby2html') do |ext|
      ext.lib_dir = 'lib/ruby2html'
      ext.ext_dir = 'ext/ruby2html'
      # Build in tmp/ext, not tmp/: `rake clobber` removes the tmp dir, and tmp/ holds the demo
      # app's tracked .keep files.
      ext.tmp_dir = "tmp/ext/#{build_key}"
    end
    CLOBBER.include('tmp/ext')

    # When the extension does not load, render.rb warns and falls back to pure Ruby: specs and
    # benchmarks would grade the fallback. So a build that does not load is a failed build.
    task :compile do
      check = "require './lib/ruby2html/ruby2html'; Ruby2html::Native"
      sh({ 'RUBYOPT' => nil }, FileUtils::RUBY, '--disable-gems', '-e', check, verbose: false) do |ok, _status|
        abort 'rake compile: the C extension was built but does not load' unless ok
      end
    end
  rescue LoadError
    desc 'Compile the C extension (requires rake-compiler)'
    task(:compile) { abort 'rake-compiler is not installed: bundle install' }
  end
end

# --- Dependency audit ----------------------------------------------------------
# The matrix jobs install an unlocked gemfile (gemfiles/standalone.gemfile,
# gemfiles/rails.gemfile): ruby/setup-ruby resolves it during the job and writes
# the lockfile next to it (gemfiles/*.lock, gitignored, never committed). That
# resolved set is what the job installs, so it is what has to be audited against
# the Ruby advisory database; the committed root Gemfile.lock has its own CI job.
#
# The audit rides on compile, the one task every matrix entry runs (spec:gem and
# spec:standalone depend on it), so it needs no extra step in the workflow. The
# spec tasks carry it too, so SKIP_COMPILE=1 (strict extension builds, the
# pure-Ruby fallback) cannot drop the audit of the set the entry resolved; rake
# invokes a task once per run, so it still runs exactly once per entry.
#
# bin/audit-advisories accepts the reviewed advisories of the floor lines the
# matrix resolves on purpose (Rails 7.2.x, Active Support 7.2.x on Ruby 3.1),
# listed by advisory id in the script and scoped to the resolved version. Every
# other advisory fails the entry, and with it the aggregate CI OK job.
desc 'Audit the resolved lockfile against the Ruby advisory database (CI only)'
task 'audit:advisories' do
  gemfile = ENV['BUNDLE_GEMFILE'].to_s
  if ENV['CI'] && File.basename(gemfile).end_with?('.gemfile')
    ruby File.expand_path('bin/audit-advisories', __dir__)
  else
    puts 'audit:advisories skipped (CI only, and only for the unlocked matrix gemfiles)'
  end
end

Rake::Task[:compile].enhance(['audit:advisories'])

# --- Packaging (build / install / release into pkg/) ----------------------------
# Building a source gem does not need a compiled extension or a Rails boot.
require 'bundler/gem_helper'
Bundler::GemHelper.install_tasks(name: 'ruby2html')
CLOBBER.include('pkg')

desc 'Build the gem, install it into a temporary GEM_HOME and render HTML without Rails'
task smoke: :build do
  ruby File.expand_path('bin/gem-smoke', __dir__), Dir['pkg/ruby2html-*.gem'].max_by { |f| File.mtime(f) }
end

# --- Specs -------------------------------------------------------------------
# With the Rails tasks loaded, rspec-rails already defines `spec`.
begin
  require 'rspec/core/rake_task'
rescue LoadError
  nil
end
unless Rake::Task.task_defined?(:spec)
  if defined?(RSpec::Core::RakeTask)
    RSpec::Core::RakeTask.new(:spec)
  else
    task(:spec) { abort 'rspec is not installed: bundle install' }
  end
end
Rake::Task[:spec].enhance([:compile]) unless ENV['SKIP_COMPILE'] == '1'

if defined?(RSpec::Core::RakeTask)
  namespace :spec do
    desc 'Run the gem unit specs (spec/gem)'
    RSpec::Core::RakeTask.new(:gem) { |t| t.pattern = 'spec/gem/**/*_spec.rb' }

    desc 'Run the gem specs that need no Rails (spec/gem minus spec/gem/rails); RUBY2HTML_DISABLE_EXT=1 for pure Ruby'
    RSpec::Core::RakeTask.new(:standalone) do |t|
      t.pattern = 'spec/gem/**/*_spec.rb'
      t.exclude_pattern = 'spec/gem/rails/**/*_spec.rb'
      t.rspec_opts = '-I lib/gem -I lib --require ruby2html'
    end
  end
  %w[spec:gem spec:standalone].each { |t| Rake::Task[t].enhance([:compile]) } unless ENV['SKIP_COMPILE'] == '1'
end

# The audit does not depend on the extension: it must also run when compile is
# skipped (SKIP_COMPILE=1, and any entry that skips it in the future). rake
# invokes a task once per run, so entries that reach it through compile do not
# audit twice; outside CI, or outside the unlocked matrix gemfiles, the task
# body skips itself.
%w[spec spec:gem spec:standalone].each do |name|
  Rake::Task[name].enhance(['audit:advisories']) if Rake::Task.task_defined?(name)
end

# --- Benchmarks ----------------------------------------------------------------
desc 'Run every bench/*.rb script (compiles the extension first)'
task bench: :compile do
  scripts = Dir['bench/*.rb'].sort
  if scripts.empty?
    puts 'No bench/*.rb scripts found. Request benchmarks: bundle exec rspec spec/benchmarks/'
  else
    scripts.each do |script|
      puts "== #{script}"
      ruby '-Ilib/gem', '-Ilib', script
    end
  end
end

# Quick and useful: compile + the gem specs (no request benchmarks).
task default: 'spec:gem' unless rails_tasks
