# frozen_string_literal: true

require 'rails/generators/base'

module Ruby2html
  module Generators
    # The sign-in and password reset pages of `rails g authentication` (Rails 8+).
    class AuthenticationGenerator < Rails::Generators::Base
      hide!
      desc 'Creates the .html.rb views of the authentication system.'
      source_root File.expand_path('templates', __dir__)

      def copy_view_files
        %w[sessions/new passwords/new passwords/edit].each { |view| template "#{view}.html.rb", "app/views/#{view}.html.rb" }
      end
    end
  end
end
