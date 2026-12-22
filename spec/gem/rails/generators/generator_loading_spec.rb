# frozen_string_literal: true

require 'rails_helper'
require_relative 'support/generator_helper'

RSpec.describe 'the ruby2html generators in a host app' do
  include GeneratorHelper

  def help_for(*args)
    stdout = $stdout
    $stdout = StringIO.new
    args.empty? ? Rails::Generators.help : Rails::Generators.invoke(args.first, ['--help'])
    $stdout.string
  ensure
    $stdout = stdout
  end

  it 'lists the two a user runs in rails g --help, not the ones Rails calls' do
    help = help_for
    expect(help).to include("Ruby2html:\n  ruby2html:component\n  ruby2html:install\n\n")
    expect(help).not_to include('view_component:ruby2html')
  end

  it 'explains each of them in rails g NAME --help' do
    expect(help_for('ruby2html:component')).to include('bin/rails generate ruby2html:component NAME [field[:type] field[:type]] [options]', '--parent')
    expect(help_for('ruby2html:install')).to include('bin/rails generate ruby2html:install [options]', '--agents')
  end

  it 'loads every generator file on its own' do
    root = File.expand_path('../../../../lib/gem', __dir__)
    files = Dir.glob('generators/**/*_generator.rb', base: root)
    expect(files.size).to be >= 9
    files.each { |file| expect { require file.delete_suffix('.rb') }.not_to raise_error }
  end

  it 'stays out of Zeitwerk: neither the main nor the once autoloader manages the gem' do
    dirs = Rails.autoloaders.flat_map(&:dirs)
    expect(dirs).not_to be_empty
    expect(dirs.grep(%r{/lib/gem(/|\z)})).to eq([])
  end

  it 'ships the generators and their templates in the gem' do
    root = File.expand_path('../../../..', __dir__)
    shipped = Gem::Specification.load(File.join(root, 'ruby2html.gemspec')).files
    on_disk = Dir.glob('lib/gem/generators/**/*', base: root).select { |file| File.file?(File.join(root, file)) }
    expect(on_disk - shipped).to eq([])
  end
end
