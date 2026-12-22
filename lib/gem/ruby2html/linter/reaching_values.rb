# frozen_string_literal: true

module Ruby2html
  class Linter
    # What a local variable may hold at one place where it is read:
    #
    #   url = '/'
    #   url = params[:next] if params[:next]
    #   a 'Back', href: url     # '/' or params[:next]
    #
    # A value that a condition vouches for is left out: after `url = '/' unless
    # local?(url)`, and in `if url.start_with?('/')`, it is no longer just anything,
    # but it still is in the `else`. A hint and no proof, see Condition.
    class ReachingValues
      # +root+: the code to follow, from its start to +read+.
      def initialize(root, read)
        @root = root
        @read = read
        @name = read.name
        @written = []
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

            @written << node.value
            node.is_a?(Prism::LocalVariableOrWriteNode) ? after | [node.value] : [node.value]
          when Prism::IfNode, Prism::UnlessNode then follow_if(node, held)
          when Prism::CaseNode, Prism::CaseMatchNode then follow_case(node, held)
          when Prism::AndNode, Prism::OrNode
            held = follow(node.left, held)
            goes_on = node.is_a?(Prism::AndNode)
            unvouched(node.left, !goes_on, held) | follow(node.right, unvouched(node.left, goes_on, held))
          when Prism::BeginNode then follow_begin(node, held)
          when Prism::RescueModifierNode
            first = @written.size
            follow(node.expression, held) | follow(node.rescue_expression, raised(held, first))
          when Prism::BlockNode, Prism::WhileNode, Prism::UntilNode, Prism::ForNode
            held | follow_children(node, held) # may not run
          when Prism::DefNode, Prism::ClassNode, Prism::ModuleNode then held # variables of their own
          when Prism::ReturnNode, Prism::NextNode, Prism::BreakNode
            follow_children(node, held)
            [] # nothing comes after it
          when Prism::CallNode
            after = follow_children(node, held)
            node.name == :raise && node.receiver.nil? ? [] : after
          else follow_children(node, held)
          end
        end

        def follow_children(node, held)
          follow_all(node.compact_child_nodes, held)
        end

        def follow_all(nodes, held)
          nodes.compact.inject(held) { |values, node| follow(node, values) }
        end

        # `retry` and `throw` are not followed.
        def follow_begin(node, held)
          first = @written.size
          after = follow_all([node.statements], held)
          raised = raised(held, first)
          after = follow_all([node.else_clause], after)
          after |= rescues(node).flat_map { |nodes| follow_all(nodes, raised) }
          return after unless node.ensure_clause

          # It runs in any case, but what follows it does not after an exception.
          any = raised(held, first)
          follow(node.ensure_clause, any) - (any - after)
        end

        # What may be held where an exception ends the code since the +first+
        # assignment. Any call can raise one: it is what was held before that code or
        # is assigned in it, checked or not.
        def raised(held, first)
          held | @written.drop(first)
        end

        # The nodes of each rescue.
        def rescues(node)
          clause = node.rescue_clause
          arms = []
          while clause
            following, own = clause.compact_child_nodes.partition { |child| child.is_a?(Prism::RescueNode) }
            arms << own
            clause = following.first
          end
          arms
        end

        def follow_if(node, held)
          held = follow(node.predicate, held)
          met = node.is_a?(Prism::IfNode)
          other = Branches.of(node).find { |branch| !branch.equal?(node.statements) }
          [[node.statements, met], [other, !met]].flat_map do |branch, outcome|
            left = unvouched(node.predicate, outcome, held)
            branch ? follow(branch, left) : left
          end.uniq
        end

        # `case url when '/a'` compares, `case when safe?(url)` asks. What is left
        # for the else (or for no branch at all) has passed every question.
        def follow_case(node, held)
          held = follow(node.predicate, held) if node.predicate
          left = held
          results = Branches.of(node).flat_map do |branch|
            next follow(branch, left) if branch.is_a?(Prism::ElseNode)

            questions = (branch.is_a?(Prism::WhenNode) ? branch.conditions : [branch.pattern]).map do |condition|
              Condition.new(condition, @name, subject: node.predicate)
            end
            left = [] if questions.any? { |question| question.vouches?(false) }
            follow(branch, questions.all? { |question| question.vouches?(true) } ? [] : held)
          end
          Branches.exhaustive?(node) ? results.uniq : results | left
        end

        def unvouched(condition, outcome, held)
          Condition.new(condition, @name).vouches?(outcome) ? [] : held
        end
    end
  end
end
