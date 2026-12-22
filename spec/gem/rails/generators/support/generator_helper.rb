# frozen_string_literal: true

require 'tmpdir'
require 'rails/generators'

# Runs generators as `rails g` does (Rails' lookup on the load path, option
# parsing, hooks) into a temporary directory, removed after each example.
module GeneratorHelper
  # Bundler puts the gem's require path there in a host app.
  $LOAD_PATH.unshift(File.expand_path('../../../../../lib/gem', __dir__))
  # The app's generator settings (orm, test framework): a generator class reads them when it loads.
  Rails.application.load_generators

  def self.included(group)
    group.around do |example|
      Dir.mktmpdir('ruby2html-generators') do |dir|
        @destination = File.realpath(dir)
        example.run
      end
    ensure
      Rails.application.reload_routes! if @routes_added
    end
  end

  attr_reader :destination

  # Returns what the generator printed.
  def generate(namespace, *args, behavior: :invoke, into: destination)
    stdin, stdout, stderr = $stdin, $stdout, $stderr
    $stdin = StringIO.new # an "Overwrite?" must not wait for an answer
    $stdout = $stderr = StringIO.new
    Rails::Generators.invoke(namespace, args, behavior:, destination_root: into)
    $stdout.string
  ensure
    $stdin, $stdout, $stderr = stdin, stdout, stderr
  end

  def path(relative) = File.join(destination, relative)
  def read(relative) = File.read(path(relative))

  def write(relative, content)
    FileUtils.mkdir_p(File.dirname(path(relative)))
    File.write(path(relative), content)
  end

  # Every generated file, relative to the destination.
  def generated_files
    Dir.glob('**/*', base: destination).select { |file| File.file?(path(file)) }.sort
  end

  # Draws a routes file on top of the demo app's, for the rest of the example.
  def add_routes(relative)
    @routes_added = true
    routes = Rails.application.routes
    Rails.application.reload_routes! # Rails 8 loads them lazily: not later, on top of ours
    routes.disable_clear_and_finalize = true
    load path(relative)
  ensure
    routes.disable_clear_and_finalize = false
  end

  # What Rails' ERB views and ours may differ in: whitespace between tags, `<br>`, and the element
  # around each attribute of a scaffold partial, a <p> that Rails 8.1 turned into a <div>.
  def normalize_html(html)
    html.gsub(%r{(</?)p\b}, '\1div').gsub(' />', '>').gsub(/\s+/, ' ').gsub(/ ?(<[^>]+>) ?/, '\1').strip
  end
end
