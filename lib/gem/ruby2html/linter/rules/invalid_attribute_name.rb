# frozen_string_literal: true

module Ruby2html
  class Linter
    module Rules
      # div 'x y': 1   # ArgumentError
      class InvalidAttributeName < Rule
        rule 'invalid-attribute-name', :error, 'an attribute name that raises: empty, or with a space, quote, control character or one of < > / ='

        def on_tag(call)
          call.rendered_attributes.each do |attribute|
            next if attribute.value.is_a?(Prism::NilNode) # left out before the name is looked at
            next unless attribute.name.empty? || PureRuby::INVALID_ATTRIBUTE_NAME.match?(attribute.name)

            add(attribute.key, "#{attribute.name.inspect} is not a valid attribute name: it raises ArgumentError", 'write one attribute per name')
          end
        end
      end
    end
  end
end
