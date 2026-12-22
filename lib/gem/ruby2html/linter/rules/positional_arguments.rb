# frozen_string_literal: true

module Ruby2html
  class Linter
    module Rules
      # div 'a', 'b'          # ArgumentError
      # div({ class: 'x' })   # the Hash is the content, not the attributes
      class PositionalArguments < Rule
        rule 'positional-arguments', :error, 'more than one content argument, or a Hash literal as content'

        def on_tag(call)
          return if call.open?

          if call.content.any?(Prism::HashNode)
            hash = call.content.find { |argument| argument.is_a?(Prism::HashNode) }
            add(hash, "a Hash in braces is content for `#{call.name}`, not its attributes", 'drop the braces')
          elsif call.content.size > 1
            add(call.content[1], "`#{call.name}` takes one content argument, not #{call.content.size}: it raises ArgumentError",
                "use a block: `#{call.name} { plain ...; plain ... }`")
          end
        end

        def on_call(call)
          return unless %i[plain component].include?(call.name) && call.scope.dsl?(call.node) && call.content.size > 1 && !call.open?

          add(call.content[1], "`#{call.name}` takes one argument, not #{call.content.size}: it raises ArgumentError", 'call it once for each value')
        end
      end
    end
  end
end
