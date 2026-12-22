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
        # test's value), and Active Record's reserved names are fine.
        def parse_attributes!
          names = attributes.map { |attribute| attribute[/\A[^:]*/] }
          names.each do |name|
            problem = problem_with(name) || ('it is given twice' if names.count(name) > 1)
            raise Rails::Generators::Error, "'#{name}' can't be a component attribute: #{problem}." if problem
          end

          self.attributes = attributes.zip(names).map do |attribute, name|
            Rails::Generators::GeneratedAttribute.new(name, attribute.split(':')[1]&.to_sym)
          end
        end

        # The component gets a keyword argument and an instance variable of that name.
        def problem_with(name)
          if !name.match?(/\A[a-z_]\w*\z/) || Ripper.sexp("#{name} = 1").nil?
            'it is not a valid Ruby variable name'
          elsif name.match?(/\A(current_output\z|__r2h_)/)
            "Ruby2html::Component uses @#{name} itself"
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
