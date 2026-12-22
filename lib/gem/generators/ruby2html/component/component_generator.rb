# frozen_string_literal: true

require_relative '../component_base'

module Ruby2html
  module Generators
    class ComponentGenerator < ComponentBase
      desc <<~TEXT
        Creates a Ruby2html::Component in app/components, with a keyword argument for each field, and its test.

        Example:
          bin/rails generate ruby2html:component Card title body:text

          app/components/card_component.rb
          spec/components/card_component_spec.rb or test/components/card_component_test.rb
      TEXT
      source_root File.expand_path('templates', __dir__)

      class_option :parent, type: :string, desc: 'Parent class (default: ApplicationComponent if it is a Ruby2html::Component)'

      check_class_collision suffix: 'Component'

      def create_component_file
        template 'component.rb', File.join('app/components', class_path, "#{file_name}_component.rb")
      end

      hook_for :test_framework

      private
        def parent_class_name
          options[:parent] || (application_component? ? 'ApplicationComponent' : 'Ruby2html::Component')
        end

        # An app that also uses ViewComponent usually has an ApplicationComponent of that kind.
        def application_component?
          return false if class_name == 'Application' # the one being written, with --force

          path = File.join(destination_root, 'app/components/application_component.rb')
          File.exist?(path) && File.read(path).match?(/class ApplicationComponent < (::)?Ruby2html::Component\b/)
        end
    end
  end
end
