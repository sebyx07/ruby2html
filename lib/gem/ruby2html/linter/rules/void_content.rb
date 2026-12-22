# frozen_string_literal: true

module Ruby2html
  class Linter
    module Rules
      # input 'Name', type: 'text'
      class VoidContent < Rule
        rule 'void-content', :error, 'content or a block for a void tag (br, img, input, ...), which can have none'

        def on_tag(call)
          return unless call.void?

          if call.node.block
            add(call.location, "<#{call.element}> is a void tag: its block never runs", 'move the block out of it')
          elsif call.content.size == 1 && !call.content.first.is_a?(Prism::NilNode) && !call.content.first.is_a?(Prism::HashNode) && !call.open?
            add(call.content.first, "<#{call.element}> is a void tag: its content is ignored", 'it takes attributes only')
          end
        end
      end
    end
  end
end
