# frozen_string_literal: true

module Ruby2html
  class Linter
    # Finds the code that runs on a ruby2html renderer:
    #
    # - a `*.html.rb` template: all of it
    # - the block of `Ruby2html::Render.new { }`, of `html(self) { }`
    #   (RailsHelper) and of `html { }` in a method (ComponentHelper)
    # - the methods of a Ruby2html::Component subclass
    class Regions
      # +body+: the code; +position+: what becomes of its value (see Walker).
      Region = Struct.new(:body, :position, :scope)

      ENTRY_METHODS = %i[view_template call template].freeze
      # `html { }` in these is the <html> element of another builder (Phlex).
      FOREIGN_ENTRY_METHODS = %i[view_template template].freeze

      # A partial without a strict locals signature may be given any local.
      def self.template(program, output_helpers:, partial:)
        scope = Scope.new(:template, Values.new(program), output_helpers: output_helpers, certain: !partial)
        Region.new(program.statements, :dropped, scope)
      end

      def initialize(types, output_helpers)
        @types = types
        @output_helpers = output_helpers
      end

      def in(program)
        @regions = []
        visit(program, Place.new(root: program))
        @regions
      end

      private
        # Where the search is: enclosing class (a TypeIndex::Type) and its full
        # name, method name, and the node local variables are looked up in.
        Place = Struct.new(:type, :namespace, :method, :root, keyword_init: true)
        private_constant :Place

        def visit(node, place)
          case node
          when Prism::ClassNode, Prism::ModuleNode
            name = TypeIndex.qualify(node, place.namespace)
            visit_children(node, Place.new(type: @types[name], namespace: name, root: node))
          when Prism::SingletonClassNode then visit_children(node, Place.new(**place.to_h, type: nil)) # self is the class
          when Prism::DefNode
            return add_component_method(node, place.type) if component?(place.type) && node.receiver.nil?

            visit_children(node, Place.new(**place.to_h, method: node.name, root: node))
          when Prism::CallNode then visit_call(node, place)
          else visit_children(node, place)
          end
        end

        def visit_children(node, place)
          node.compact_child_nodes.each { |child| visit(child, place) }
        end

        def visit_call(node, place)
          return visit_children(node, place) unless node.block.is_a?(Prism::BlockNode)

          if Scope.render_block?(node) || html_block?(node, place)
            [node.receiver, node.arguments].compact.each { |outside| visit(outside, place) }
            add(node.block.body, :dropped, :renderer, place.type, place.root)
          elsif node.name == :new && (constant = TypeIndex.constant_name(node.receiver))
            visit_children(node, Place.new(**place.to_h, type: anonymous_type(constant, node, place), method: nil))
          else
            visit_children(node, place)
          end
        end

        # `html(self) { }` anywhere; `html { }` only in a method, where it is
        # ComponentHelper's. With attributes it is some builder's <html> tag.
        def html_block?(node, place)
          return false unless node.name == :html && node.receiver.nil? && !@types.declared(place.type).include?(:html)

          arguments = node.arguments&.arguments || []
          return arguments.size == 1 && !arguments.first.is_a?(Prism::KeywordHashNode) if arguments.any?

          !place.method.nil? && !FOREIGN_ENTRY_METHODS.include?(place.method)
        end

        # `Class.new(Ruby2html::Component) { def view_template ... }`
        def anonymous_type(constant, node, place)
          superclass = node.arguments&.arguments&.first
          @types.anonymous(superclass, node.block.body, place.namespace) if constant == 'Class' && superclass
        end

        def component?(type)
          @types.component?(type)
        end

        def add_component_method(node, type)
          add(node.body, ENTRY_METHODS.include?(node.name) ? :dropped : :unknown, :component, type, node, certain: !@types.opaque?(type))
        end

        def add(body, position, kind, type, root, certain: true)
          scope = Scope.new(kind, Values.new(root), output_helpers: @output_helpers, declared: @types.declared(type), certain: certain)
          @regions << Region.new(body, position, scope) if body
        end
    end
  end
end
