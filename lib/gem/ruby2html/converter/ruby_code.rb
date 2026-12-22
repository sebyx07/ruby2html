# frozen_string_literal: true

module Ruby2html
  class Converter
    # The Ruby of a template's ERB tags: how the tags nest, and each tag's code
    # rewritten for a ruby2html template.
    #
    # All tags are parsed as one program: the template with everything but the
    # tags' code blanked out, so a node's offset is also its place in the ERB
    # file and Prism sees the locals, blocks and branches the template has.
    #
    # The rewriting is about who writes. In ERB every helper returns its HTML
    # and <%= prints it. In ruby2html link_to and friends print themselves and
    # return nil, and a bare `label` is a tag. So where a tag's code uses the
    # value of such a call (`x ? link_to(a, b) : '-'`), it gets `self.`: that is
    # the view's own helper, which returns.
    class RubyCode
      autoload :Edits, File.expand_path('ruby_code/edits', __dir__)
      autoload :Expressions, File.expand_path('ruby_code/expressions', __dir__)
      autoload :Structure, File.expand_path('ruby_code/structure', __dir__)

      # What the output of a helper is like for the whitespace around it. Any
      # other helper may well return text.
      DISPLAY = {
        'turbo-frame' => %i[render yield fields_for fields turbo_frame_tag],
        'div' => %i[form_with form_for simple_form_for form_tag button_to simple_format paginate],
        'script' => %i[content_for provide javascript_tag javascript_include_tag stylesheet_link_tag javascript_importmap_tags
                       csrf_meta_tags csp_meta_tag]
      }.flat_map { |element, helpers| helpers.product([element]) }.to_h.freeze

      def initialize(source, tags, warnings, partial:)
        tags = tags.select { |tag| tag.ruby? || strict_locals(tag) }
        return unless tags.any?(&:ruby?)

        signature = tags.filter_map { |tag| strict_locals(tag) }.first
        @structure = Structure.new(source, tags.select(&:ruby?), signature)
        @expressions = Expressions.new(source, @structure, warnings, partial: partial && signature.nil?)
      end

      # What a tag does to the block structure: :open a block, start another
      # :branch of it, :close it, or :none.
      def role(tag)
        tag.ruby? ? @structure.role(tag) : :none
      end

      # Whether the block a tag opens is JavaScript or CSS.
      def raw_block?(tag)
        call = @structure.statements(tag).first
        return false unless call.is_a?(Prism::CallNode) && @structure.opened(tag).include?(call.block)

        (call.receiver.nil? && call.name == :javascript_tag) || Parser::RAW_TEXT.include?(built_element(call))
      end

      # The tag as a statement (which may open a block): `plain t('.x')`,
      # `link_to 'Home', root_path do`. nil when there is nothing in it.
      def statement(tag)
        @expressions.statement(tag)
      end

      # The tag's value as an element's content argument, or nil when it has
      # to be a statement of its own.
      def content(tag)
        @expressions.content(tag)
      end

      # The tag's value as an attribute value or, with +bare+, inside #{}.
      def value(tag, bare: false)
        @expressions.value(tag, bare:)
      end

      # Whether the value is plainly true or false, as in `x?` and `a == b`.
      def boolean?(tag)
        @expressions.boolean?(tag)
      end

      # The arguments of `class_names(...)`, which work as items of a class
      # Array. The call itself returns escaped text, so as a value `&` and `>`
      # would be escaped twice. nil for other code.
      def tokens(tag)
        @expressions.tokens(tag)
      end

      # The tag's output as ERB prints it, for #{} in raw text.
      def printed(tag)
        @expressions.printed(tag)
      end

      # Whether the tag prints `x if y`, `y ? x : z` or `y && x`.
      def conditional?(tag)
        @expressions.conditional?(tag)
      end

      # The condition of an if/unless/elsif tag as [keyword, code], else nil.
      def condition(tag)
        @expressions.condition(tag)
      end

      # `'checked' if x` as [text, keyword, condition], the keyword nil for a
      # plain string; nil for other code.
      def literal(tag)
        @expressions.literal(tag)
      end

      # Whether the tag may print text that starts with a space.
      def spaced?(tag)
        @expressions.spaced?(tag)
      end

      # What running the tags does: 0 when they have no code, 2 when it changes
      # something (`n += 1`, `items.shift`), else 1: it only reads. That goes by
      # the names of the methods, so `next_id` counts as reading.
      def effect(tags)
        tags.filter_map { |tag| @expressions.effect(tag) if tag.ruby? }.max || 0
      end

      # Whether code of these two effects gives something else in another order.
      def ordered?(effect, other)
        effect + other > 2
      end

      # The arguments of `tag.attributes(...)`, in the form of #literal, and
      # their names or nil.
      def tag_attributes(tag)
        @expressions.tag_attributes(tag)
      end

      # The name of the element a tag's output behaves like, for Whitespace.
      def display(tag)
        node = tag.output? && @structure.statements(tag).first
        node = node.statements.body.first while node && Structure.guard?(node)
        return 'span' unless node
        return DISPLAY[:yield] if node.is_a?(Prism::YieldNode)
        return 'span' unless node.is_a?(Prism::CallNode)

        built_element(node) || DISPLAY.fetch(node.name, 'span')
      end

      # :loop for a block that may run any number of times, :branches for an
      # if or case, :output for one that prints its markup itself, :capture for
      # markup that ends up elsewhere (with_x: the slots of a component).
      def flow(tag)
        return :output if tag.output?

        node = @structure.opened(tag).first
        case node
        when Prism::BlockNode, Prism::LambdaNode
          tag.code.match?(/\b(?:content_for|provide|capture|with_\w+)\b/) ? :capture : :loop
        when Prism::WhileNode, Prism::UntilNode, Prism::ForNode then :loop
        else :branches
        end
      end

      # Whether a :loop is known to run its block only once.
      def once?(tag)
        tag.code.match?(/\A\s*cache(?:_if|_unless)?\b/)
      end

      # Whether the tag's code surely has no text or number as its value.
      # A block returning one while writing nothing would print it.
      def quiet?(tag)
        tag.output? || @expressions.quiet?(@structure.statements(tag).last)
      end

      # For each local variable a tag assigns: its name, the tag that does so
      # first, and all tags that use it.
      def variables
        @structure ? @structure.variables : []
      end

      # [tag with a next, break or redo, tag that opens its block]
      def jumps
        @structure ? @structure.jumps : []
      end

      # Whether the name of a tag may also be a variable's.
      def local?(name)
        @expressions ? @expressions.local?(name.to_sym) : false
      end

      # Whether the converted code parses. Without ERB it is all literals.
      def valid?(ruby)
        @structure.nil? || Prism.parse("def __template__\n#{ruby}\nend").success?
      end

      def self.prism?
        require 'prism'
        true
      rescue LoadError
        false
      end

      private
        # `<%# locals: (title:) %>`: Rails' strict locals. The # isn't in the code of a comment.
        def strict_locals(tag)
          "##{tag.code}"[Linter::STRICT_LOCALS, 1] if tag.kind == :comment || tag.kind == :code
        end

        # `content_tag(:div)` and `tag.div` are as good as <div>.
        def built_element(node)
          if node.receiver.nil? && node.name == :content_tag
            name = node.arguments&.arguments&.first
            name.unescaped if name.is_a?(Prism::SymbolNode) || name.is_a?(Prism::StringNode)
          elsif (tag = node.receiver).is_a?(Prism::CallNode) && tag.receiver.nil? && tag.name == :tag
            node.name.name.tr('_', '-')
          end
        end
    end
  end
end
