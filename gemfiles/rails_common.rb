# frozen_string_literal: true

# Shared by gemfiles/rails.gemfile: everything the demo app and its specs need
# besides Rails itself (and sqlite3, whose allowed range depends on Rails).
gem 'sprockets-rails'
gem 'bootsnap', require: false
gem 'tzinfo-data', platforms: %i[windows jruby]
gem 'htmlbeautifier'
# view_component 4.16+ calls Ractor.make_shareable when it compiles a component, and neither JRuby
# nor TruffleRuby has Ractor.
gem 'view_component', '>= 3.13', *('< 4.16' unless RUBY_ENGINE == 'ruby')
# phlex-rails 3 needs Rails 8. For Rails 7.2 Bundler falls back to 2.x by itself on CRuby, but fails
# to resolve on JRuby, blaming the JDBC adapter.
gem 'phlex-rails', '>= 1.2', *('< 3' if ENV['RAILS_VERSION'] == '7.2')
gem 'slim-rails', '>= 3.6'
gem 'rake-compiler', '~> 1.2', require: false

group :test do
  gem 'fast_rspec', '~> 1.0'
  gem 'capybara', '~> 3.40'
  gem 'benchmark-ips'
end

# phlex 2.x -> refract uses Prism::MissingNode, which prism 2.x removed; Bundler
# would otherwise pick prism 2 under Rails 8.1. Drop once refract supports it.
gem 'prism', '~> 1.6'
