# frozen_string_literal: true

require 'rails_helper'
require_relative 'support/generator_helper'

# The other Rails generators that ask the template engine for views (scaffold: scaffold_generator_spec.rb).
RSpec.describe 'template_engine :ruby2html' do
  include GeneratorHelper

  # Renders a generated view through ActionView.
  def render_generated(template, root: destination, **options)
    controller = Class.new(ActionController::Base) { def self.name = 'GeneratedController' }
    controller.view_paths = [File.join(root, 'app/views')]
    controller.render(template:, layout: false, **options)
  end

  describe 'rails g controller' do
    it 'writes a view per action' do
      write('config/routes.rb', "Rails.application.routes.draw do\nend\n")
      generate('controller', 'Admin::Pages', 'home', 'about', '--template-engine=ruby2html', '--no-test-framework', '--no-helper')
      expect(generated_files.grep(/views/)).to eq(%w[app/views/admin/pages/about.html.rb app/views/admin/pages/home.html.rb])
      expect(render_generated('admin/pages/home'))
        .to eq('<h1>Admin::Pages#home</h1><p>Find me in app/views/admin/pages/home.html.rb</p>')
    end
  end

  describe 'rails g mailer' do
    def mailer(**options)
      generate('mailer', 'UserMailer', 'welcome', '--template-engine=ruby2html', '--no-test-framework', **options)
    end

    let(:views) { %w[app/views/user_mailer/welcome.html.rb app/views/user_mailer/welcome.text.erb] }

    it 'writes an HTML view in ruby2html, a text view in ERB, and both layouts' do
      mailer
      expect(generated_files.grep(/views/)).to eq(%w[app/views/layouts/mailer.html.rb app/views/layouts/mailer.text.erb] + views)
    end

    it 'keeps the layouts the app has, whatever their engine' do
      write('app/views/layouts/mailer.html.erb', '<%= yield %>')
      mailer
      expect(generated_files.grep(/layouts/)).to eq(%w[app/views/layouts/mailer.html.erb app/views/layouts/mailer.text.erb])
    end

    it 'keeps the layouts on destroy' do
      mailer
      mailer(behavior: :revoke)
      expect(generated_files.grep(/views/)).to eq(%w[app/views/layouts/mailer.html.rb app/views/layouts/mailer.text.erb])
    end

    it 'delivers what the ERB mailer delivers' do
      mailer
      FileUtils.mkdir_p(path('erb'))
      Dir.chdir(path('erb')) { generate('erb:mailer', 'UserMailer', 'welcome', into: path('erb')) } # looks for layouts in the cwd
      write('app/mailers/user_mailer.rb', read('app/mailers/user_mailer.rb').sub('"Hi"', '"Hi & <hello>"'))
      load path('app/mailers/user_mailer.rb')
      html, erb = [destination, path('erb')].map do |root|
        UserMailer.view_paths = [File.join(root, 'app/views')]
        UserMailer.welcome.message
      end
      expect(normalize_html(html.html_part.decoded)).to eq(normalize_html(erb.html_part.decoded).sub('welcome.html.erb', 'welcome.html.rb'))
      expect(html.html_part.decoded).to include('<!DOCTYPE html>', 'Hi &amp; &lt;hello&gt;, find me in', '/* Email styles need to be inline */')
      expect(html.text_part.decoded).to eq(erb.text_part.decoded)
    ensure
      Object.send(:remove_const, :UserMailer) if Object.const_defined?(:UserMailer, false)
    end
  end

  # Called by `rails g authentication`, which also runs bundler and exists from Rails 8.0 on.
  describe 'ruby2html:authentication' do
    it 'writes the pages the ERB engine writes' do
      skip 'Rails has no authentication generator before 8.0' unless Rails::Generators.find_by_namespace('erb:authentication')

      generate('ruby2html:authentication', '--force')
      generate('erb:authentication', '--force', into: path('erb'))
      write('config/routes.rb', <<~RUBY)
        Rails.application.routes.draw do
          resource :session
          resources :passwords, param: :token
        end
      RUBY
      add_routes('config/routes.rb')

      views = %w[sessions/new passwords/new passwords/edit]
      expect(generated_files.grep(%r{\Aapp/views})).to match_array(views.map { |view| "app/views/#{view}.html.rb" })
      views.each do |view|
        html, erb = [destination, path('erb')].map { |root| normalize_html(render_authentication_page(view, root)) }
        expect(html).to eq(erb)
      end
    end

    def render_authentication_page(view, root)
      controller_class = Class.new(ApplicationController) { def self.name = 'GeneratedController' }
      controller_class.view_paths = [File.join(root, 'app/views')]
      controller = controller_class.new
      controller.request = ActionDispatch::TestRequest.create('rack.session' => {})
      controller.params = { token: 'secret', email_address: '"><script>' }
      controller.flash[:alert] = 'Try <again>'
      controller.flash[:notice] = 'Sent'
      controller.render_to_string(view, layout: false)
    end
  end

  # view_component:component asks the template engine for the sidecar template.
  describe 'rails g view_component:component' do
    it 'writes a .html.rb sidecar template, not a second component' do
      skip 'view_component < 4 names its generators differently' if ViewComponent::VERSION::MAJOR < 4

      generate('view_component:component', 'Badge', 'label', '--template-engine=ruby2html', '--no-test-framework')
      expect(generated_files).to eq(%w[app/components/badge_component.html.rb app/components/badge_component.rb])
      expect(read('app/components/badge_component.rb')).to include('class BadgeComponent < ApplicationComponent')
      load path('app/components/badge_component.rb')
      expect(ApplicationController.render(BadgeComponent.new(label: 'x'), layout: false)).to eq('<div>Add Badge template here</div>')
    ensure
      Object.send(:remove_const, :BadgeComponent) if Object.const_defined?(:BadgeComponent, false)
    end

    def generate_badge(*options)
      skip 'view_component < 4 names its generators differently' if ViewComponent::VERSION::MAJOR < 4

      generate('view_component:component', 'Badge', '--template-engine=ruby2html', '--no-test-framework', *options)
      load path('app/components/badge_component.rb')
      ApplicationController.render(BadgeComponent.new, layout: false)
    ensure
      Object.send(:remove_const, :BadgeComponent) if Object.const_defined?(:BadgeComponent, false)
    end

    it 'does not inherit from the ApplicationComponent of ruby2html:install, which ignores templates' do
      stub_const('ApplicationComponent', Class.new(Ruby2html::Component))
      expect(generate_badge).to eq('<div>Add Badge template here</div>')
      expect(read('app/components/badge_component.rb')).to include('class BadgeComponent < ViewComponent::Base')
    end

    it 'writes the inline template as ruby2html code' do
      expect(generate_badge('--inline')).to eq('<div>Add Badge template here</div>')
      expect(generated_files).to eq(%w[app/components/badge_component.rb])
    end
  end
end
