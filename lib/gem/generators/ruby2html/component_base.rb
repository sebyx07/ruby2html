# frozen_string_literal: true

require 'rails/generators/named_base'
require 'ripper'

module Ruby2html
  module Generators
    # Shared by the component generator and its test generators, which receive the same arguments.
    class ComponentBase < Rails::Generators::NamedBase
      argument :attributes, type: :array, default: [], banner: 'field[:type] field[:type]'

      private
        def file_name
          @_file_name ||= super.sub(/_component\z/i, '')
        end

        # Component attributes are keyword arguments, not columns: any type goes (it only picks the
        # test's value), and Active Record's reserved names are fine, but Ruby's are not.
        def parse_attributes!
          self.attributes = attributes.map do |attribute|
            name, type = attribute.split(':')
            unless name.match?(/\A[a-z_]\w*\z/) && Ripper.sexp("#{name} = 1")
              raise Rails::Generators::Error, "'#{name}' can't be a component attribute: it is not a valid Ruby variable name."
            end

            Rails::Generators::GeneratedAttribute.new(name, type&.to_sym)
          end
        end

        # The component with an argument for each keyword, as the generated tests build it.
        def component_call
          arguments = attributes.map { |attribute| "#{attribute.name}: #{attribute.default.inspect}" }
          "#{class_name}Component.new#{"(#{arguments.join(', ')})" if arguments.any?}"
        end

        # What the generated tests expect in the HTML.
        def expected_texts
          attributes.map { |attribute| attribute.default.to_s }.reject(&:empty?).uniq
        end
    end
  end
end
