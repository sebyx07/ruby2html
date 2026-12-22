# frozen_string_literal: true

module Ruby2html
  class Linter
    module Rules
      # div class: 'a', class: 'b'
      # div 'data-id': 1, data: { id: 2 }
      class DuplicateAttribute < Rule
        rule 'duplicate-attribute', :error, 'an attribute given twice: only one of them takes effect'

        # Ruby keeps the last one of two equal keys, even a nil. Of different keys
        # that are rendered with the same name, the browser keeps the first.
        def on_tag(call)
          same_key = ->(attribute) { [attribute.name, attribute.key.class] }
          kept = call.attributes.reverse.uniq(&same_key).reverse
          rendered = call.rendered_attributes(kept).reject { |attribute| attribute.value.is_a?(Prism::NilNode) }
          (repeated(call.attributes, &same_key) | repeated(rendered, &:name)).each do |attribute|
            hint = attribute.name == 'class' ? "merge them: `class: ['a', 'b']`" : 'merge them or drop one'
            add(attribute.key, "`#{attribute.name}` is given twice: only one of them takes effect", hint)
          end
        end

        private
          def repeated(attributes, &key)
            attributes.group_by(&key).values.flat_map { |same| same.drop(1) }
          end
      end
    end
  end
end
