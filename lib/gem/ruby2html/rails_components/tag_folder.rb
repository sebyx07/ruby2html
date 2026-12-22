# frozen_string_literal: true

module Ruby2html
  module RailsComponents
    class TemplateCompiler
      # Renders the literal parts of a tag call at compile time.
      #
      #   a 'Home', href: url, class: 'nav'
      #
      # is rendered once by the real renderer, with a placeholder where a value
      # is only known at render time, and split there into the literal markup
      # around the values: `<a href="` and `" class="nav">Home</a>`. No rule
      # is repeated here, so the result can't differ from the call's own.
      #
      # #fold answers nil for every call it can't prove identical: splats and
      # block arguments, heredocs, names that aren't literals, an attribute given
      # twice, calls that raise (they have to raise at render time) and blocks
      # that are given an argument (svg).
      class TagFolder
        # fragments:: literal markup, one more than there are attributes
        # attributes:: the dynamic ones, { name => node of the value }
        # content:: the node of a dynamic content, or nil
        # close:: markup after the content or block, or nil
        Fold = Struct.new(:fragments, :attributes, :content, :close) do
          # The markup of a call with nothing dynamic about it, or nil.
          def html
            fragments.first if attributes.empty? && content.nil? && close.nil?
          end
        end

        DYNAMIC = Object.new.freeze
        PLACEHOLDER = "\u{10FFFF}r2h\u{10FFFF}" # nothing to escape in it

        # stamp:: a SourceStamp, or nil
        def initialize(renderer_methods, stamp)
          @renderer_methods = renderer_methods
          @stamp = stamp
          @folds = {}.compare_by_identity
        end

        def fold(node)
          @folds.fetch(node) { @folds[node] = build(node) }
        end

        private
          def build(node)
            block = node.block
            return unless @renderer_methods.include?(node.name) && original_method?(node.name)
            return unless block.nil? || block.is_a?(Prism::BlockNode)

            positional, keywords = (node.arguments&.arguments || []).partition { |argument| !argument.is_a?(Prism::KeywordHashNode) }
            return if positional.any? { |argument| argument.is_a?(Prism::SplatNode) || argument.is_a?(Prism::ForwardingArgumentsNode) }

            attributes = attribute_values(keywords.flat_map(&:elements))
            return unless attributes
            # `plain 'a' => 1` passes a Hash, not attributes. `plain { }` would raise
            # in #render, but trying it there has a price: after an ArgumentError from
            # `public_send(name, *values)`, CRuby 3.4 and 4.0 can run a later `plain { }`
            # without its argument instead of raising.
            arity = Render.instance_method(node.name).arity
            return unless arity.negative? || (attributes.empty? && positional.size == arity)

            attributes = @stamp.add(node, attributes) if @stamp
            values = positional.map { |argument| argument_value(argument) }
            content = positional.last if values.last.equal?(DYNAMIC)
            return if values.count(DYNAMIC) > (content && !block ? 1 : 0)

            dynamic = attributes.select { |_, value| value.is_a?(Prism::Node) }
            fragments, close = render(node.name, values, attributes, block)
            return unless fragments

            close = fragments.pop if content
            return unless split_at_values?(fragments, dynamic.keys, content)

            fold = Fold.new(fragments, dynamic, content, close)
            fold = with_static_block(fold, block) if block
            # `li text` and `ul { ... }` have no Hash to save: already as fast as it gets.
            fold if fold.html || !attributes.empty?
          end

          # An application may have redefined a tag, with an outcome that
          # differs from one render to the next.
          def original_method?(name)
            owner = Render.instance_method(name).owner
            owner.equal?(IMPLEMENTATION) || (owner.equal?(SvgTag) && original_method?(:custom_element))
          end

          # { name => literal value, or the node of a dynamic one }, or nil.
          def attribute_values(assocs)
            assocs.each_with_object({}) do |assoc, values|
              return nil unless assoc.is_a?(Prism::AssocNode)

              name = literal(assoc.key)
              return nil unless name.is_a?(String) || name.is_a?(Symbol)
              return nil if values.key?(name.to_sym) || !expression?(assoc.value)

              value = literal(assoc.value)
              values[name.to_sym] = value.equal?(DYNAMIC) ? assoc.value : value
            end
          end

          # The value of a shorthand (`href:`) has to be written out, but no
          # expression reads a local named like a keyword (`class:`), and `it`
          # and `_1` are something else in a block.
          def expression?(node)
            return true unless node.is_a?(Prism::ImplicitNode)
            return false unless node.value.is_a?(Prism::LocalVariableReadNode) || node.value.is_a?(Prism::CallNode)

            parsed = Prism.parse("tap { #{node.value.name} }")
            parsed.success? && parsed.value.statements.body.first.block.body.body.first.is_a?(Prism::CallNode)
          end

          # A Hash or Array is content by its #inspect, which depends on the
          # process' encodings: leave it to the render.
          def argument_value(node)
            case node
            when Prism::ArrayNode, Prism::HashNode then DYNAMIC
            else literal(node)
            end
          end

          # [fragments, markup after the block], or nil when the call can't be folded.
          def render(name, values, attributes, block)
            values = values.map { |value| value.equal?(DYNAMIC) ? PLACEHOLDER : value }
            attributes = attributes.transform_values { |value| value.is_a?(Prism::Node) ? PLACEHOLDER : value }
            renderer = Render.new
            output = renderer.current_output
            yielded = open_size = nil
            probe = proc do |*arguments|
              yielded = arguments
              open_size = output.bytesize
              nil
            end
            result = renderer.public_send(name, *values, **attributes, &(probe if block))
            return unless result.nil? && (block.nil? || yielded == [])

            [output.byteslice(0, open_size || output.bytesize).split(PLACEHOLDER, -1), (output.byteslice(open_size..) if block)]
          rescue StandardError
            nil
          end

          # What the runtime relies on: every value sits in ` name="..."`, and
          # the content after the start tag. It also tells a placeholder from
          # the same text in the template, where a void tag drops its content.
          def split_at_values?(fragments, names, content)
            fragments.size == names.size + 1 && (content.nil? || fragments.last.end_with?('>')) &&
              names.each_with_index.all? { |name, index| fragments[index].end_with?(%( #{name}=")) && fragments[index + 1].start_with?('"') }
          end

          # A block of nothing but calls with an #html is markup itself.
          def with_static_block(fold, block)
            return fold unless fold.attributes.empty? && block.parameters.nil?

            children = block.body.nil? ? [] : static_children(block.body)
            children ? Fold.new([[*fold.fragments, *children, fold.close].join], [], nil, nil) : fold
          end

          def static_children(body)
            return unless body.is_a?(Prism::StatementsNode)

            body.body.map do |node|
              return nil unless node.is_a?(Prism::CallNode) && node.receiver.nil? && node.message_loc

              fold(node)&.html || (return nil)
            end
          end

          # The value of a literal without interpolation, or DYNAMIC.
          def literal(node)
            case node
            when Prism::StringNode then string(node)
            when Prism::SymbolNode then symbol(node)
            when Prism::IntegerNode, Prism::FloatNode then node.value
            when Prism::TrueNode then true
            when Prism::FalseNode then false
            when Prism::NilNode then nil
            when Prism::InterpolatedStringNode then adjacent_strings(node)
            when Prism::ArrayNode then array(node)
            when Prism::HashNode then hash(node)
            else DYNAMIC
            end
          end

          # The body of a heredoc is on other lines, which stay as they are.
          def string(node)
            node.heredoc? ? DYNAMIC : text(node.unescaped)
          end

          # Escapes can spell invalid UTF-8: leave that to the render too.
          def text(string)
            utf8 = string.dup.force_encoding(Encoding::UTF_8)
            utf8.valid_encoding? ? utf8 : DYNAMIC
          end

          def symbol(node)
            name = text(node.unescaped)
            name.equal?(DYNAMIC) ? name : name.to_sym
          end

          # 'a' 'b', a long String continued over lines.
          def adjacent_strings(node)
            return DYNAMIC if node.heredoc? || !node.parts.all?(Prism::StringNode) || node.parts.any?(&:heredoc?)

            text(node.parts.map { |part| part.unescaped.b }.join)
          end

          def array(node)
            values = node.elements.map { |element| literal(element) }
            values.any? { |value| value.equal?(DYNAMIC) } ? DYNAMIC : values
          end

          def hash(node)
            node.elements.each_with_object({}) do |assoc, values|
              return DYNAMIC unless assoc.is_a?(Prism::AssocNode)

              key = literal(assoc.key)
              value = literal(assoc.value)
              return DYNAMIC if key.equal?(DYNAMIC) || value.equal?(DYNAMIC)

              values[key] = value
            end
          end
      end
    end
  end
end
