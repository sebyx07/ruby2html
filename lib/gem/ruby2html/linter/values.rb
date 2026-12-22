# frozen_string_literal: true

module Ruby2html
  class Linter
    # What can be told about an expression without running it. Local variables
    # are looked up in +root+, the code around the region.
    class Values
      REQUEST_SOURCES = %i[params cookies].freeze
      REQUEST_READERS = %i[params query_parameters request_parameters GET POST].freeze
      REQUEST_OWNERS = %i[helpers view_context controller request].freeze

      def initialize(root)
        @root = root
      end

      # `x.to_json`, `JSON.generate(x)`
      def self.json?(node)
        node.is_a?(Prism::CallNode) && (node.name == :to_json || (node.name == :generate && TypeIndex.constant_name(node.receiver) == 'JSON'))
      end

      # Is it HTML that no user input can have reached: literals, constants,
      # helpers that escape, and what is built from those alone?
      def safe_html?(node)
        safe?(node, :html)
      end

      # The same for JavaScript in an <svg>. What unsafe-html reports (raw and
      # html_safe) counts as safe here, so that there is one report.
      def safe_script?(node)
        safe?(node, :script)
      end

      # Can the value start with something from the request? Only then does the
      # user choose the scheme and host of a URL: "/search?q=#{params[:q]}" is fine.
      def user_controlled?(node, seen = [])
        case node
        when Prism::InterpolatedStringNode then user_controlled?(node.parts.first, seen)
        when Prism::CallNode
          request_data?(node) || (Names::SAME_START.include?(node.name) && !node.receiver.nil? && user_controlled?(node.receiver, seen))
        when Prism::LocalVariableReadNode
          return false if seen.include?(node.name)

          values = locals[node.name]
          values.is_a?(Array) && values.any? && values.all? { |value| user_controlled?(value, seen + [node.name]) }
        else results_of(node).any? { |result| user_controlled?(result, seen) }
        end
      end

      # The text of a literal up to its first interpolation, else nil.
      def leading_text(node)
        case node
        when Prism::StringNode then node.unescaped
        when Prism::InterpolatedStringNode then leading_text(node.parts.first)
        end
      end

      private
        # +kind+: a key of Names::SAFE. +seen+: the local variables being looked up.
        def safe?(node, kind, seen = [])
          case node
          when Prism::StringNode, Prism::SymbolNode, Prism::IntegerNode, Prism::FloatNode, Prism::NilNode, Prism::TrueNode,
               Prism::FalseNode, Prism::RegularExpressionNode, Prism::ConstantReadNode, Prism::ConstantPathNode then true
          when Prism::CallNode then safe_call?(node, kind, seen)
          when Prism::YieldNode then true
          when Prism::LocalVariableReadNode then safe_local?(node.name, kind, seen)
          when Prism::InterpolatedStringNode, Prism::ArrayNode then node.compact_child_nodes.all? { |part| safe?(part, kind, seen) }
          else
            results = results_of(node)
            results.any? && results.all? { |result| safe?(result, kind, seen) }
          end
        end

        # The nodes whose value +node+ may take.
        def results_of(node)
          case node
          when Prism::ParenthesesNode, Prism::EmbeddedStatementsNode then [node.is_a?(Prism::ParenthesesNode) ? node.body : node.statements]
          when Prism::StatementsNode then node.body.last(1)
          when Prism::ElseNode then [node.statements]
          when Prism::ImplicitNode then [node.value]
          when Prism::OrNode then [node.left, node.right]
          when Prism::AndNode then [node.right]
          when Prism::IfNode, Prism::UnlessNode then node.compact_child_nodes.drop(1)
          else []
          end.compact
        end

        def safe_call?(node, kind, seen)
          name = node.name
          return safe_raw?(node, kind, seen) if name == :raw || name == :html_safe
          return true if Names::SAFE.fetch(kind).include?(name) || (kind == :script && Values.json?(node))
          return safe_block?(node, kind, seen) if Names::MAPPERS.include?(name)
          return false if !Names::TRANSPARENT.include?(name) || node.block.is_a?(Prism::BlockNode) # gsub('x') { ... }
          return true if kind == :html && %i[t translate].include?(name) && html_translation?(node)
          return true if %i[[] fetch dig].include?(name) && TypeIndex.constant_name(node.receiver)

          (node.receiver.nil? || node.receiver.is_a?(Prism::SelfNode) || safe?(node.receiver, kind, seen)) &&
            arguments(node).all? { |argument| safe_argument?(argument, kind, seen) }
        end

        # unsafe-html reports the ones that aren't safe HTML. What is safe HTML may
        # still be anyone's JavaScript.
        def safe_raw?(node, kind, seen)
          value = node.name == :raw ? arguments(node).first : node.receiver
          kind == :html || !safe?(value, :html, seen) || safe?(value, :script, seen)
        end

        # Rails escapes what is interpolated into a `*_html` translation.
        def html_translation?(node)
          leading_text(arguments(node).first)&.match?(/(?:_|\.)html\z/)
        end

        def safe_block?(node, kind, seen)
          node.block.is_a?(Prism::BlockNode) && !node.block.body.nil? && safe?(node.block.body, kind, seen)
        end

        def safe_argument?(node, kind, seen)
          return safe?(node, kind, seen) unless node.is_a?(Prism::KeywordHashNode)

          node.elements.all? { |pair| pair.is_a?(Prism::AssocNode) && safe?(pair.value, kind, seen) }
        end

        def safe_local?(name, kind, seen)
          return true if seen.include?(name)

          values = locals[name]
          values.is_a?(Array) && values.any? && values.all? { |value| safe?(value, kind, seen + [name]) }
        end

        # `params`, `request.params`, `helpers.params`, `cookies`...
        def request_data?(node)
          owner = node.receiver
          return REQUEST_SOURCES.include?(node.name) && arguments(node).empty? && node.block.nil? if owner.nil? || owner.is_a?(Prism::SelfNode)
          return false unless owner.is_a?(Prism::CallNode) && REQUEST_OWNERS.include?(owner.name)

          REQUEST_SOURCES.include?(node.name) || (owner.name == :request && REQUEST_READERS.include?(node.name))
        end

        def arguments(node)
          node.arguments&.arguments || []
        end

        # Local variable name => everything it is given in +root+, or :unknown
        # when that can't be listed (parameters, multiple assignment).
        def locals
          @locals ||= {}.tap { |found| read_locals(@root, found) }
        end

        def read_locals(node, found)
          case node
          when Prism::LocalVariableWriteNode, Prism::LocalVariableOrWriteNode, Prism::LocalVariableAndWriteNode,
               Prism::LocalVariableOperatorWriteNode then give(found, node.name, node.value)
          when Prism::LocalVariableTargetNode, Prism::RequiredParameterNode, Prism::OptionalParameterNode, Prism::RestParameterNode,
               Prism::RequiredKeywordParameterNode, Prism::OptionalKeywordParameterNode, Prism::KeywordRestParameterNode,
               Prism::BlockParameterNode then found[node.name] = :unknown
          when Prism::CallNode
            if node.receiver.is_a?(Prism::LocalVariableReadNode) && %i[<< concat prepend insert replace].include?(node.name)
              arguments(node).each { |argument| give(found, node.receiver.name, argument) }
            end
          end
          node.compact_child_nodes.each { |child| read_locals(child, found) }
        end

        def give(found, name, value)
          (found[name] ||= []) << value unless found[name] == :unknown
        end
    end
  end
end
