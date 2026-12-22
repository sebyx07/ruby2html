# frozen_string_literal: true

module Ruby2html
  class Linter
    # The alternatives of an if, unless or case.
    module Branches
      def self.of(node)
        node.compact_child_nodes.reject { |child| child.equal?(node.predicate) }
      end

      # Is one of them sure to run? Not without an else, except that a
      # `case ... in` that matches nothing raises.
      def self.exhaustive?(node)
        case node
        when Prism::CaseMatchNode then true
        when Prism::CaseNode then of(node).last.is_a?(Prism::ElseNode)
        else of(node).size == 2
        end
      end
    end
  end
end
