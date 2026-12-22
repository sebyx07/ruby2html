# frozen_string_literal: true

module Ruby2html
  class Linter
    module Rules
      # div id: 'row'; div id: 'row'
      # items.each { |item| li item, id: 'item' }
      class DuplicateId < Rule
        rule 'duplicate-id', :warning, 'the same literal id on two elements, or on an element in a loop'

        def initialize(report)
          super
          @seen = Hash.new { |ids, id| ids[id] = [] }
        end

        def on_tag(call)
          value = call.attribute('id')&.value
          return if value.nil? || call.path.include?(:apart) || !(value.is_a?(Prism::StringNode) || value.is_a?(Prism::SymbolNode))

          id = value.unescaped
          if repeated?(call.path)
            add(value, "id #{id.inspect} is in a loop: every element gets the same one", 'add something unique to it, or use a class')
          elsif (first = @seen[id].find { |other| !exclusive?(other.path, call.path) })
            add(value, "id #{id.inspect} is already used on line #{first.location.start_line}", 'an id must be unique in the page')
          end
          @seen[id] << call
        end

        private
          # In a loop, without a condition that may let only one element have it.
          def repeated?(path)
            path.include?(:loop) && path.reverse.take_while { |place| place != :loop }.none?(Array)
          end

          # In different branches of the same condition: never both rendered.
          def exclusive?(path, other)
            path.any? do |id, branch|
              branch && other.any? { |other_id, other_branch| other_id == id && other_branch != branch }
            end
          end
      end
    end
  end
end
