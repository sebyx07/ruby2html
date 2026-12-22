# frozen_string_literal: true

module Ruby2html
  class Linter
    module Rules
      # div class: 'a', class: 'b'
      # div 'data-id': 1, data: { id: 2 }
      class DuplicateAttribute < Rule
        rule 'duplicate-attribute', :error, 'an attribute given twice: only one of them takes effect'

        def on_tag(call)
          repeated = repeated(call.attributes)
          repeated = repeated(call.rendered_attributes) if repeated.empty?
          repeated.each do |attribute|
            hint = attribute.name == 'class' ? "merge them: `class: ['a', 'b']`" : 'merge them or drop one'
            add(attribute.key, "`#{attribute.name}` is given twice: only one of them takes effect", hint)
          end
        end

        private
          def repeated(attributes)
            attributes.reject { |attribute| attribute.value.is_a?(Prism::NilNode) }
                      .group_by(&:name).values.flat_map { |same| same.drop(1) }
          end
      end
    end
  end
end
