# frozen_string_literal: true

module Ruby2html
  class Linter
    # Does a condition vouch for what a local variable holds, when it is true or
    # when it is false? `allowed?(url)` does when it is true, `url != '/'` when it
    # is false; without a value (`url.nil?`) there is nothing to vouch for.
    #
    # Told by the look of it, so this is a hint and no proof: what a check really
    # checks isn't known. Where it isn't clear which outcome is the good one, both
    # are taken for it, so that correct code isn't reported.
    class Condition
      COMPARISONS = %i[== != === =~ !~ match].freeze
      # The value is fine, or absent, when these are false.
      NEGATIVE = %i[!= !~ present? any?].freeze
      # It may look for something bad: `url.start_with?('javascript:')`, `external?(url)`.
      UNCLEAR = %r{
        http | (?<!\\)// | :['"] | script | unsafe | invalid | external | foreign | absolute | remote | block | black | banned |
        denied | deny | forbid | reject | bad | evil | malicious | error | \bfalse\b
      }ix

      # +subject+: of the case that +node+ is a condition of.
      def initialize(node, name, subject: nil)
        @node = node
        @name = name
        @subject = subject
      end

      # +outcome+: true or false, what the condition came to.
      def vouches?(outcome)
        (@subject ? outcomes_of_comparison : outcomes(@node))[outcome ? 0 : 1]
      end

      private
        # [vouches when true, vouches when false]
        def outcomes(node)
          case node
          when Prism::LocalVariableReadNode then [false, node.name == @name]
          when Prism::ParenthesesNode then outcomes(node.body)
          when Prism::StatementsNode then outcomes(node.body.last)
          when Prism::AndNode then combine(node) { |left, right| [left[0] || right[0], left[1] && right[1]] }
          when Prism::OrNode then combine(node) { |left, right| [left[0] && right[0], left[1] || right[1]] }
          when Prism::CallNode then outcomes_of_call(node)
          else unclear(node)
          end
        end

        # `case url when '/a'`
        def outcomes_of_comparison
          reads?(@subject) ? [true, UNCLEAR.match?(@node.location.slice)] : [false, false]
        end

        def combine(node)
          yield outcomes(node.left), outcomes(node.right)
        end

        def outcomes_of_call(call)
          return outcomes(call.receiver).reverse if call.name == :!
          return unclear(call) if !question?(call) || UNCLEAR.match?(call.location.slice)
          # `URI(url).host.nil?`: not about the value, but about what a check made of it.
          return unclear(call) if call.receiver && asked?(call.receiver) && !COMPARISONS.include?(call.name)

          NEGATIVE.include?(call.name) ? [false, true] : [true, false]
        end

        def unclear(node)
          Array.new(2, !node.nil? && asked?(node))
        end

        # Is there a question about the variable anywhere in it?
        def asked?(node)
          (node.is_a?(Prism::CallNode) && question?(node)) || node.compact_child_nodes.any? { |child| asked?(child) }
        end

        # `safe?(url)`, `HOSTS.include?(url)`, `url.start_with?('/')`, `url == '/'`
        def question?(call)
          return true if call.arguments && reads?(call.arguments)

          !call.receiver.nil? && reads?(call.receiver) && (COMPARISONS.include?(call.name) || call.name.end_with?('?'))
        end

        def reads?(node)
          (node.is_a?(Prism::LocalVariableReadNode) && node.name == @name) || node.compact_child_nodes.any? { |child| reads?(child) }
        end
    end
  end
end
