# frozen_string_literal: true

require 'rails/generators/named_base'
require 'generators/view_component/abstract_generator' # from the view_component gem, which calls this generator

module ViewComponent
  module Generators
    # The sidecar template of `rails g view_component:component` with `template_engine :ruby2html`.
    # Without it Rails would find ruby2html:component for that hook, a different kind of component.
    class Ruby2htmlGenerator < Rails::Generators::NamedBase
      include ViewComponent::AbstractGenerator

      hide!
      desc 'Creates the .html.rb template of a ViewComponent.'
      source_root File.expand_path('templates', __dir__)

      class_option :sidecar, type: :boolean
      class_option :inline, type: :boolean, default: false
      class_option :call, type: :boolean, default: false

      def engine_name
        'rb'
      end

      # Public here so that Thor runs it as a step.
      def copy_view_file
        super
      end

      # The class was written before, by the view_component gem, with an ApplicationComponent as
      # its parent if there is one. That of ruby2html:install is no ViewComponent.
      def correct_parent
        return unless defined?(::ApplicationComponent) && ::ApplicationComponent < ::Ruby2html::Component

        gsub_file component_file, /^(\s*class \S+ <) ApplicationComponent$/, '\1 ViewComponent::Base'
      end

      # That gem has no example in ruby2html: it writes `ruby2html_template` with HTML.
      def correct_inline_template
        return unless options[:inline]

        gsub_file component_file, /ruby2html_template <<~RUBY2HTML\n.*?RUBY2HTML$/m,
          %(rb_template <<~RUBY\n    div "Add #{class_name} template here"\n  RUBY)
      end

      private
        def component_file
          File.join(component_path, class_path, "#{destination_file_name}.rb")
        end
    end
  end
end
