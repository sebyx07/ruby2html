# frozen_string_literal: true

module Ruby2html
  class Linter
    # What a local variable may hold at one place where it is read:
    #
    #   url = '/'
    #   url = params[:next] if params[:next]
    #   a 'Back', href: url     # '/' or params[:next]
    #
    # A value that a condition has looked at is left out: after `url = '/' unless
    # local?(url)`, and in `if url.start_with?('/')`, it is no longer just anything.
    class ReachingValues
      # They only ask whether there is a value.
      PRESENCE = %i[nil? blank? present? empty? any?].freeze
      COMPARISONS = %i[== != === =~ match].freeze

      # +root+: the code to follow, from its start to +read+.
      def initialize(root, read)
        @root = root
        @read = read
        @name = read.name
      end

      # The nodes that are assigned.
      def to_a
        catch(:read) do
          follow_children(@root, [])
          []
        end
      end

      private
        # Returns what the variable holds after +node+, given what it held before.
        def follow(node, held)
          throw :read, held if node.equal?(@read)

          case node
          when Prism::LocalVariableWriteNode, Prism::LocalVariableAndWriteNode, Prism::LocalVariableOrWriteNode
            after = follow(node.value, held)
            return after unless node.name == @name

            node.is_a?(Prism::LocalVariableOrWriteNode) ? after | [node.value] : [node.value]
          when Prism::IfNode, Prism::UnlessNode, Prism::CaseNode, Prism::CaseMatchNode then follow_branches(node, held)
          when Prism::AndNode, Prism::OrNode
            after = unchecked(node.left, follow(node.left, held))
            after | follow(node.right, after)
          when Prism::BlockNode, Prism::WhileNode, Prism::UntilNode, Prism::ForNode, Prism::RescueNode
            held | follow_children(node, held) # may not run
          when Prism::DefNode, Prism::ClassNode, Prism::ModuleNode then held # variables of their own
          else follow_children(node, held)
          end
        end

        def follow_children(node, held)
          node.compact_child_nodes.inject(held) { |values, child| follow(child, values) }
        end

        def follow_branches(node, held)
          condition = node.predicate
          held = unchecked(condition, follow(condition, held)) if condition
          results = Branches.of(node).flat_map { |branch| follow(branch, held) }
          Branches.exhaustive?(node) ? results.uniq : results | held
        end

        def unchecked(condition, held)
          checks?(condition) ? [] : held
        end

        def checks?(node)
          return true if node.is_a?(Prism::CallNode) && check?(node)

          node.compact_child_nodes.any? { |child| checks?(child) }
        end

        # `safe?(url)`, `HOSTS.include?(url)`, `url.start_with?('/')`, `url == '/'`
        def check?(call)
          return true if call.arguments && reads?(call.arguments)
          return false unless call.receiver && reads?(call.receiver)

          COMPARISONS.include?(call.name) || (call.name.end_with?('?') && !PRESENCE.include?(call.name))
        end

        def reads?(node)
          (node.is_a?(Prism::LocalVariableReadNode) && node.name == @name) || node.compact_child_nodes.any? { |child| reads?(child) }
        end
    end
  end
end
