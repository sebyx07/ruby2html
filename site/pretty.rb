# frozen_string_literal: true

require 'strscan'

module Playground
  # Indents HTML so that a person can read it. For display only: the added line
  # breaks are whitespace the page didn't have, so the raw output is shown too.
  #
  # A block element gets its own line, and its content is indented when there is
  # another block element in it. Text and inline elements stay where they are.
  class Pretty
    INLINE = %w[
      a abbr b bdi bdo br button cite code data del dfn em i img input ins kbd label mark meter output progress q
      rp rt ruby s samp select slot small span strong sub sup textarea time u var wbr
    ].freeze
    VERBATIM = %w[pre script style textarea].freeze
    TAG = %r{<(?<close>/)?(?<name>[a-zA-Z][^\s/>]*)(?:[^>"']|"[^"]*"|'[^']*')*>}
    DEEPEST = 30 # levels of indentation: thousands of nested elements would need gigabytes of spaces
    OTHER = /<!--.*?-->|<![^>]*>|[^<]+|</m # comment, doctype, text, a stray <

    def self.format(html)
      new(html).format
    end

    def initialize(html)
      @scanner = StringScanner.new(html)
      @lines = []
      @line = +''
      @open = [] # [name, how many lines there were] of the open block elements
    end

    def format
      until @scanner.eos?
        if @scanner.scan(TAG)
          tag(@scanner.matched, @scanner[:name].downcase, @scanner[:close])
        else
          other(@scanner.scan(OTHER))
        end
      end
      flush
      @lines.join("\n")
    end

    private
      def tag(markup, name, close)
        if close
          close_tag(markup, name)
        elsif INLINE.include?(name)
          @line << markup << verbatim(name)
        else
          flush
          @line << markup << verbatim(name)
          @open << [name, @lines.size] unless Ruby2html::Render::VOID_ELEMENTS.include?(name) || markup.end_with?('/>')
          flush if @open.empty? || @open.last.first != name
        end
      end

      def close_tag(markup, name)
        return @line << markup unless @open.last&.first == name

        nested = @lines.size > @open.last.last
        flush if nested
        @open.pop
        @line << markup
        flush
      end

      # The content of a <pre> or a <script>, untouched, up to its end tag.
      def verbatim(name)
        VERBATIM.include?(name) ? @scanner.scan_until(%r{(?=</#{name}\b)}i).to_s : ''
      end

      def other(markup)
        return @line << markup if markup.start_with?('<!--') || markup == '<'

        if markup.start_with?('<')
          @line << markup
          flush
        else
          text = markup.gsub(/\s+/, ' ')
          @line << text unless @line.empty? && text == ' '
        end
      end

      # The line of an element's own start tag is one level above its content.
      def flush
        return if @line.empty?

        depth = @open.size
        depth -= 1 if @open.any? && @open.last.last == @lines.size
        @lines << (('  ' * [depth, DEEPEST].min) + @line.strip)
        @line = +''
      end
  end
end
