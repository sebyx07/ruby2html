# frozen_string_literal: true

module Ruby2html
  class Linter
    module Rules
      # script 'if (a < b) {}'     # if (a &lt; b) {}
      # script data.to_json        # {&quot;id&quot;:1}
      #
      # In an <svg> browsers decode the entities, so there the code is fine; see
      # svg-script for what isn't.
      class EscapedCode < Rule
        rule 'escaped-code', :error, 'JavaScript or CSS as escaped text: & < > and quotes come out as entities, which browsers do not decode there'

        ESCAPED = /[&<>"']/
        # The types that make a <script> code. With any other it is data.
        JAVASCRIPT = %r{\A\s*(?:module|(?:text|application)/(?:x-)?(?:java|ecma)script)?\s*\z}i

        def on_tag(call)
          return if call.svg? || !%i[script style].include?(call.name)

          code_nodes(call).each do |node|
            characters = escaped_in(node)
            next unless characters

            add(node, "the code of a <#{call.element}> is escaped like any text: #{characters} would be written as entities", hint(call, node))
          end
        end

        private
          # The content argument, or what the block returns or passes to plain.
          def code_nodes(call)
            return call.content.first(1) if call.block.nil?

            statements = call.block.body.is_a?(Prism::StatementsNode) ? call.block.body.body : []
            written = statements.grep(Prism::CallNode).select { |node| node.name == :plain && node.receiver.nil? }
            written.empty? ? statements.last(1) : written.flat_map { |node| node.arguments&.arguments || [] }
          end

          def escaped_in(node)
            return 'the quotes of the JSON' if with_json?(node)

            found = literal_text(node).scan(ESCAPED).uniq
            found.join(' ') unless found.empty?
          end

          def literal_text(node)
            case node
            when Prism::StringNode then node.unescaped
            when Prism::InterpolatedStringNode then node.parts.map { |part| literal_text(part) }.join
            else ''
            end
          end

          def with_json?(node)
            return node.parts.any? { |part| with_json?(part) } if node.is_a?(Prism::InterpolatedStringNode)
            return with_json?(node.statements&.body&.last) if node.is_a?(Prism::EmbeddedStatementsNode)

            Values.json?(node)
          end

          def hint(call, node)
            return 'if it is trusted: `style { plain css.html_safe }`' if call.name == :style

            type = call.attribute('type')&.value
            if type.is_a?(Prism::StringNode) && !JAVASCRIPT.match?(type.unescaped)
              type = "type: #{type.location.slice}"
              return "if it is trusted: `script(#{type}) { plain code.html_safe }`" unless with_json?(node)

              return "keep the type, and escape the JSON for HTML: `script json_escape(#{source(node, 'data.to_json')}).html_safe, #{type}`"
            end

            '`plain javascript_tag(code)`, or if it is trusted `script { plain code.html_safe }`'
          end
      end
    end
  end
end
