# frozen_string_literal: true

# Loaded by TemplateCompiler.available? after Prism (Prism::Visitor must exist).
module Ruby2html
  module RailsComponents
    class TemplateCompiler
      # Walks the AST collecting edits. Method/class bodies are skipped: the
      # renderer local isn't visible there.
      class Collector < Prism::Visitor
        # Over-inclusive: `a <<b` counts too, `list << item` doesn't.
        HEREDOC = /<<[~-]?["'`a-zA-Z_\x80-\xFF]/n

        attr_reader :edits, :uses_helpers

        # source:: the parsed code; offsets are bytes
        # folder:: a TagFolder, or nil to only add receivers
        # stamp:: a SourceStamp, or nil
        def initialize(renderer_methods, source, folder:, stamp:)
          super()
          @renderer_methods = renderer_methods
          @source = source.b
          @heredocs = @source.match?(HEREDOC)
          @folder = folder
          @stamp = stamp
          @edits = []
          @uses_helpers = false
        end

        def visit_call_node(node)
          if node.receiver.nil? && node.message_loc
            fold = foldable(node)
            return fold.html ? write_html(node, fold.html) : write_tag(node, fold) if fold

            receiver = receiver_for(node.name)
            insert(node.message_loc.start_offset, receiver) if receiver
            return write_stamped(node) { super } if @stamp && @renderer_methods.include?(node.name)
          end
          return super unless own_renderer_block?(node)

          # The block belongs to a fresh renderer (e.g. Ruby2html::Render.new
          # { p 'x' }) and is instance_exec'd on it, so its receiverless calls
          # must stay receiverless. Visit everything except the block body.
          node.receiver&.accept(self)
          node.arguments&.accept(self)
        end

        # `title:`, short for `title: title`: there is no call to put a receiver on.
        def visit_implicit_node(node)
          receiver = receiver_for(node.value.name) if node.value.is_a?(Prism::CallNode)
          insert(node.location.end_offset, " #{receiver}#{node.value.name}") if receiver
        end

        # What `defined?` answers depends on the shape of the expression.
        def visit_defined_node(node)
          folder, stamp = @folder, @stamp
          @folder = @stamp = nil
          super
        ensure
          @folder, @stamp = folder, stamp
        end

        def visit_def_node(_node); end
        def visit_class_node(_node); end
        def visit_module_node(_node); end
        def visit_singleton_class_node(_node); end

        private
          # `Render.new { ... }` / `Ruby2html::Render.new { ... }`
          def own_renderer_block?(node)
            return false unless node.name == :new && node.block.is_a?(Prism::BlockNode)

            case node.receiver
            # Not #name: a constant path has none in the Prism of Ruby 3.3.
            when Prism::ConstantReadNode, Prism::ConstantPathNode then node.receiver.slice.match?(/\bRender\z/)
            else false
            end
          end

          def receiver_for(name)
            if @renderer_methods.include?(name)
              TemplateCompiler::RENDERER_PREFIX
            elsif helper_methods.include?(name)
              @uses_helpers = true
              TemplateCompiler::HELPERS_PREFIX
            end
          end

          def helper_methods
            @helper_methods ||= TemplateCompiler.helper_methods
          end

          def foldable(node)
            fold = @folder&.fold(node)
            return unless fold

            # Rewriting several lines keeps their newlines only: a heredoc's
            # body, even another call's, may be between them.
            stop = fold.html ? node.location.end_offset : arguments_end(node)
            fold unless @heredocs && !newlines(node.location.start_offset, stop).empty?
          end

          def write_html(node, html)
            start, stop = node.location.start_offset, node.location.end_offset
            replace(start, stop, "#{TemplateCompiler::RENDERER_PREFIX}__r2h_html(#{literal(html)}#{newlines(start, stop)})")
          end

          # a link[:label],       =>  __r2h_renderer.__r2h_tag("</a>".freeze,
          #   href: url do        =>  (link[:label]), "<a href=\"".freeze, :"href", (url), ...
          #
          # The values stay where they are, each on its line; only what is
          # around them is replaced. The parentheses are for a value that is a
          # call without any (`h2 t :title`).
          def write_tag(node, fold)
            cursor = node.location.start_offset
            text = "#{TemplateCompiler::RENDERER_PREFIX}__r2h_tag(#{literal(fold.close)},"
            if fold.content
              cursor = write_value(cursor, text, fold.content)
              text = "), #{literal(fold.fragments.first)}"
            else
              text += " nil, #{literal(fold.fragments.first)}"
            end

            fold.attributes.each_with_index do |(name, value), index|
              cursor = write_value(cursor, "#{text}, :#{name.name.dump},", value)
              text = "), #{literal(fold.fragments[index + 1])}"
            end
            stop = arguments_end(node)
            replace(cursor, stop, "#{text}#{newlines(cursor, stop)})")
            node.block&.accept(self)
          end

          # Returns the offset after the value.
          def write_value(cursor, text, value)
            start, stop = value.location.start_offset, value.location.end_offset
            lines = newlines(cursor, start)
            replace(cursor, start, "#{text}#{lines.empty? ? ' ' : lines}(")
            if value.is_a?(Prism::ImplicitNode)
              name = value.value.name
              receiver = receiver_for(name) if value.value.is_a?(Prism::CallNode)
              replace(start, stop, "#{receiver}#{name}")
            else
              value.accept(self)
            end
            stop
          end

          # The arguments' own edits come between the two halves.
          def write_stamped(node)
            before, after = @stamp.insertions(node)
            before.each { |offset, text| insert(offset, text) }
            yield
            after.each { |offset, text| insert(offset, text) }
          end

          def arguments_end(node)
            (node.closing_loc || node.arguments&.location || node.message_loc).end_offset
          end

          # String#dump is ASCII on one line, whatever is in the String.
          def literal(string)
            string ? "#{string.dump}.freeze" : 'nil'
          end

          def newlines(start, stop)
            "\n" * @source.byteslice(start, stop - start).count("\n")
          end

          def insert(offset, text)
            replace(offset, offset, text)
          end

          def replace(start, stop, text)
            @edits << [start, stop, text]
          end
      end
    end
  end
end
