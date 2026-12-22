# frozen_string_literal: true

require 'set'

module Ruby2html
  # Turns HTML and ERB into ruby2html code:
  #
  #   Ruby2html::Converter.convert('<h1 class="big"><%= t(".x") %></h1>')
  #   # => "h1 t('.x'), class: 'big'\n"
  #
  # The code writes what the source wrote; where that can't be promised
  # (markup that opens in one branch and closes in another, ERB inside a tag
  # name, ...) it raises Converter::Error with the line instead of guessing.
  #
  # What may differ from the ERB page:
  # * Whitespace (see Whitespace): a run of it is one space, and none at all
  #   where a browser shows nothing for it, next to block-level markup.
  #   pre, textarea, script and style keep theirs.
  # * A lone <%= x %> attribute value becomes `name: x`, so ruby2html's
  #   attribute rules apply: nil and false leave the attribute out, true
  #   writes a boolean attribute, an Array joins as tokens. (Code that is
  #   plainly true or false, like `x?`, becomes `x?.to_s`.) html_safe text is
  #   escaped again; h, truncate and class_names are taken care of.
  # * Optional end tags are written out (see EndTags for when one is needed in
  #   the source), void tags end in " />".
  #
  # How values are written: `'aria-label': 'x'` and `data-user-id="1"` become
  # nested hashes (`aria: { label: 'x' }, data: { user_id: 1 }`), whole numbers
  # become Integers, anything else is a String.
  #
  # ERB needs Prism (bundled with Ruby 3.3 and newer, else the prism gem) to
  # tell a block from an expression. Plain HTML does not.
  class Converter
    autoload :Attributes, File.expand_path('converter/attributes', __dir__)
    autoload :Command, File.expand_path('converter/command', __dir__)
    autoload :Emitter, File.expand_path('converter/emitter', __dir__)
    autoload :EndTags, File.expand_path('converter/end_tags', __dir__)
    autoload :Entities, File.expand_path('converter/entities', __dir__)
    autoload :Erb, File.expand_path('converter/erb', __dir__)
    autoload :Literal, File.expand_path('converter/literal', __dir__)
    autoload :Parser, File.expand_path('converter/parser', __dir__)
    autoload :RubyCode, File.expand_path('converter/ruby_code', __dir__)
    autoload :Scopes, File.expand_path('converter/scopes', __dir__)
    autoload :Source, File.expand_path('converter/source', __dir__)
    autoload :TargetFile, File.expand_path('converter/target_file', __dir__)
    autoload :Whitespace, File.expand_path('converter/whitespace', __dir__)

    # The source can't be converted faithfully. The message starts with the line.
    class Error < Ruby2html::Error
      attr_reader :line, :reason

      def initialize(reason, line)
        @reason = reason
        @line = line
        super("line #{line}: #{reason}")
      end
    end

    # +erb+:: false reads <% as text, for files no ERB engine ever sees.
    # +partial+:: whether a bare name in the ERB that is also a tag (title,
    #   label, header, ...) is a local passed to the template. If not, or if the
    #   template declares its locals, it is a method and becomes `self.title`.
    def self.convert(source, erb: true, partial: true)
      new(source, erb:, partial:).convert
    end

    # Notes about the conversion the reader should check, each "line N: ...".
    attr_reader :warnings

    def initialize(source, erb: true, partial: true)
      @source = Source.new(source)
      @erb = erb
      @partial = partial
      @warnings = []
    end

    def convert
      tags = @erb ? Erb.scan(@source) : []
      code = RubyCode.new(@source, tags, @warnings, partial: @partial)
      nodes = Parser.new(@source, tags, code, @warnings).parse
      EndTags.new(@source, code).check(nodes)
      Whitespace.new(code).apply(nodes)
      Scopes.new(@source, code).apply(nodes)
      Emitter.new(@source, code).emit(nodes)
    rescue SystemStackError
      raise Error.new('the markup is nested too deeply', 1)
    end
  end
end
