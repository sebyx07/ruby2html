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
    end
  end
end
