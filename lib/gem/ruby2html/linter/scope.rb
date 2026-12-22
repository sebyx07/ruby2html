# frozen_string_literal: true

module Ruby2html
  class Linter
    # What a bare name means in a region. +kind+ is what self is there:
    #
    # - :template   the view; tag names win over everything but locals
    # - :renderer   a Ruby2html::Render (`html { }`); tag names win as well
    # - :component  a Ruby2html::Component; its own methods win over tags
    #
    # With an explicit self the last two are no different. In a template it is:
    # only receiverless calls are compiled into tags, so `self.label(:a, :b)` is
    # how to call the view's own method of that name, and it returns its value.
    class Scope
      TAGS = Render::TAG_METHODS.keys.to_set.freeze
      # Receivers that stand for the view: its helpers return, never write.
      VIEW = %i[helpers view_context].freeze

      attr_reader :kind, :values, :output_helpers, :declared

      # +declared+: method names the class around the region declares.
      # +certain+: false when a bare name may be something the linter can't see
      # (a local of a partial, a method of an unknown module).
      def initialize(kind, values, output_helpers:, declared: Set.new, certain: true)
        @kind = kind
        @values = values
        @output_helpers = output_helpers
        @declared = declared
        @certain = certain
        @parameters = {}
      end

      def certain?
        @certain
      end

      # Can the call be a tag, one of the DSL or a self-writing helper?
      def own?(node)
        node.receiver.nil? || (node.receiver.is_a?(Prism::SelfNode) && kind != :template)
      end

      # The scope of a `Render.new { }` block nested in this one.
      def renderer
        Scope.new(:renderer, values, output_helpers: output_helpers, declared: declared, certain: certain?)
      end

      def tag?(node)
        TAGS.include?(node.name) && own?(node) && !(kind == :component && declared.include?(node.name))
      end

      # plain, component and the rest of the DSL besides the tags.
      def dsl?(node)
        Render::DSL_METHODS.include?(node.name) && own?(node) && !(kind == :component && declared.include?(node.name))
      end

      # A helper called on self that is not redefined by the class.
      def helper?(node, names)
        own?(node) && !declared.include?(node.name) && (names.include?(node.name) || output_helpers.include?(node.name))
      end

      # A self-writing helper that has markup of its own.
      def writer?(node)
        helper?(node, Names::WRITERS)
      end

      # `helpers.link_to`, in a template `self.link_to`: the plain Rails helper.
      def view_call?(node)
        receiver = node.receiver
        return kind == :template if receiver.is_a?(Prism::SelfNode)

        receiver.is_a?(Prism::CallNode) && receiver.receiver.nil? && VIEW.include?(receiver.name) && !declared.include?(receiver.name)
      end

      # `Render.new { }` / `Ruby2html::Render.new { }`
      def self.render_block?(node)
        node.name == :new && node.block.is_a?(Prism::BlockNode) &&
          %w[Render Ruby2html::Render].include?(TypeIndex.constant_name(node.receiver))
      end

      # What the block's parameters are while it is visited: a :form or :svg
      # builder, whose calls write themselves, or an :element of a collection;
      # nil only hides an outer block's parameters of the same names.
      def with_parameters(block, kind)
        outer = @parameters
        @parameters = outer.merge(parameters(block).product([kind]).to_h)
        yield
      ensure
        @parameters = outer
      end

      def form_builder?(node)
        parameter_kind(node) == :form
      end

      def svg_builder?(node)
        parameter_kind(node) == :svg
      end

      # A field of a form_with builder, or an element of an svg.
      def builder_output?(node)
        svg_builder?(node.receiver) || (form_builder?(node.receiver) && Names::BUILDER_MARKUP.include?(node.name))
      end

      def builder?(node)
        form_builder?(node) || svg_builder?(node)
      end

      def element?(node)
        parameter_kind(node) == :element
      end

      # Does running this statement write output (at least on one path)? Only
      # what is certain by name counts: an unknown helper is taken as silent.
      def writes?(node)
        case node
        when Prism::CallNode then call_writes?(node)
        when Prism::AndNode, Prism::OrNode then writes?(node.right)
        when Prism::StatementsNode, Prism::ParenthesesNode, Prism::IfNode, Prism::UnlessNode, Prism::ElseNode, Prism::CaseNode,
             Prism::WhenNode, Prism::CaseMatchNode, Prism::InNode, Prism::BeginNode, Prism::RescueNode, Prism::WhileNode,
             Prism::UntilNode, Prism::ForNode
          node.compact_child_nodes.any? { |child| writes?(child) }
        else false
        end
      end

      private
        def call_writes?(node)
          return true if tag?(node) || dsl?(node) || helper?(node, Names::OUTPUT)
          return true if builder?(node.receiver) && !Names::BUILDER_READERS.include?(node.name)
          return true if kind == :component && node.name == :content && own?(node)

          (Names::ITERATORS.include?(node.name) || Names::MAPPERS.include?(node.name)) &&
            node.block.is_a?(Prism::BlockNode) && !node.block.body.nil? && writes?(node.block.body)
        end

        def parameter_kind(node)
          # By type, not class: older Prism versions have no nodes for `it`.
          case node&.type
          when :local_variable_read_node then @parameters[node.name]
          when :it_local_variable_read_node then @parameters[:it]
          end
        end

        def parameters(block)
          case block.parameters&.type
          when :block_parameters_node then (block.parameters.parameters&.requireds || []).grep(Prism::RequiredParameterNode).map(&:name)
          when :numbered_parameters_node then [:_1]
          when :it_parameters_node then [:it]
          else []
          end
        end
    end
  end
end
