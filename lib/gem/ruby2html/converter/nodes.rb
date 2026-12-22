# frozen_string_literal: true

module Ruby2html
  class Converter
    # What the Parser builds. The children of an element, the content of a
    # script or a comment, and an attribute value are lists of nodes.

    # Decoded text. +shown+ is what is left of it after Whitespace.
    Text = Struct.new(:value, :shown)
    # An ERB tag that is a statement, a value or a comment.
    Code = Struct.new(:tag)
    # A block of ERB tags. Each branch is [tag, nodes]; +closer+ is its <% end %>.
    # +raw+: the nodes are the text of a script or style.
    Control = Struct.new(:branches, :closer, :raw) do
      # Whether a render may pass an if or case without entering a branch.
      def skippable?
        branches.none? { |tag, _| tag.code.match?(/\A\s*(?:else|begin)\b/) }
      end
    end
    # Control flow in an attribute or a list of them, where the result is a
    # value: cases of [keyword or nil for else, condition, items]. +tags+: all
    # ERB tags of it.
    Choice = Struct.new(:cases, :offset, :tags)
    # Markup only known as text: doctypes of the past, <?xml ?>.
    Markup = Struct.new(:html)
    Doctype = Class.new
    Comment = Struct.new(:nodes)
    # +name+ is a list of nodes, +value+ too, or nil without a value.
    Attribute = Struct.new(:name, :value, :offset)

    # Attributes given as the keyword arguments of a tag.attributes call.
    # +names+: nil when the code doesn't show them.
    Spread = Struct.new(:code, :names, :tag)

    # A variable that has to exist before the block of the next element.
    Declaration = Struct.new(:name)

    # +notes+ are the statements and comments found among the attributes, +tags+
    # all ERB tags there. +end_implied+: its end tag was left out.
    Element = Struct.new(:name, :attributes, :children, :offset, :namespace, :self_closing, :notes, :tags, :end_implied) do
      def html?
        namespace == :html
      end

      def raw_text?
        html? && Parser::RAW_TEXT.include?(name)
      end

      # Elements that keep their whitespace
      def preformatted?
        html? ? %w[pre textarea listing].include?(name) || raw_text? : %w[style script].include?(name)
      end
    end
  end
end
