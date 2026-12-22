# frozen_string_literal: true

require 'strscan'

module Ruby2html
  class Converter
    # Finds the ERB tags of a template by the rules of Erubi in trim mode, the
    # engine Rails compiles ERB with.
    module Erb
      # kind::         :output (<%=), :raw (<%==), :code, :comment (<%#) or :literal (<%%)
      # from, to::     the bytes the tag takes out of the HTML around it: also the
      #                indentation and the newline that Erubi trims
      # code_from, code_to:: the Ruby in it
      Tag = Struct.new(:kind, :from, :to, :code_from, :code_to, :code, keyword_init: true) do
        def ruby?
          kind == :output || kind == :raw || kind == :code
        end

        def output?
          kind == :output || kind == :raw
        end
      end

      KINDS = { '=' => :output, '==' => :raw, '#' => :comment, '%' => :literal }.freeze
      REST_OF_TAG = /(={1,2}|-|\#|%|\|)?(.*?)([-=])?%>([ \t]*\n)?/m

      class << self
        def scan(source)
          scanner = StringScanner.new(source.text)
          tags = []
          line_start = true # is the text before the next tag at the start of a line?
          text_from = 0
          while scanner.skip_until(/<%/)
            open = scanner.pos - 2
            raise source.error('<% is never closed', open) unless scanner.scan(REST_OF_TAG)

            tags << tag(scanner, open, indentation(source.slice(text_from, open), line_start))
            line_start = !scanner[4].nil?
            text_from = scanner.pos
          end
          tags
        end

        private
          def tag(scanner, open, indent)
            kind = KINDS.fetch(scanner[1], :code)
            newline = scanner[4].to_s.bytesize
            code_from = open + 2 + scanner[1].to_s.bytesize
            trimmed =
              case kind
              when :output, :raw then scanner[3]
              when :code, :comment then indent && scanner[4]
              end
            Tag.new(
              kind:, code: scanner[2], code_from:, code_to: code_from + scanner[2].bytesize,
              from: trimmed && kind != :output && kind != :raw ? open - indent.bytesize : open,
              to: trimmed ? scanner.pos : scanner.pos - newline
            )
          end

          # The blanks between the start of the line and the tag, or nil when
          # something else is there.
          def indentation(text, line_start)
            last_line = text[/[^\n]*\z/]
            last_line if last_line.match?(/\A[ \t]*\z/) && (line_start || last_line.size < text.size)
          end
      end
    end
  end
end
