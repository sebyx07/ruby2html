# frozen_string_literal: true

module Ruby2html
  class Converter
    class RubyCode
      # Writes a tag's code as ruby2html code (see RubyCode for the idea).
      #
      # A <%= tag's expression has leaves, the parts that end up being its
      # value: both sides of a ternary, the left side of `x if y`, else the
      # expression itself. A leaf that is a call to one of WRITERS stays as it
      # is; the others become `plain leaf`. Every other call to a writer needs
      # its value (see #rewrite).
      class Expressions
        # Helpers that write themselves in a template and return nil.
        WRITERS = (Render::OUTPUT_HELPERS + [:render]).to_set.freeze
        # These do so in ERB as well, so the view's own version is the same.
        STATEMENTS = %i[content_for provide cache cache_if cache_unless concat].to_set.freeze
        # Bare calls that mean ruby2html's own method in a template.
        TAKEN = (Render::TAG_METHODS.keys + Render::DSL_METHODS).to_set.freeze
        ERB_BUFFER = %i[output_buffer safe_concat].freeze
        # Loops that return a collection.
        LOOPS = %i[each each_with_index each_pair each_slice each_cons each_with_object map].freeze

        # Ruby's own methods that change what they are called on (besides `x!`
        # and `x.y = z`), and Rails' cycle. Every other method is taken for one
        # that only reads, with arguments or without: `t('.x')`, `post_path(x)`
        # and `badge(x)` are what templates are made of, and treating them as
        # `x.shift` would tear apart each tag that has two. llms.txt says so.
        CHANGES = %i[
          clear cycle delete_if getbyte getc gets increment keep_if next pop read readbyte readchar readline readlines readpartial
          rehash reset_cycle rewind shift sysread
        ].to_set.freeze
        # These need an argument for it: `row.store` is not Hash#store.
        CHANGES_WITH_ARGUMENT = %i[
          << []= add add? append concat delete delete? delete_at fill force_encoding insert prepend print printf push putc puts
          read_nonblock replace seek setbyte store subtract sysseek syswrite ungetbyte ungetc unshift update write write_nonblock
        ].to_set.freeze

        # What takes no parentheses as an argument (see #simple? for the rest).
        SIMPLE = %i[
          string_node interpolated_string_node symbol_node integer_node float_node nil_node true_node false_node self_node
          local_variable_read_node instance_variable_read_node class_variable_read_node global_variable_read_node
          constant_read_node constant_path_node array_node
        ].freeze

        # +partial+: whether a bare name that no tag assigns may be a local.
        def initialize(source, structure, warnings, partial:)
          @source = source
          @structure = structure
          @warnings = warnings
          @partial = partial
          @edits = {}.compare_by_identity
          @warned = Set.new
        end

        # Names that are (or may be) local variables: `label` alone would read
        # the variable instead of writing the tag.
        def local?(name)
          @structure.locals.include?(name) || (@partial && @structure.bare_names.include?(name))
        end

        # `name argument`, with parentheses where Ruby could read an operator.
        def call(name, argument)
          argument.match?(/\A[(*-]/) || local?(name.to_sym) ? "#{name}(#{argument})" : "#{name} #{argument}"
        end

        def statement(tag)
          return code(tag) unless tag.output?

          node = printed_node(tag)
          return unless node
          return call('component', argument(tag, *value_of(tag, node))) if tag.kind == :raw

          block = dsl_block(node)
          block ? dsl_code(tag, block) : print_code(tag, node)
        end

        def content(tag)
          node = printed_node(tag)
          return if node.nil? || tag.kind == :raw || !@structure.opened(tag).empty? || dsl_block(node)

          node = unwrap(node)
          return if Structure.guard?(node) || leaves(node).any? { |leaf| may_write?(leaf) }

          text(tag, *value_of(tag, node)) if simple?(node) || node.is_a?(Prism::YieldNode)
        end

        def quiet?(node)
          node = node.statements.body.first while Structure.guard?(node)
          case node
          when nil, Prism::WhileNode, Prism::UntilNode, Prism::ForNode, Prism::NextNode, Prism::BreakNode, Prism::ReturnNode then true
          when Prism::CallNode then writes?(node) || LOOPS.include?(node.name)
          else false
          end
        end

        def value(tag, bare:)
          node = printed_node(tag)
          return 'nil' unless node

          raw = raw_argument(node)
          escaped = escaped_argument(node)
          if raw || tag.kind == :raw
            warn(tag.from, 'raw output in an attribute: ruby2html escapes the value, so it must not be escaped already')
          end
          node, edits = value_of(tag, raw || escaped || node)
          if escapes?(node)
            to = @structure.to(node.arguments)
            edits += Edits.new(@source).close(to, ', escape: false', to)
          end
          if @structure.heredoc_end(tag, tag.code_from, tag.code_to)
            raise @source.error('a heredoc in an attribute value: assign it to a variable first', tag.from)
          end

          bare ? text(tag, node, edits) : argument(tag, node, edits)
        end

        def boolean?(tag)
          node = printed_node(tag)
          node = unwrap(node) if node
          case node
          when Prism::TrueNode, Prism::FalseNode then true
          when Prism::CallNode then node.name.match?(/\w\?\z|\A(?:!|==|!=|<|>|<=|>=)\z/)
          else false
          end
        end

        def tokens(tag)
          node = printed_node(tag)
          return unless node.is_a?(Prism::CallNode) && node.receiver.nil? && %i[class_names token_list].include?(node.name)
          return if node.arguments.nil? || node.block

          edits = rewrite_edits(tag)
          node.arguments.arguments.map do |argument|
            code = text(tag, argument, edits)
            argument.is_a?(Prism::KeywordHashNode) ? "{ #{code} }" : code
          end
        end

        def printed(tag)
          node = printed_node(tag)
          return "''" unless node

          raw = raw_argument(node)
          return text(tag, *value_of(tag, raw || node)) if raw || tag.kind == :raw

          "h(#{argument(tag, *value_of(tag, node))})"
        end

        def conditional?(tag)
          node = printed_node(tag)
          node = unwrap(node) if node
          Structure.guard?(node) || Structure.ternary?(node) || node.is_a?(Prism::AndNode)
        end

        def condition(tag)
          node = @structure.condition(tag)
          return if node.nil? || @structure.statements(tag).any? { |statement| !statement.equal?(node) }

          [keyword(node), condition_code(tag, node.predicate, code_edits(tag))]
        end

        def literal(tag)
          node = printed_node(tag)
          return unless node

          raw = raw_argument(node)
          node = unwrap(raw || node)
          raw = !raw.nil? || tag.kind == :raw
          text = literal_text(node, raw)
          return [text, nil, nil] if text

          text, keyword, condition = conditional_literal(node, raw)
          [text, keyword, condition_code(tag, condition, rewrite_edits(tag))] if text
        end

        def spaced?(tag)
          node = printed_node(tag)
          !node.nil? && leading_texts(node).any? { |text| text.match?(/\A\s/) }
        end

        def effect(tag)
          statements = @structure.statements(tag)
          return 0 if statements.empty?

          statements.any? { |node| changes?(node) } ? 2 : 1
        end

        def tag_attributes(tag)
          node = printed_node(tag)
          guard = node if Structure.guard?(node)
          node = unwrap(guard.statements.body.first) if guard
          return unless node.is_a?(Prism::CallNode) && node.name == :attributes && tag_builder?(node.receiver)
          return unless node.arguments && node.arguments.arguments.all?(Prism::KeywordHashNode)

          warn(tag.from, 'tag.attributes writes Arrays and Hashes in data and aria as JSON, ruby2html as words and as attributes')
          edits = rewrite_edits(tag)
          condition = guard ? [keyword(guard), condition_code(tag, guard.predicate, edits)] : [nil, nil]
          [text(tag, node.arguments, edits), *condition, keyword_names(node.arguments.arguments.first)]
        end

        private
          def changes?(node)
            return true if node.type.end_with?('_write_node')
            return true if node.is_a?(Prism::CallNode) &&
                           (CHANGES.include?(node.name) || (node.arguments && CHANGES_WITH_ARGUMENT.include?(node.name)) || node.name.match?(/\w[!=]\z/))

            node.compact_child_nodes.any? { |child| changes?(child) }
          end

          # nil when there are others than the ones to see.
          def keyword_names(hash)
            names = hash.elements.map { |pair| pair.key.unescaped if pair.is_a?(Prism::AssocNode) && pair.key.is_a?(Prism::SymbolNode) }
            names unless names.include?(nil)
          end

          # A condition that can also stand in front of `? :`.
          def condition_code(tag, node, edits)
            node = unwrap(node)
            argument(tag, node, edits + as_argument(node))
          end

          def tag_builder?(node)
            node.is_a?(Prism::CallNode) && node.receiver.nil? && node.name == :tag
          end

          # The one expression of an output tag; nil when it has none.
          def printed_node(tag)
            statements = @structure.statements(tag)
            raise @source.error('<%= %> with more than one statement: move all but the last into a <% %> before it', tag.from) if statements.size > 1

            opened = @structure.opened(tag)
            unless opened.all? { |node| node.is_a?(Prism::BlockNode) }
              raise @source.error('<%= %> around control flow: open the block with <% %>', tag.from)
            end
            statements.first
          end

          # --- <% %> ---

          def code(tag)
            from = tag.code_from + tag.code[/\A\s*/].bytesize
            to = tag.code_from + tag.code.rstrip.bytesize
            dedent(tag, code_edits(tag).slice(from, to), from) if from < to
          end

          # A closing or branch tag also holds parts of the opener's statement.
          def code_edits(tag)
            owner = @structure.owner(tag)
            edits = rewrite_edits(tag)
            return edits unless owner

            edits + (owner.output? ? print_edits(owner) : code_edits(owner))
          end

          # --- <%= %> ---

          def print_code(tag, node)
            node = unwrap(node)
            return guarded_code(tag, node) if Structure.guard?(node)

            edits = print_edits(tag)
            if leaves(node).size > 1
              return "if #{text(tag, node.predicate, edits)}\n#{indented(print_code(tag, node.statements.body.first))}\n" \
                     "else\n#{indented(print_code(tag, else_statement(node)))}\nend"
            end
            return text(tag, node, edits) if writes?(node)
            return 'plain yield' if text(tag, node, edits) == 'yield'

            call('plain', argument(tag, node, edits))
          end

          def guarded_code(tag, node)
            statement = print_code(tag, node.statements.body.first)
            return statement unless @structure.tag_of(node.predicate).equal?(tag) # `do %> ... <% end if x %>`

            condition = text(tag, node.predicate, print_edits(tag))
            return "#{statement} #{keyword(node)} #{condition}" unless statement.include?("\n")

            "#{keyword(node)} #{condition}\n#{indented(statement)}\nend"
          end

          def indented(code)
            Literal.indent(code, 1)
          end

          def keyword(node)
            (node.is_a?(Prism::UnlessNode) ? node.keyword_loc : node.if_keyword_loc).slice
          end

          # The edits for a tag printing its leaves.
          def print_edits(tag)
            @edits[tag] ||= @structure.statements(tag).reduce(@structure.quotes(tag)) do |edits, node|
              next edits if dsl_block(node)

              leaves = leaves(node)
              edits += rewrite(node, leaves.select { |leaf| may_write?(leaf) })
              leaves.reject { |leaf| writes?(leaf) }.reduce(edits) { |all, leaf| all + as_argument(leaf) }
            end
          end

          # The edits for a tag that must not write anything.
          def rewrite_edits(tag)
            @structure.statements(tag).reduce(@structure.quotes(tag)) { |edits, node| edits + rewrite(node, []) }
          end

          # The arguments #argument and #text need for the node as a value.
          def value_of(tag, node)
            node = unwrap(node)
            [node, rewrite_edits(tag) + as_argument(node)]
          end

          def leaves(node)
            node = unwrap(node)
            return leaves(node.statements.body.first) if Structure.guard?(node)
            return [node] unless Structure.ternary?(node)

            leaves = [node.statements.body.first, else_statement(node)].flat_map { |branch| leaves(branch) }
            leaves.any? { |leaf| may_write?(leaf) } ? leaves : [node]
          end

          def else_statement(ternary)
            (ternary.respond_to?(:subsequent) ? ternary.subsequent : ternary.consequent).statements.body.first
          end

          # Whether a call writes its markup itself where it is a leaf.
          def writes?(node)
            return false unless node.is_a?(Prism::CallNode)
            return @structure.builder_call?(node) if node.receiver
            return true if WRITERS.include?(node.name)

            # `content_for :title` alone reads the content
            STATEMENTS.include?(node.name) &&
              (node.name != :content_for || !node.block.nil? || (node.arguments && node.arguments.arguments.size > 1))
          end

          # The same for a call that perhaps does; `plain` before it is right either way.
          def may_write?(node)
            writes?(node) || @structure.unsure_call?(node)
          end

          # --- the calls inside an expression ---

          # Edits so that no call in +node+ writes by itself, except +leaves+.
          def rewrite(node, leaves, edits = Edits.new(@source))
            case node
            when Prism::StatementsNode
              node.body.each { |statement| rewrite(statement, leaves, edits) unless @structure.outermost?(statement) }
              return edits
            when Prism::DefNode then return edits
            when Prism::ImplicitNode
              bare_name(node.value, edits, "#{node.value.name}: ") if node.value.is_a?(Prism::CallNode)
              return edits
            when Prism::InstanceVariableReadNode
              erb_buffer(node) if node.name == :@output_buffer
            when Prism::CallNode
              if leaves.any? { |leaf| leaf.equal?(node) }
                leaves = block_leaves(node)
              else
                return_value(node, edits)
              end
              parenthesize(node, edits) if shorthand_last?(node)
            end
            node.compact_child_nodes.each { |child| rewrite(child, leaves, edits) }
            edits
          end

          # `link_to(x) { image_tag 'y' }`: what the block writes is captured.
          def block_leaves(call)
            block = call.block
            return [] if !block.is_a?(Prism::BlockNode) || @structure.spans_tags?(block)
            return [] unless block.body.is_a?(Prism::StatementsNode) && block.body.body.size == 1

            leaves(block.body.body.first).select { |leaf| may_write?(leaf) }
          end

          def return_value(node, edits)
            erb_buffer(node) if node.receiver.nil? && ERB_BUFFER.include?(node.name)
            if @structure.builder_call?(node)
              edits.wrap(@structure.from(node), @structure.to(node), 'capture { ', ' }')
            elsif @structure.unsure_call?(node) && Linter::Names::BUILDER_MARKUP.include?(node.name)
              edits.wrap(@structure.from(node), @structure.to(node), 'capture { plain(', ') }')
            elsif node.variable_call? && TAKEN.include?(node.name)
              bare_name(node, edits)
            elsif node.receiver.nil? && (WRITERS.include?(node.name) || TAKEN.include?(node.name))
              edits.insert(@structure.from(node), 'self.')
            end
          end

          # `render 'x', user:` would take its value from the next line.
          def shorthand_last?(node)
            last = node.arguments&.arguments&.last
            last = last.elements.last if last.is_a?(Prism::KeywordHashNode)
            last.is_a?(Prism::AssocNode) && last.value.is_a?(Prism::ImplicitNode)
          end

          def erb_buffer(node)
            raise @source.error("#{node.name} is ERB's own buffer, which a ruby2html template doesn't use", @structure.from(node))
          end

          # `title`: in a template that is a local variable or, without one, a
          # tag. It is never the view's method, which needs `self.`.
          def bare_name(node, edits, key = nil)
            name = node.name
            return unless TAKEN.include?(name)

            unless @partial
              from = @structure.from(node)
              return edits.replace(from, from + "#{name}#{':' if key}".bytesize, "#{key}self.#{name}")
            end
            return unless @warned.add?(name)

            warn(@structure.from(node), "`#{name}` is taken for a local variable of the partial; if it is a method, " \
                                        "write `self.#{name}`, since the bare name is a tag")
          end

          def warn(offset, message)
            message = "line #{@source.line(offset)}: #{message}"
            @warnings << message unless @warnings.include?(message)
          end

          # --- code as an argument ---

          # Parentheses for the outer calls of an argument, and braces for
          # their blocks: `plain foo x do` and `plain a || foo(x) do` would give
          # the block to plain.
          def as_argument(node, edits = Edits.new(@source))
            case node
            when Prism::YieldNode then parenthesize(node, edits)
            when Prism::CallNode
              parenthesize(node, edits)
              braces(node.block, edits)
              as_argument(node.receiver, edits)
              as_argument(node.arguments.arguments.first, edits) if node.receiver && node.arguments && node.name.match?(/\A\W+\z/)
            when Prism::OrNode, Prism::AndNode then [node.left, node.right].each { |side| as_argument(side, edits) }
            when Prism::IfNode
              [node.predicate, node.statements.body.first, else_statement(node)].each { |part| as_argument(part, edits) } if Structure.ternary?(node)
            end
            edits
          end

          def braces(block, edits)
            return unless block.is_a?(Prism::BlockNode) && block.opening_loc.slice == 'do'

            edits.replace(@structure.from(block.opening_loc), @structure.to(block.opening_loc), '{')
            edits.replace(@structure.from(block.closing_loc), @structure.to(block.closing_loc), '}')
          end

          def parenthesize(node, edits)
            name = node.is_a?(Prism::YieldNode) ? node.keyword_loc : node.message_loc
            return if (node.is_a?(Prism::YieldNode) ? node.lparen_loc : node.opening_loc) || !name.slice.match?(/\A\w+[?!]?\z/)

            block = node.block if node.is_a?(Prism::CallNode) && node.block.is_a?(Prism::BlockArgumentNode)
            arguments = [node.arguments, block].compact
            return if arguments.empty?

            edits.replace(@structure.to(name), @structure.from(arguments.first), '(')
            edits.close(@structure.to(arguments.last), ')', @structure.to(name))
          end

          # Whether Ruby takes the code as an argument, or before `:` or `,`.
          def simple?(node)
            case node
            when Prism::CallNode then !node.attribute_write?
            when Prism::OrNode, Prism::AndNode then node.operator_loc.slice.match?(/\A\W/)
            when Prism::IfNode then Structure.ternary?(node)
            when Prism::YieldNode then !(node.arguments.nil? && node.lparen_loc.nil?)
            else SIMPLE.include?(node.type)
            end
          end

          def argument(tag, node, edits)
            code = text(tag, node, edits)
            return code if simple?(node)
            return "(#{code})" if @structure.to(node) <= tag.code_to

            raise @source.error('a block of markup inside this expression can\'t be converted', tag.from)
          end

          def unwrap(node)
            while node.is_a?(Prism::ParenthesesNode) && node.body.is_a?(Prism::StatementsNode) && node.body.body.size == 1
              node = node.body.body.first
            end
            node
          end

          # `raw x` and `x.html_safe` print x unescaped.
          def raw_argument(node)
            return unless node.is_a?(Prism::CallNode)

            arguments = node.arguments ? node.arguments.arguments : []
            if node.receiver.nil? && node.name == :raw && arguments.size == 1 then arguments.first
            elsif node.receiver && node.name == :html_safe && arguments.empty? then node.receiver
            end
          end

          # `h x` returns x escaped, which ruby2html would do again.
          def escaped_argument(node)
            return unless node.is_a?(Prism::CallNode) && node.receiver.nil? && %i[h html_escape].include?(node.name)

            arguments = node.arguments ? node.arguments.arguments : []
            arguments.first if arguments.size == 1
          end

          # So does truncate, unless told not to.
          def escapes?(node)
            return false unless node.is_a?(Prism::CallNode) && node.receiver.nil? && node.name == :truncate && node.block.nil?

            arguments = node.arguments ? node.arguments.arguments : []
            options = arguments.last if arguments.size == 2
            arguments.size == 1 || (options.is_a?(Prism::KeywordHashNode) && !options.location.slice.include?('escape:'))
          end

          # --- literals ---

          # What ERB prints for a string literal: escaped unless it is raw.
          def literal_text(node, raw)
            case node
            when Prism::StringNode, Prism::SymbolNode then raw ? node.unescaped : Ruby2html.escape_html(node.unescaped)
            when Prism::NilNode then ''
            when Prism::CallNode
              argument = raw_argument(node)
              literal_text(argument, true) if argument
            end
          end

          # What the strings a tag may print start with, as in `" id=#{x}" if x`.
          def leading_texts(node)
            node = unwrap(node)
            case node
            when Prism::StringNode then [node.unescaped]
            when Prism::InterpolatedStringNode then leading_texts(node.parts.first)
            when Prism::AndNode then leading_texts(node.right)
            else
              return leading_texts(node.statements.body.first) if Structure.guard?(node)
              return [] unless Structure.ternary?(node)

              leading_texts(node.statements.body.first) + leading_texts(else_statement(node))
            end
          end

          def conditional_literal(node, raw)
            return [literal_text(node.statements.body.first, raw), keyword(node), node.predicate] if Structure.guard?(node)
            return [literal_text(node.right, raw), 'if', node.left] if node.is_a?(Prism::AndNode)
            return unless Structure.ternary?(node)

            yes = literal_text(node.statements.body.first, raw)
            no = literal_text(else_statement(node), raw)
            if no == '' then [yes, 'if', node.predicate]
            elsif yes == '' then [no, 'unless', node.predicate]
            end
          end

          # --- html(self) do ... end ---

          # The block of `html(self) { ... }` (RailsHelper) is ruby2html code.
          def dsl_block(node)
            return unless node.is_a?(Prism::CallNode) && node.receiver.nil? && node.name == :html
            return unless node.block.is_a?(Prism::BlockNode) && !@structure.spans_tags?(node.block)

            arguments = node.arguments ? node.arguments.arguments : []
            node.block if arguments.size == 1 && arguments.first.is_a?(Prism::SelfNode)
          end

          def dsl_code(tag, block)
            return unless block.body

            from = @structure.from(block.body)
            dedent(tag, @structure.quotes(tag).slice(from, @structure.to(block.body)), from)
          end

          # --- source text ---

          # The node's code, up to the end of the tag it starts in.
          def text(tag, node, edits)
            from = @structure.from(node)
            to = [@structure.to(node), tag.code_to].min
            heredoc = @structure.heredoc_end(tag, from, to)
            if heredoc
              unless @structure.statements(tag).first.equal?(node)
                raise @source.error('a heredoc in the middle of an expression: assign it to a variable first', tag.from)
              end
              to = heredoc
            end
            dedent(tag, edits.slice(from, to).rstrip, from)
          end

          # Moves the lines after the first to the left with it: by the column
          # the code starts in, or, if they start before that, by the
          # indentation of its line.
          def dedent(tag, code, from)
            first, *rest = code.lines
            return code if rest.empty?
            return first + rest.map { |line| "#{Literal::VERBATIM}#{line}" }.join if @structure.verbatim?(tag)

            margin = rest.reject { |line| line.strip.empty? }.map { |line| line[/\A\s*/].size }.min || 0
            before = @source.slice(from - @source.byte_column(from), from)
            margin = [margin, margin < before.size ? before[/\A\s*/].size : before.size].min
            first + rest.map { |line| line.strip.empty? ? "\n" : line[margin..] }.join
          end
      end
    end
  end
end
