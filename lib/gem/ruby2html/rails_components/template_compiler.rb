# frozen_string_literal: true

require 'set'

module Ruby2html
  module RailsComponents
    # Compile-time rewrite of a .html.rb template.
    #
    # Instead of instance_exec'ing the template on a Render (which forces the
    # renderer to copy every view instance variable on each render and to
    # route every helper call through method_missing), the template runs
    # directly in the view/component. Prism finds the receiverless calls that
    # belong to Ruby2html and gives them an explicit receiver:
    #
    #   h2 @title               =>  __r2h_renderer.h2 @title
    #   link_to 'Home', '/'     =>  __r2h_helpers.link_to 'Home', '/'
    #   render partial: 'nav'   =>  __r2h_helpers.render partial: 'nav'
    #
    # The literal parts of a tag call are rendered here, once (TagFolder), and
    # the call passes on only what is dynamic:
    #
    #   h2 'Tom & Jerry'        =>  __r2h_renderer.__r2h_html("<h2>Tom &amp; Jerry</h2>")
    #   div class: 'x' do       =>  __r2h_renderer.__r2h_tag("</div>", nil, "<div class=\"x\">") do
    #   a 'Home', href: url     =>  __r2h_renderer.__r2h_tag(nil, nil, "<a href=\"", :href, (url), "\">Home</a>")
    #
    # Every line keeps its number and every value its place in the evaluation order.
    class TemplateCompiler
      RENDERER = '__r2h_renderer'
      HELPERS = '__r2h_helpers'
      RENDERER_PREFIX = "#{RENDERER}."
      HELPERS_PREFIX = "#{HELPERS}."

      METHOD_EPILOGUE = "\nend"
      # The names ActionView sets as local variables (Template#locals_code).
      LOCAL_NAME = /\A(?![A-Z0-9])(?:[[:alnum:]_]|[^\0-\177])+\z/

      Result = Struct.new(:source, :uses_helpers)

      # Not memoized: Ruby2html.register_output_helper adds to them.
      def self.helper_methods
        TemplateHelpers.public_instance_methods(false).to_set
      end

      class << self
        # Prism is only loaded when the first template is compiled. Without it
        # (Ruby < 3.3 and no prism gem) TemplateHandler falls back to the
        # closure strategy (template block instance_exec'd on the renderer).
        def available?
          return @available if defined?(@available)

          @available = begin
            require 'prism'
            require_relative 'template_collector'
            require_relative 'tag_folder'
            require_relative 'source_stamp'
            true
          rescue LoadError
            false
          end
        end

        # Returns a Result, or nil when the source can't be parsed (the caller
        # then compiles it unchanged so Ruby reports the syntax error).
        # +locals+: the template's local names (partial locals, `locals:`).
        # Prism must know them, or `h2 title` would parse `title` as a call
        # and be rewritten into a <title> tag.
        # +optimize+: false only adds the receivers (specs and benchmarks
        # compare the two).
        # +source_path+: what the tags name as their source (SourceLocations).
        def compile(source, locals = [], optimize: true, source_path: nil)
          return unless available?

          prologue = method_prologue(locals)
          code, parsed = parse_method(prologue, source)
          return unless parsed.success?
          # A stray `end` closed the method, and a block left open took ours: with one
          # more, Ruby reports the syntax error that it is, and no blank page is rendered.
          return Result.new("#{source}\nend", false) if parsed.value.statements.body.size > 1

          # Folded markup is UTF-8, as the page is.
          optimize &&= source.encoding == Encoding::UTF_8 || source.ascii_only?
          stamp = SourceStamp.new(source_path) if source_path
          collector = Collector.new(renderer_methods, code, folder: optimize ? TagFolder.new(renderer_methods, stamp) : nil, stamp:)
          parsed.value.statements.body.first.body&.accept(collector)
          compiled = apply(code, collector.edits.concat(leading_embdoc(prologue, parsed)))
          Result.new(compiled.byteslice(prologue.bytesize...-METHOD_EPILOGUE.bytesize), collector.uses_helpers)
        end

        # Local names declared by a parameter list such as a strict-locals
        # signature (`title:, label: 'x', **rest`); [] without Prism or when
        # it doesn't parse (ActionView then reports the bad signature).
        def parameter_names(signature)
          return [] unless available?

          parsed = Prism.parse("def __r2h_locals(#{signature}); end")
          return [] unless parsed.success?

          parsed.value.statements.body.first.locals
        end

        # Rails' error page highlights the failing part of a line. It finds it
        # in the compiled source (+spot+, from ErrorHighlight), whose lines are
        # the template's after +header+ others; this is the spot in +source+.
        # A value stands in the compiled line as it did in the template's, with
        # other text around it, so the longest text that ends with the
        # highlighted part and is in both lines tells where it was.
        def translate_spot(spot, source, header)
          lines = source.lines
          first, last = spot.values_at(:first_lineno, :last_lineno).map { |number| number - header }
          line = lines[first - 1].to_s.b
          compiled = spot[:script_lines][spot[:first_lineno] - 1].b.byteslice(0, spot[:last_column])
          start = (0..spot[:first_column]).find { |offset| line.include?(compiled.byteslice(offset..)) }
          stop = line.index(compiled.byteslice(start..)) + compiled.bytesize - start if start && first == last
          spot.merge(first_lineno: first, last_lineno: last, script_lines: lines, snippet: lines[first - 1],
                     first_column: stop ? stop - (spot[:last_column] - spot[:first_column]) : 0, last_column: stop || 0)
        end

        # Ruby2html methods a template may call without a receiver: every
        # tag method plus Render::DSL_METHODS. Resolved lazily (and memoized) so
        # it reflects Render after it has been fully loaded.
        def renderer_methods
          @renderer_methods ||= begin
            tags = Ruby2html::Render::TAG_METHODS.keys
            (tags + Ruby2html::Render::DSL_METHODS).select { |name| Ruby2html::Render.public_method_defined?(name) }.to_set.freeze
          end
        end

        private
          # ActionView evaluates a template as the body of a method, so it is
          # parsed as one: `yield` (every layout) is invalid anywhere else,
          # and a top-level `next`, valid in the closure strategy only, has to
          # fail. The locals are keyword parameters because those may have any
          # name a local may, reserved words included.
          def method_prologue(locals)
            names = locals.map(&:to_sym).uniq.grep(LOCAL_NAME)
            "def __r2h_template(#{names.map { |name| "#{name}:" }.join(', ')})\n".b
          end

          # [code, parse result]. The source ends before its __END__, if any:
          # nothing after that line is Ruby, the method's own `end` included.
          def parse_method(prologue, source)
            code = (prologue + source.b + METHOD_EPILOGUE).force_encoding(source.encoding)
            parsed = Prism.parse(code)
            return [code, parsed] unless parsed.data_loc

            parse_method(prologue, source.byteslice(0, parsed.data_loc.start_offset - prologue.bytesize))
          end

          # The edit that leaves only the newlines of a =begin comment on the
          # template's first line. TemplateHandler puts its prologue on that
          # line, and =begin means nothing in the middle of one.
          def leading_embdoc(prologue, parsed)
            comment = parsed.comments.first
            return [] unless comment.is_a?(Prism::EmbDocComment) && comment.location.start_offset == prologue.bytesize

            [[comment.location.start_offset, comment.location.end_offset, "\n" * comment.location.slice.count("\n")]]
          end

          # Edits are [start, stop, text] replacements in bytes, as Prism's
          # offsets are. Those at the same offset apply in the order they were made.
          def apply(source, edits)
            return source if edits.empty?

            bytes = source.b
            out = String.new(capacity: bytes.bytesize + (edits.size * 16), encoding: Encoding::BINARY)
            cursor = 0
            edits.sort_by.with_index { |(start, _), index| [start, index] }.each do |start, stop, text|
              out << bytes.byteslice(cursor, start - cursor) << text.b
              cursor = stop
            end
            out << bytes.byteslice(cursor, bytes.bytesize - cursor)
            out.force_encoding(source.encoding)
          end
      end
    end
  end
end
