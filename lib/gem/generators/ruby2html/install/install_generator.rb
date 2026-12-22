# frozen_string_literal: true

require 'rails/generators/base'

module Ruby2html
  module Generators
    class InstallGenerator < Rails::Generators::Base
      desc 'Sets the app up for ruby2html: generators write .html.rb views, and components get a base class. Safe to run again.'
      source_root File.expand_path('templates', __dir__)

      class_option :agents, type: :boolean, default: false,
                            desc: 'Tell coding agents about ruby2html in AGENTS.md (or CLAUDE.md)'

      AGENT_INSTRUCTIONS = <<~MARKDOWN
        ## ruby2html views
        `*.html.rb` templates and `html do ... end` blocks use the ruby2html gem. Before editing them read
        https://github.com/sebyx07/ruby2html/blob/main/llms.txt
      MARKDOWN

      # `rails g` of an engine doesn't run its initializers, and an ApplicationComponent belongs to the app.
      def check_app
        return unless defined?(::ENGINE_PATH)

        raise Rails::Generators::Error, 'ruby2html:install is for apps. In an engine, add `config.generators.template_engine :ruby2html` ' \
                                        "to #{::ENGINE_PATH.delete_suffix('.rb')}.rb; ruby2html:component works as it is."
      end

      def create_initializer
        template 'initializer.rb', 'config/initializers/ruby2html.rb', skip: true
      end

      # Kept on `rails destroy`: the app's components inherit from it. An existing one (often a
      # ViewComponent) stays as it is.
      def create_application_component
        template 'application_component.rb', 'app/components/application_component.rb', skip: true if behavior == :invoke
      end

      def add_agent_instructions
        return unless options[:agents]

        file = %w[AGENTS.md CLAUDE.md].find { |name| File.exist?(File.join(destination_root, name)) }
        text = File.read(File.join(destination_root, file)) if file
        if file.nil? || (behavior == :revoke && text == AGENT_INSTRUCTIONS)
          create_file file || 'AGENTS.md', AGENT_INSTRUCTIONS
        elsif behavior == :revoke || !text.include?(AGENT_INSTRUCTIONS)
          append_to_file file, "\n#{AGENT_INSTRUCTIONS}"
        end
      end
    end
  end
end
