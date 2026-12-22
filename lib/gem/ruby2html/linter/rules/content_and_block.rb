# frozen_string_literal: true

module Ruby2html
  class Linter
    module Rules
      # div('ignored') { span 'x' }
      class ContentAndBlock < Rule
        rule 'content-and-block', :error, 'content and a block for the same tag: the content is ignored'

        def on_tag(call)
          content = call.content.first
          return if call.void? || call.block.nil? || content.nil? || content.is_a?(Prism::NilNode) || content.is_a?(Prism::HashNode)
          return if call.scope.writes?(content) # output-as-argument

          add(content, "`#{call.name}` has a block, so its content argument is ignored", "write it in the block: `plain #{source(content)}`")
        end
      end
    end
  end
end
