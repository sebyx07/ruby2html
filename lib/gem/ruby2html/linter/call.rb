# frozen_string_literal: true

module Ruby2html
  class Linter
    # A method call as the rules see it. +position+ says what becomes of its
    # value (see Walker), +path+ which branches and loops it is in.
    class Call
      # +name+ as rendered; +key+ and +value+ are nodes.
      Attribute = Struct.new(:name, :key, :value)

      attr_reader :node, :position, :path, :scope

      def initialize(node, position, path, scope)
        @node = node
        @position = position
        @path = path
        @scope = scope
      end

      def name
        node.name
      end

      # The element a tag method renders: turbo_frame => turbo-frame.
      def element
        name.to_s.tr('_', '-')
      end

      def void?
        Render::VOID_ELEMENTS.include?(element)
      end

      # Is it called in an <svg>, and not in one of its elements with HTML in them?
      def svg?
        path.reverse_each.find { |place| place == :svg || place == :html } == :svg
      end

      def location
        node.message_loc || node.location
      end

      # Positional arguments; a literal Hash in braces is one.
      def content
        @content ||= arguments.reject { |argument| argument.is_a?(Prism::KeywordHashNode) }
      end

      # Top-level attributes with a literal name.
      def attributes
        @attributes ||= pairs(keywords).filter_map do |pair|
          name = literal_name(pair.key)
          Attribute.new(name, pair.key, pair.value) if name
        end
      end

      # Attributes as they are rendered: nested Hashes expanded (data, aria,
      # ...), except the ones with a meaning of their own.
      def rendered_attributes(given = attributes)
        given.flat_map { |attribute| %w[class style].include?(attribute.name) ? attribute : expand(attribute) }
      end

      def attribute(name)
        attributes.find { |attribute| attribute.name == name }
      end

      # Arguments or attributes that only exist at runtime (*args, **options, ...).
      def open?
        arguments.any? { |argument| argument.is_a?(Prism::SplatNode) || argument.is_a?(Prism::ForwardingArgumentsNode) } ||
          !!keywords&.elements&.any?(Prism::AssocSplatNode)
      end

      # The literal block; not a `&block` argument.
      def block
        node.block if node.block.is_a?(Prism::BlockNode)
      end

      # Is it given one, as a literal or `&block`? `&nil` is none.
      def block?
        !node.block.nil? && !(node.block.is_a?(Prism::BlockArgumentNode) && node.block.expression.is_a?(Prism::NilNode))
      end

      # Are the keywords HTML attributes, as on a tag? For link_to and button_to
      # only after the URL: without one they are the URL's options.
      def html_options?
        return false unless scope.writer?(node)

        case name
        when :image_tag then true
        when :link_to, :button_to then content.size >= (block? ? 1 : 2)
        else false
        end
      end

      # Only a name, which may have been meant as a variable or method.
      def bare?
        arguments.empty? && !block? && node.opening_loc.nil?
      end

      private
        def arguments
          node.arguments&.arguments || []
        end

        def keywords
          arguments.find { |argument| argument.is_a?(Prism::KeywordHashNode) }
        end

        def pairs(hash)
          hash ? hash.elements.grep(Prism::AssocNode) : []
        end

        def literal_name(key)
          key.unescaped if key.is_a?(Prism::SymbolNode) || key.is_a?(Prism::StringNode)
        end

        def expand(attribute)
          return attribute unless attribute.value.is_a?(Prism::HashNode)

          pairs(attribute.value).flat_map do |pair|
            name = literal_name(pair.key)
            name ? expand(Attribute.new("#{attribute.name}-#{name.tr('_', '-')}", pair.key, pair.value)) : []
          end
        end
    end
  end
end
