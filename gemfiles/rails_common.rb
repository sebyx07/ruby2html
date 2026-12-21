# frozen_string_literal: true

# Shared by gemfiles/rails.gemfile: everything the demo app and its specs need
# besides Rails itself (and sqlite3, whose allowed range depends on Rails).
gem 'sprockets-rails'
gem 'bootsnap', require: false
gem 'tzinfo-data', platforms: %i[windows jruby]
gem 'htmlbeautifier'
# view_component 4.16+ calls Ractor.make_shareable at boot, and JRuby has no Ractor.
gem 'view_component', '>= 3.13', *('< 4.16' if RUBY_ENGINE == 'jruby')
# phlex-rails 3 needs Rails 8, and the JRuby job runs an older line: there Bundler fails to resolve
# (blaming the JDBC adapter) instead of falling back to 2.x.
gem 'phlex-rails', '>= 1.2', *('< 3' if RUBY_ENGINE == 'jruby')
gem 'slim-rails', '>= 3.6'
gem 'rake-compiler', '~> 1.2', require: false

group :test do
  # Rails main pairs with rspec-rails main: releases trail Rails main changes (e.g. Rails main
  # freezes default_url_options, which rspec-rails 8.0.x still writes to).
  if ENV['RAILS_VERSION'] == 'edge'
    gem 'rspec-rails', github: 'rspec/rspec-rails', branch: 'main'
  else
    gem 'rspec-rails', '>= 6.1'
  end
  gem 'capybara', '~> 3.40'
  gem 'faker', '>= 3.4'
  gem 'benchmark-ips'
end

# phlex 2.x -> refract uses Prism::MissingNode, which prism 2.x removed; Bundler
# would otherwise pick prism 2 under Rails 8.1. Drop once refract supports it.
gem 'prism', '~> 1.6'
