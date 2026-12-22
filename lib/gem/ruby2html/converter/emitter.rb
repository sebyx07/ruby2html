# frozen_string_literal: true

require_relative 'nodes'

module Ruby2html
  class Converter
    # Writes the tree as Ruby: one statement per node, `do ... end` blocks,
    # two spaces a level, lines of up to WIDTH characters where possible.
    class Emitter
      WIDTH = 100
      BUILDERS = %w[s svg_builder].freeze # the block parameter of an svg

      # HTML reads names in any case, so they are looked up in lower case.
      SVG_METHODS = SVG::TAG_METHODS.invert.transform_keys(&:downcase).freeze
      TAG_METHODS = Render::TAG_METHODS.invert.freeze

      def initialize(source, code)
        @source = source
        @code = code
        @builder = BUILDERS.chain((2..).lazy.map { |n| "#{BUILDERS.last}#{n}" }).find { |name| !code.local?(name) }
      end

      def emit(nodes)
        ruby = +''
        write(ruby, statements(nodes, 0), 0)
        ruby.gsub!(Literal::VERBATIM_LINES, '')
        raise Error.new('this template converts to Ruby that does not parse', 1) unless @code.valid?(ruby)

        ruby
      end

      private
        # +statements+ holds code and, for what is in a block, Arrays of it.
        def write(ruby, statements, depth)
          statements.each do |statement|
            next write(ruby, statement, depth + 1) if statement.is_a?(Array)

            ruby << Literal.indent(statement, depth) << "\n"
          end
        end

        # Flat but for the blocks. nil for what needs no code.
        def statements(nodes, depth)
          nodes.flat_map { |node| statement(node, depth) }.compact
        end

        def statement(node, depth)
          case node
          when Text then call('plain', [text(node)], depth) unless node.shown.empty?
          when Code then code(node.tag)
          when Element then element(node, depth)
          when Control
            control(node) { |nodes| node.raw ? raw_text(nodes, 'JS', depth + 1) : statements(nodes, depth + 1) }
          when Declaration then declaration(node)
          when Doctype then 'doctype'
          when Markup then call('component', [Literal::Text.new([node.html])], depth)
          when Comment then comment(node, depth)
          end
        end

        # Not `= nil`: the variable may be a local passed to the partial.
        def declaration(node)
          "#{node.name} ||= nil"
        end

        def text(node)
          Literal::Text.new([node.shown])
        end

        def code(tag)
          return @code.statement(tag) if tag.ruby?

          lines = tag.code.strip.lines.map(&:strip)
          lines.map { |line| "# #{line}".rstrip }.join("\n") unless lines.empty?
        end

        # Yields the nodes of each branch, and its tag, for their code.
        def control(control)
          statements = control.branches.flat_map do |tag, nodes|
            if tag.code.match?(/\A\s*case\b/) && !tag.code.match?(/\b(?:when|in)\b/)
              nodes = nodes.reject { |node| node.is_a?(Text) && node.value.strip.empty? }
              raise @source.error('markup between case and the first when', tag.from) unless nodes.all?(Code)
            end
            [code(tag), yield(nodes, tag)]
          end
          statements << code(control.closer)
        end

        # --- elements ---

        def element(element, depth)
          check_notes(element)
          notes = element.notes + notes_in(element.attributes)
          name, arguments, builder = method_for(element)
          attributes = Attributes.new(@source, @code, html: element.html?).arguments(element.attributes)
          content = content(element)
          arguments += [content] if content
          body = content ? [] : body(element, depth + 1)
          body << 'nil' if !body.empty? && prints_value?(element.children)
          suffix = " do#{" |#{@builder}|" if builder}" unless body.empty?
          [*notes.map { |tag| code(tag) }, call(name, arguments + attributes, depth, suffix), *([body, 'end'] if suffix)]
        end

        # The statements among the attributes go before the tag.
        def check_notes(element)
          return if element.notes.none?(&:ruby?)

          before = 0
          element.tags.each do |tag|
            effect = @code.effect([tag])
            if element.notes.none? { |note| note.equal?(tag) } then before = [before, effect].max
            elsif @code.ordered?(before, effect)
              raise @source.error("<%#{tag.code.rstrip} %> would run before the attributes in front of it: move it above the tag", tag.from)
            end
          end
        end

        # [method, first arguments, whether its block takes the SVG builder]
        def method_for(element)
          name = element.name
          if element.namespace == :svg
            method = SVG_METHODS[name.downcase]
            return ["#{@builder}.#{method}", []] if method
            return ['svg', [], svg_children?(element)] if name.casecmp?('svg')
          end
          method = TAG_METHODS[name.downcase]
          return [method.name, []] if method

          ['custom_element', [Literal::Text.new([name])]]
        end

        # An element's only child as its content argument, if it can be one. Ruby
        # evaluates that before the attributes, ERB after them.
        def content(element)
          return if element.raw_text? || Render::VOID_ELEMENTS.include?(element.name)

          visible = element.children.reject { |node| node.is_a?(Text) && node.shown.empty? }
          return unless visible.size == 1

          case node = visible.first
          when Text then text(node)
          when Code
            return if @code.ordered?(@code.effect(element.tags), @code.effect([node.tag]))

            code = @code.content(node.tag) if node.tag.ruby? && node.tag.output?
            Literal::Value.new(code) if code && !code.include?("\n")
          end
        end

        def body(element, depth)
          element.raw_text? ? raw_text(element.children, delimiter(element), depth) : statements(element.children, depth)
        end

        # A block that wrote nothing prints the value of its last statement if
        # that is text or a number: `p { x = 1 }`.
        def prints_value?(nodes)
          nodes = nodes.reject { |node| node.is_a?(Text) ? (node.shown || node.value).empty? : node.is_a?(Code) && !node.tag.ruby? }
          return false if nodes.any? { |node| [Text, Element, Comment, Markup].include?(node.class) }

          case last = nodes.last
          when Code then !@code.quiet?(last.tag)
          when Control
            opener = last.branches.first.first
            return !@code.quiet?(opener) unless @code.flow(opener) == :branches

            last.branches.any? { |_, inside| prints_value?(inside) }
          end
        end

        # The ERB comments in a list of attributes and their values
        def notes_in(items)
          items.flat_map do |item|
            case item
            when Attribute then notes_in([*item.name, *item.value])
            when Choice then item.cases.flat_map { |_, _, inner| notes_in(inner) }
            when Code then item.tag.ruby? ? [] : [item.tag]
            else []
            end
          end
        end

        # --- script, style and comments: text ruby2html must not escape ---

        def raw_text(nodes, delimiter, depth)
          nodes.first.value = nodes.first.value.sub(/\A(?:[ \t\f]*\n)+/, '') if nodes.first.is_a?(Text)
          nodes.last.value = nodes.last.value.rstrip if nodes.last.is_a?(Text)
          nodes = nodes.reject { |node| node.is_a?(Text) && node.value.empty? }
          return [] if nodes.empty?
          return raw_statements(nodes, depth, delimiter) unless nodes.all? { |node| prints?(node) }

          text = printed(nodes)
          return [heredoc(text, delimiter)] if text.any? { |part| part.is_a?(String) && part.include?("\n") }

          text[0] = text[0].lstrip if text[0].is_a?(String)
          [call('component', [Literal::Text.new(text)], depth)]
        end

        # The text with the control flow in it, piece by piece. With a
        # +delimiter+, pieces of whole lines become heredocs.
        def raw_statements(nodes, depth, delimiter = nil, previous = nil)
          delimiter = nil if nodes.any? { |node| node.is_a?(Text) && node.value.include?('`') }
          pieces = nodes.chunk_while { |a, b| prints?(a) && prints?(b) }
          pieces.flat_map do |piece|
            node = piece.first
            after = previous
            previous = node.is_a?(Control) ? node.closer : (node.tag if node.is_a?(Code))
            if node.is_a?(Control)
              control(node) { |inner, tag| raw_statements(inner, depth + 1, delimiter, tag) }
            elsif node.is_a?(Declaration) then declaration(node)
            elsif !prints?(node) then code(node.tag)
            else
              text = printed(piece)
              lines = delimiter && text.last.is_a?(String) && text.last.end_with?("\n") && line_start?(after)
              lines ? heredoc([*text[0..-2], text.last.chomp], delimiter) : call('component', [Literal::Text.new(text)], depth)
            end
          end.compact
        end

        # Whether the text after a tag starts a line: Erubi trims the newline
        # after a tag that is alone on its line.
        def line_start?(tag)
          tag.nil? || @source.slice(tag.to - 1, tag.to) == "\n"
        end

        def prints?(node)
          node.is_a?(Text) || (node.is_a?(Code) && node.tag.output?)
        end

        # The parts of a string with what ERB prints for +nodes+.
        def printed(nodes)
          Literal.merge(nodes.map { |node| node.is_a?(Text) ? node.value : Literal::Value.new(@code.printed(node.tag)) })
        end

        def heredoc(parts, delimiter)
          parts = dedent(parts) unless (template_literal = parts.any? { |part| part.is_a?(String) && part.include?('`') })
          plain = parts.all?(String)
          raw = plain && parts.any? { |part| part.match?(/\\|#[{$@]/) }
          body = parts.map do |part|
            if part.is_a?(Literal::Value) then "\#{#{part.code}}"
            else raw || plain ? part : part.gsub(/\\|#(?=[{$@])/) { |char| "\\#{char}" }
            end
          end.join
          delimiter += '_' while body.match?(/^[\s\0]*#{delimiter}$/)
          quoted = raw ? "'#{delimiter}'" : delimiter
          # The lines of a JavaScript template literal are part of its value.
          opener, body = template_literal ? ["<<-#{quoted}", body.gsub(/^/, Literal::VERBATIM)] : ["<<~#{quoted}", Literal.indent(body, 1)]
          # `component <<~JS` with a variable of that name is a shift.
          "component#{@code.local?('component') ? "(#{opener})" : " #{opener}"}\n#{body}\n#{delimiter}"
        end

        def dedent(parts)
          text = parts.map { |part| part.is_a?(String) ? part : "\1" }.join
          margin = text.scan(/^[ \t]*(?=[^ \t\n])/).map(&:size).min || 0
          line_start = true
          parts.map do |part|
            next (line_start = false) || part unless part.is_a?(String)

            part = part.sub(/\A[ \t]{0,#{margin}}/, '') if line_start
            line_start = false
            part.gsub(/[ \t]+(?=\n)/, '').gsub(/\n[ \t]{0,#{margin}}/, "\n")
          end
        end

        def delimiter(element)
          return 'CSS' if element.name == 'style'

          type = element.attributes.grep(Attribute).find { |attribute| attribute.name.grep(Text).map(&:value).join.casecmp?('type') }
          case type&.value.to_a.grep(Text).map(&:value).join
          when /json|importmap|speculationrules/ then 'JSON'
          when /html|template/ then 'HTML'
          else 'JS'
          end
        end

        # html_comment escapes, which only a comment for people can take.
        def comment(comment, depth)
          nodes = comment.nodes
          if nodes.any? { |node| !prints?(node) || (node.is_a?(Text) && node.value.match?(/[&<>"']/)) }
            return raw_statements([Text.new('<!--'), *nodes, Text.new('-->')], depth)
          end

          parts = nodes.map { |node| node.is_a?(Text) ? node.value : Literal::Value.new(@code.value(node.tag, bare: true)) }
          parts[0] = parts[0].lstrip if parts[0].is_a?(String)
          parts[-1] = parts[-1].rstrip if parts[-1].is_a?(String)
          call('html_comment', [Literal::Text.new(parts)], depth)
        end

        # --- layout ---

        def call(name, arguments, depth, suffix = nil)
          parentheses = name == @builder || @code.local?(name)
          return "#{name}#{'()' if parentheses}#{suffix}" if arguments.empty?

          width = WIDTH - (depth * 2) - suffix.to_s.size
          inline = arguments.map(&:inline).join(', ')
          # `main yield, id: 1` doesn't parse, `div id:` goes on to the next line.
          parentheses ||= inline.start_with?('yield,') || inline.end_with?(':')
          parentheses ||= inline.match?(/\A[(*-]/) # which Ruby could read as an operator
          line = parentheses ? "#{name}(#{inline})" : "#{name} #{inline}"
          return "#{line}#{suffix}" if line.size <= width && !line.include?("\n")

          if arguments.size == 1 && !parentheses && arguments.first.is_a?(Literal::Text)
            indent = ' ' * (name.size + 1)
            lines = arguments.first.wrapped(width - name.size - 1)
            return "#{name} #{lines.gsub(/\n(?!\0)/, "\n#{indent}")}#{suffix}"
          end
          "#{name}(\n#{Literal.indent(arguments.map { |argument| argument.wrapped(width - 2) }.join(",\n"), 1)}\n)#{suffix}"
        end

        def svg_children?(element)
          element.children.any? do |node|
            case node
            when Element
              node.namespace == :svg && (SVG_METHODS.key?(node.name.downcase) || node.name.casecmp?('svg') || svg_children?(node))
            when Control then node.branches.any? { |_, nodes| svg_children?(Element.new(nil, [], nodes)) }
            end
          end
        end
    end
  end
end
