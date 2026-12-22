# frozen_string_literal: true

module Ruby2html
  class Linter
    module Rules
      # div { h2 'x'; 'suffix' }             # 'suffix' is not rendered
      # li { strong 'Name'; user.name }      # neither is the name
      class LostText < Rule
        rule 'lost-text', :error, 'a string or variable that nothing writes, such as a last value after other output'

        # A call for its effect, not for a value to show.
        ACTIONS = %i[call render render_in render_into draw show next pop shift clear save touch reload yield_self].freeze

        def on_dropped(node, _scope)
          return unless value?(node)

          report(node, "nothing writes #{describe(node)}: only the value of a block that wrote nothing becomes content")
        end

        # An attribute read as the last value. Unlike the rest it might do
        # something, so it is only a warning, and only on a collection's
        # element or an instance variable.
        def on_call(call)
          return unless call.position == :late && reader?(call)

          report(call.node, "the block already wrote output, so the value of `#{source(call.node)}` is ignored", severity: :warning)
        end

        private
          def report(node, message, **options)
            add(node, message, "write it: `plain #{source(node)}`", **options)
          end

          def value?(node)
            case node
            when Prism::StringNode then !node.unescaped.empty?
            when Prism::InterpolatedStringNode, Prism::SymbolNode, Prism::InterpolatedSymbolNode, Prism::IntegerNode, Prism::FloatNode,
                 Prism::InstanceVariableReadNode, Prism::LocalVariableReadNode then true
            else false
            end
          end

          def describe(node)
            case node
            when Prism::StringNode, Prism::InterpolatedStringNode then 'this string'
            else "`#{source(node, 'this value')}`"
            end
          end

          def reader?(call)
            node = call.node
            return false unless node.arguments.nil? && node.block.nil? && node.name.match?(/\A[a-z]\w*\z/) && !ACTIONS.include?(node.name)
            return false if Names::PURE.include?(node.name) # lost-output

            node.receiver.is_a?(Prism::InstanceVariableReadNode) || call.scope.element?(node.receiver)
          end
      end
    end
  end
end
