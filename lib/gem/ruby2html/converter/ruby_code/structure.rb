# frozen_string_literal: true

module Ruby2html
  class Converter
    class RubyCode
      # Parses the template's Ruby and finds out which tags open, continue and
      # close a block, and which statements are in each tag.
      class Structure
        BRANCH = /\A\s*(?:else|elsif|when|in|rescue|ensure)\b/

        # A variable is taken for a form builder by its name, or because one of
        # the methods is called on it that nothing but a builder has.
        BUILDER_NAME = /(?:\A|[_@])(?:f|ff|form|builder)\z/
        BUILDER_METHODS = (Linter::Names::BUILDER_MARKUP - %i[button fields label select submit]).freeze

        # `x if y`, as opposed to `if y ... end` and `y ? x : z`
        def self.guard?(node)
          case node
          when Prism::IfNode then !node.if_keyword_loc.nil? && node.end_keyword_loc.nil?
          when Prism::UnlessNode then node.end_keyword_loc.nil?
          else false
          end
        end

        def self.ternary?(node)
          node.is_a?(Prism::IfNode) && node.if_keyword_loc.nil?
        end

        # The names of the local variables, and of calls that may be to a local
        # passed to the template.
        attr_reader :locals, :bare_names
        # See RubyCode#jumps.
        attr_reader :jumps

        def initialize(source, tags, signature)
          unless RubyCode.prism?
            raise source.error('ERB needs Prism to be converted: it comes with Ruby 3.3 and newer, or gem install prism',
              tags.first.from)
          end

          @source = source
          @tags = tags
          @prefix = "def __template__(#{signature})\n"
          @statements = Hash.new { |hash, tag| hash[tag] = [] }.compare_by_identity
          @opened = Hash.new { |hash, tag| hash[tag] = [] }.compare_by_identity
          @closed = Hash.new { |hash, tag| hash[tag] = [] }.compare_by_identity
          @owners = {}.compare_by_identity
          @conditions = {}.compare_by_identity
          @builder_calls = {}.compare_by_identity
          @unsure_calls = {}.compare_by_identity
          @verbatim = {}.compare_by_identity
          @heredocs = {}.compare_by_identity
          @quotes = Hash.new { |hash, tag| hash[tag] = Edits.new(source) }.compare_by_identity
          definition = parse
          @locals = definition.locals.to_set
          @bare_names = Set.new
          @scopes = [definition]
          @parameters = { definition.object_id => parameters(definition) }
          @loops = []
          @uses = Hash.new { |hash, variable| hash[variable] = [] }
          @jumps = []
          walk(definition.body, passed_builders(definition.body)) if definition.body
          pair_tags
        end

        def role(tag)
          if @opened.key?(tag) then :open
          elsif @closed.key?(tag) then :close
          elsif BRANCH.match?(tag.code) then :branch
          else :none
          end
        end

        # The tag's outermost statements.
        def statements(tag)
          @statements.key?(tag) ? @statements[tag] : []
        end

        # See RubyCode#variables.
        def variables
          @uses.filter_map do |(scope, name), uses|
            first, = uses.find(&:last)
            [name, first, uses.map(&:first).uniq(&:object_id)] if first && !@parameters[scope].include?(name)
          end
        end

        # The nodes whose block starts in this tag and ends in another.
        def opened(tag)
          @opened.key?(tag) ? @opened[tag] : []
        end

        # The tag that opened the block this one continues or closes.
        def owner(tag)
          @owners[tag]
        end

        # The IfNode or UnlessNode whose keyword is in this tag.
        def condition(tag)
          @conditions[tag]
        end

        # Whether a call is a form_with builder's and writes itself.
        def builder_call?(node)
          @builder_calls.key?(node)
        end

        # Whether a call either writes its markup or returns it: on a builder the
        # template was given, which may be form_with's or another, or a method of
        # form_with's builder that Rails doesn't have.
        def unsure_call?(node)
          @unsure_calls.key?(node)
        end

        # Whether a string in the tag spans lines, so indenting them would change it.
        def verbatim?(tag)
          @verbatim.key?(tag)
        end

        # Edits that single-quote the tag's double-quoted strings where they can be.
        def quotes(tag)
          @quotes[tag]
        end

        def tag_at(offset)
          tag = @tags.bsearch { |candidate| candidate.code_to > offset }
          tag if tag && tag.code_from <= offset
        end

        def tag_of(node)
          tag_at(from(node))
        end

        # Whether a statement is one of its tag's outermost ones.
        def outermost?(node)
          statements(tag_of(node)).any? { |statement| statement.equal?(node) }
        end

        # Byte offsets in the source. Takes a node or a location.
        def from(node)
          start_of(node) - @prefix.bytesize
        end

        def to(node)
          (node.is_a?(Prism::Location) ? node : node.location).end_offset - @prefix.bytesize
        end

        # Where the last heredoc ends that starts between two offsets of the tag.
        def heredoc_end(tag, from, to)
          @heredocs.fetch(tag, []).filter_map { |start, finish| finish if start >= from && start < to }.max
        end

        def spans_tags?(block)
          block.is_a?(Prism::BlockNode) && !tag_at(from(block.opening_loc)).equal?(tag_at(from(block.closing_loc)))
        end

        private
          def start_of(node)
            (node.is_a?(Prism::Location) ? node : node.location).start_offset
          end

          def parse
            result = Prism.parse("#{@prefix}#{program}\nend")
            return result.value.statements.body.first if result.success?

            error = result.errors.first
            offset = from(error.location).clamp(0, @source.text.bytesize)
            raise @source.error("the ERB is not valid Ruby: #{error.message}", offset)
          end

          def program
            ruby = @source.text.b.gsub(/[^\n]/n, ' ')
            @tags.each do |tag|
              ruby[tag.code_from, tag.code.bytesize] = tag.code.b
              ruby[tag.code_to, 2] = "\n;" # the newline also ends a comment
            end
            ruby.force_encoding(Encoding::UTF_8)
          end

          # The variables of the template's caller that seem to be form builders.
          def passed_builders(node, found = {})
            name = variable(node.receiver) if node.is_a?(Prism::CallNode) && Linter::Names::BUILDER_MARKUP.include?(node.name)
            found[name] = :passed if name && (BUILDER_METHODS.include?(node.name) || BUILDER_NAME.match?(name))
            node.compact_child_nodes.each { |child| passed_builders(child, found) }
            found
          end

          # The name of a local variable, a local passed to the template, or an instance variable.
          def variable(node)
            case node
            when Prism::LocalVariableReadNode, Prism::InstanceVariableReadNode then node.name
            when Prism::CallNode then node.name if node.variable_call?
            end
          end

          # +builders+: the names bound to a form builder here, with whose it is:
          # :form_with or :passed.
          def walk(node, builders)
            case node
            when Prism::StatementsNode then node.body.each { |statement| record_statement(statement) }
            when Prism::IfNode, Prism::UnlessNode then record_condition(node)
            when Prism::CallNode then return walk_call(node, builders)
            when Prism::StringNode, Prism::SymbolNode, Prism::InterpolatedStringNode then record_string(node)
            when Prism::NextNode, Prism::BreakNode, Prism::RedoNode then record_jump(node)
            when Prism::LocalVariableReadNode then record_use(node, assigns: false)
            when Prism::LocalVariableWriteNode, Prism::LocalVariableTargetNode, Prism::LocalVariableOrWriteNode,
                 Prism::LocalVariableAndWriteNode, Prism::LocalVariableOperatorWriteNode
              record_use(node, assigns: true)
            end
            record_span(node)
            within(node) { node.compact_child_nodes.each { |child| walk(child, builders) } }
          end

          # Keeps track of the scopes and loops around the node.
          def within(node)
            scope = node.is_a?(Prism::BlockNode) || node.is_a?(Prism::LambdaNode) || node.is_a?(Prism::DefNode)
            loop = scope || node.is_a?(Prism::WhileNode) || node.is_a?(Prism::UntilNode) || node.is_a?(Prism::ForNode)
            @scopes.push(node) if scope
            @parameters[node.object_id] = parameters(node) if scope
            @loops.push(node) if loop
            yield
          ensure
            @scopes.pop if scope
            @loops.pop if loop
          end

          # The names in the parameter list of a block or method.
          def parameters(scope)
            nodes = [scope.parameters].compact
            nodes.each { |node| nodes.concat(node.compact_child_nodes) }
            nodes.filter_map { |node| node.name if node.type.end_with?('_parameter_node') && node.respond_to?(:name) }
          end

          def record_use(node, assigns:)
            @locals << node.name if assigns
            scope = @scopes[-1 - node.depth]
            @uses[[scope.object_id, node.name]] << [tag_of(node), assigns]
          end

          def record_jump(node)
            opening, = delimiters(@loops.last)
            opener = tag_at(from(opening)) if opening
            @jumps << [tag_of(node), opener] if opener
          end

          def walk_call(node, builders)
            record_builder_call(node, builders[variable(node.receiver)])
            @bare_names << node.name if node.variable_call?
            node.compact_child_nodes.each do |child|
              walk(child, child.is_a?(Prism::BlockNode) ? block_builders(node, child, builders) : builders)
            end
          end

          def record_builder_call(node, builder)
            return if builder.nil?

            if Linter::Names::BUILDER_MARKUP.include?(node.name)
              (builder == :form_with ? @builder_calls : @unsure_calls)[node] = true
            elsif !Linter::Names::BUILDER_READERS.include?(node.name) && (node.arguments || node.block)
              @unsure_calls[node] = true
            end
          end

          def block_builders(call, block, builders)
            @locals.merge(block.locals)
            builders = builders.except(*block.locals)
            yielded = yielded_builder(call)
            parameters = block.parameters.parameters if yielded && block.parameters.is_a?(Prism::BlockParametersNode)
            first = parameters&.requireds&.first
            first.is_a?(Prism::RequiredParameterNode) ? builders.merge(first.name => yielded) : builders
          end

          def yielded_builder(call)
            return :form_with if printed_form_with?(call)
            return unless %i[fields fields_for].include?(call.name)

            if builder_call?(call) then :form_with
            elsif unsure_call?(call) then :passed
            end
          end

          # Only the wrapped form_with yields a builder that writes itself, and
          # it is only used where form_with is what the tag prints.
          def printed_form_with?(call)
            return false unless call.name == :form_with && call.receiver.nil?

            tag = tag_of(call)
            statement = statements(tag).first
            statement = statement.statements.body.first while Structure.guard?(statement)
            tag.output? && statement.equal?(call)
          end

          def record_statement(node)
            statements = @statements[tag_of(node)]
            nested = statements.any? { |outer| from(node).between?(from(outer), to(outer) - 1) }
            statements << node unless nested
          end

          def record_condition(node)
            keyword = node.is_a?(Prism::IfNode) ? node.if_keyword_loc : node.keyword_loc
            @conditions[tag_at(from(keyword))] ||= node if keyword && !Structure.guard?(node)
          end

          def record_string(node)
            opening = node.opening_loc
            return unless opening

            tag = tag_of(node)
            text = @source.slice(from(node), to(node))
            if opening.slice.start_with?('<<')
              @verbatim[tag] = true
              (@heredocs[tag] ||= []) << [from(node), to(node.closing_loc)]
            elsif text.include?("\n") then @verbatim[tag] = true
            end
            return unless opening.slice == '"' && !node.is_a?(Prism::InterpolatedStringNode)
            return if text.match?(/['\\]/)

            closing = node.closing_loc
            @quotes[tag].replace(from(opening), to(opening), "'")
            @quotes[tag].replace(from(closing), from(closing) + 1, "'") # the closing of `"a": 1` is `":`
          end

          def record_span(node)
            opening, closing = delimiters(node)
            return unless opening && closing

            first = tag_at(from(opening))
            last = tag_at(from(closing))
            return if first.equal?(last)

            if node.is_a?(Prism::DefNode) || node.is_a?(Prism::ClassNode) || node.is_a?(Prism::ModuleNode)
              raise @source.error("markup inside a #{opening.slice} can't be converted: use a partial or a component", first.from)
            end

            @opened[first] << node
            @closed[last] << first
          end

          def delimiters(node)
            case node
            when Prism::IfNode
              [node.if_keyword_loc, node.end_keyword_loc] unless node.if_keyword_loc&.slice == 'elsif'
            when Prism::UnlessNode then [node.keyword_loc, node.end_keyword_loc]
            when Prism::WhileNode, Prism::UntilNode then [node.keyword_loc, node.closing_loc]
            when Prism::CaseNode, Prism::CaseMatchNode then [node.case_keyword_loc, node.end_keyword_loc]
            when Prism::ForNode then [node.for_keyword_loc, node.end_keyword_loc]
            when Prism::BeginNode then [node.begin_keyword_loc, node.end_keyword_loc]
            when Prism::BlockNode, Prism::LambdaNode, Prism::ParenthesesNode then [node.opening_loc, node.closing_loc]
            when Prism::DefNode then [node.def_keyword_loc, node.end_keyword_loc]
            when Prism::ClassNode then [node.class_keyword_loc, node.end_keyword_loc]
            when Prism::ModuleNode then [node.module_keyword_loc, node.end_keyword_loc]
            end
          end

          # A tag may open several blocks at once, as long as one tag closes them.
          def pair_tags
            open = []
            @tags.each do |tag|
              role = role(tag)
              if role == :open && (@closed.key?(tag) || BRANCH.match?(tag.code))
                raise @source.error('this tag ends one block and starts another: split it into two tags', tag.from)
              end

              @owners[tag] = open.last unless role == :open || role == :none
              open.pop if role == :close
              open.push(tag) if role == :open
              next if role != :close || @closed[tag].all? { |opener| opener.equal?(@owners[tag]) }

              raise @source.error('blocks that start in different tags end in this one: give each its own <% end %>', tag.from)
            end
          end
      end
    end
  end
end
