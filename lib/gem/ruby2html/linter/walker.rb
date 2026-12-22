# frozen_string_literal: true

module Ruby2html
  class Linter
    # Walks a region in source order and hands every call and every dropped
    # value to the rules, with its position: what becomes of the value.
    #
    # - :dropped    nothing: a statement that isn't the last one, a template's
    #               last one, the body of `each`
    # - :late       nothing: the last value of a tag's block that has certainly
    #               written by then
    # - :output     the content of a tag, unless its block writes something
    # - :content    an argument of a tag or markup helper, or interpolated
    # - :attribute  an attribute value
    # - :used       some other expression reads it
    # - :unknown    it is returned to code the linter doesn't see
    #
    # The path of a call is what it is in: branches ([id, index]), loops (:loop),
    # places with rules of their own (:apart), and the elements that change how a
    # browser reads what is in them (:svg, :html for HTML inside it, :script).
    class Walker
      # The value is thrown away in these positions.
      DROPPED = %i[dropped late].freeze
      # It becomes part of the HTML in these.
      INSERTED = %i[content attribute].freeze
      # View helpers that put their arguments into the markup they return.
      WRAPPERS = %i[content_tag safe_join raw sanitize].freeze
      # The elements of an <svg> whose content is HTML again (integration points):
      # https://html.spec.whatwg.org/multipage/parsing.html#html-integration-point
      HTML_IN_SVG = %i[foreign_object desc title].freeze

      def initialize(scope, rules, report)
        @scope = scope
        @rule_classes = rules
        @report = report
        @rules = rules.map { |rule| rule.new(report) }
        @path = []
      end

      def walk(node, position)
        visit(node, position)
      end

      private
        def visit(node, position)
          case node
          when nil, Prism::DefNode, Prism::ClassNode, Prism::ModuleNode, Prism::SingletonClassNode then nil
          when Prism::StatementsNode then visit_statements(node.body, position)
          when Prism::CallNode then visit_call(node, position)
          when Prism::IfNode, Prism::UnlessNode, Prism::CaseNode, Prism::CaseMatchNode, Prism::WhenNode, Prism::InNode, Prism::ElseNode,
               Prism::BeginNode, Prism::RescueNode, Prism::RescueModifierNode, Prism::ParenthesesNode, Prism::ImplicitNode,
               Prism::AndNode, Prism::OrNode
            visit_choice(node, position)
          when Prism::EnsureNode then visit(node.statements, :dropped)
          when Prism::WhileNode, Prism::UntilNode, Prism::ForNode then visit_loop(node)
          when Prism::LambdaNode, Prism::ReturnNode, Prism::NextNode, Prism::BreakNode
            within(:apart) { visit_children(node, :unknown) }
          when Prism::InterpolatedStringNode
            drop(node) if DROPPED.include?(position)
            node.parts.each { |part| visit(part, :content) }
          when Prism::EmbeddedStatementsNode then visit(node.statements, position)
          when Prism::BlockNode then visit(node.body, :unknown)
          when Prism::ArgumentsNode then visit_children(node, position)
          when Prism::ArrayNode then visit_children(node, INSERTED.include?(position) ? position : :used)
          when Prism::HashNode, Prism::KeywordHashNode, Prism::AssocNode
            visit_children(node, position == :attribute ? :attribute : :used)
          else
            drop(node) if DROPPED.include?(position)
            visit_children(node, :used)
          end
        end

        def visit_children(node, position)
          node.compact_child_nodes.each { |child| visit(child, position) }
        end

        def visit_statements(statements, position)
          *before, last = statements
          before.each { |statement| visit(statement, :dropped) }
          position = :late if position == :output && before.any? { |statement| @scope.always_writes?(statement) }
          visit(last, position)
        end

        # Nodes that hand on the value of one of their children: the
        # conditions are read, the rest is a branch each.
        def visit_choice(node, position)
          conditions = conditions_of(node)
          node.compact_child_nodes.each_with_index do |child, index|
            next visit(child, :used) if conditions.include?(child)
            next visit(child, position) unless branching?(node)

            within([node.object_id, index]) { leaves?(child) ? within(:apart) { visit(child, position) } : visit(child, position) }
          end
        end

        def conditions_of(node)
          case node
          when Prism::IfNode, Prism::UnlessNode, Prism::CaseNode, Prism::CaseMatchNode then [node.predicate]
          when Prism::WhenNode then node.conditions
          when Prism::InNode then [node.pattern]
          when Prism::RescueNode then [*node.exceptions, node.reference]
          when Prism::AndNode, Prism::OrNode then [node.left]
          else []
          end
        end

        def branching?(node)
          case node
          when Prism::IfNode, Prism::UnlessNode, Prism::CaseNode, Prism::CaseMatchNode, Prism::BeginNode, Prism::AndNode, Prism::OrNode,
               Prism::RescueModifierNode then true
          else false
          end
        end

        # Does the branch end the block or method, so that what follows it is
        # an alternative to it?
        def leaves?(node)
          node = node.statements if node.is_a?(Prism::WhenNode) || node.is_a?(Prism::InNode) || node.is_a?(Prism::ElseNode)
          last = node.is_a?(Prism::StatementsNode) ? node.body.last : node
          last.is_a?(Prism::ReturnNode) || last.is_a?(Prism::NextNode) || last.is_a?(Prism::BreakNode)
        end

        def visit_loop(node)
          body = node.statements
          (node.compact_child_nodes - [body]).each { |child| visit(child, :used) }
          within(:loop) { visit(body, :dropped) }
        end

        def visit_call(node, position)
          call = Call.new(node, position, @path.dup.freeze, @scope)
          tag = @scope.tag?(node)
          @rules.each { |rule| tag ? rule.on_tag(call) : rule.on_call(call) }

          visit(node.receiver, :used)
          visit_arguments(call, tag)
          visit_block(call, tag)
        end

        def visit_arguments(call, tag)
          element = tag || @scope.svg_builder?(call.node.receiver) ||
                    (%i[link_to button_to image_tag].include?(call.name) && @scope.writer?(call.node))
          content = element || (WRAPPERS.include?(call.name) && (@scope.own?(call.node) || @scope.view_call?(call.node)))
          call.node.arguments&.arguments&.each do |argument|
            position = argument.is_a?(Prism::KeywordHashNode) ? (:attribute if element) : (:content if content)
            visit(argument, position || :used)
          end
        end

        def visit_block(call, tag)
          node = call.node
          return visit(node.block.expression, :used) if node.block.is_a?(Prism::BlockArgumentNode)
          return if call.block.nil? || Names::FOREIGN_BLOCKS.include?(call.name)

          body = call.block.body
          return Walker.new(@scope.renderer, @rule_classes, @report).walk(body, :dropped) if Scope.render_block?(node)
          return if %w[Class Module Struct].include?(TypeIndex.constant_name(node.receiver))

          if @scope.form_builder?(node.receiver) || (@scope.own?(node) && call.name == :form_with)
            # What collection_check_boxes and the like yield is no form builder: it returns its markup.
            form = call.name == :form_with || Names::BUILDER_GROUPS.include?(call.name)
            @scope.with_parameters(call.block, (:form if form)) { visit(body, :output) }
          elsif tag || @scope.svg_builder?(node.receiver) then visit_element(call, body)
          elsif @scope.dsl?(node) || @scope.helper?(node, Names::CAPTURING) || @scope.helper?(node, Names::RETURNING)
            @scope.with_parameters(call.block, nil) { visit(body, :output) }
          else visit_other_block(call, body)
          end
        end

        # The block of a void tag never runs.
        def visit_element(call, body)
          return if call.void?

          @scope.with_parameters(call.block, (:svg if call.name == :svg)) do
            place = place_in(call)
            place ? within(place) { visit(body, :output) } : visit(body, :output)
          end
        end

        def place_in(call)
          case call.name
          when :svg, :script then call.name
          when :template then :apart # a document of its own
          when *HTML_IN_SVG then :html if @scope.svg_builder?(call.node.receiver)
          end
        end

        def visit_other_block(call, body)
          if Names::ITERATORS.include?(call.name) || Names::MAPPERS.include?(call.name)
            # A tag's block ignores an Array, and so does a statement.
            ignored = Names::ITERATORS.include?(call.name) || DROPPED.include?(call.position) || call.position == :output
            @scope.with_parameters(call.block, :element) { within(:loop) { visit(body, ignored ? :dropped : :unknown) } }
          else
            @scope.with_parameters(call.block, nil) { visit(body, :unknown) }
          end
        end

        def drop(node)
          @rules.each { |rule| rule.on_dropped(node, @scope) }
        end

        def within(place)
          @path.push(place)
          yield
        ensure
          @path.pop
        end
    end
  end
end
