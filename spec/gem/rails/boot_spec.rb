# frozen_string_literal: true

require 'rails_helper'
require 'open3'

# The Railtie in an app of its own, booted in another process.
RSpec.describe 'A Rails app with ruby2html' do
  app = <<~'RUBY'
    require 'action_controller/railtie'
    require 'tmpdir'
    require File.join(ARGV[0], 'lib/gem/ruby2html')

    root = File.realpath(Dir.mktmpdir)
    at_exit { FileUtils.rm_rf(root) }
    write = ->(name, text) { FileUtils.mkdir_p(File.dirname("#{root}/#{name}")); File.write("#{root}/#{name}", text) }
    { '' => '', 'engines/shop/' => 'Shop', 'lib/parts/' => 'Part' }.each do |dir, name|
      folder = dir.start_with?('lib') ? dir : "#{dir}app/components/"
      write["#{folder}#{name.downcase}card.rb", "#{name}#{name.empty? ? 'C' : 'c'}ard = Class.new(Ruby2html::Component) { def view_template = i('#{name}') }"]
      write["#{folder}#{name.downcase}card.html.rb", 'raise "a template is not a constant"']
    end
    write['engines/shop/app/views/shop/show.html.rb', "h1 'Shop'\nrender Shopcard.new\nrender Partcard.new\nrender Card.new"]
    Object.const_set(:ShopEngine, Class.new(Rails::Engine) { config.root = "#{root}/engines/shop" })
    Object.const_set(:App, Class.new(Rails::Application) do
      config.root = root
      config.eager_load = ARGV[1] == 'eager'
      config.logger = Logger.new(nil)
      config.secret_key_base = 'x' * 64
      config.hosts.clear
      config.autoload_paths << "#{root}/lib/parts"
      config.eager_load_paths << "#{root}/lib/parts"
    end)
    App.initialize!
    Object.const_set(:ShopController, Class.new(ActionController::Base) { def self.name = 'ShopController'; def self.controller_path = 'shop'; def show = nil })
    App.routes.draw { root 'shop#show' }
    puts Rack::MockRequest.new(App).get('/').body
  RUBY

  { 'eager loading, as in production' => 'eager', 'autoloading' => 'lazy' }.each do |name, mode|
    it "keeps templates beside the components of an engine and of lib apart from the constants there, #{name}" do
      output, error, = Open3.capture3({ 'RAILS_ENV' => 'test' }, RbConfig.ruby, '-W0', '-e', app, Rails.root.to_s, mode)
      expect(output).to eq("<h1>Shop</h1><i>Shop</i><i>Part</i><i></i>\n"), error
    end
  end
end
