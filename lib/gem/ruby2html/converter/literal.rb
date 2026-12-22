# frozen_string_literal: true

module Ruby2html
  class Converter
    # Ruby source for the values of a call, laid out for a given width.
    module Literal
      # Starts a line that must stay where it is: the middle of a multi-line
      # string. The Emitter removes it. Never in the text to convert: Source
      # rejects it, or `#\0{x}` would become an interpolation.
      VERBATIM = "\0"
      VERBATIM_LINES = /^\0+/
      INDENTED = /^(?=[^\n\0])/

      # What nobody would see in the code: control and format characters, and
      # spaces that aren't U+0020.
      INVISIBLE = /[\p{Cc}\p{Cf}\p{Co}\p{Zl}\p{Zp}]|[\p{Zs}&&[^ ]]/
      ESCAPES = { "\n" => '\n', "\t" => '\t', '"' => '\"', '\\' => '\\\\', '#' => '\#' }.freeze

      class << self
        def string(text)
          return "'#{text.gsub(/['\\]/) { |char| "\\#{char}" }}'" unless double_quotes?(text)

          "\"#{escape(text)}\""
        end

        # Text for a double-quoted string or a heredoc.
        def escape(text, quote: true)
          text.gsub(/#{quote ? '["\\\\]' : '\\\\'}|#(?=[{$@])|#{INVISIBLE}/) { |char| ESCAPES[char] || format(char.ord > 0xFFFF ? '\u{%X}' : '\u%04X', char.ord) }
        end

        # Strings side by side as one, so that a '#' and a '{x}' are escaped as
        # the interpolation they would make.
        def merge(parts)
          parts.chunk_while { |a, b| a.is_a?(String) && b.is_a?(String) }.map { |run| run.size > 1 ? run.join : run.first }
        end

        def symbol_key(name)
          name.match?(/\A[a-zA-Z_][a-zA-Z0-9_]*\z/) ? "#{name}:" : "#{string(name)}:"
        end

        def indent(code, levels)
          code.gsub(INDENTED, '  ' * levels)
        end

        private
          def double_quotes?(text)
            text.match?(INVISIBLE) || (text.include?("'") && !text.match?(/["\\]|#[{$@]/))
          end
      end

      # Ruby code as a value
      Value = Struct.new(:code) do
        def inline
          code
        end

        def wrapped(_width)
          code
        end
      end

      # A string of literal text (String) and interpolated code (Value).
      Text = Struct.new(:parts) do
        def inline
          quote(parts)
        end

        # One string literal per line, joined by backslashes.
        def wrapped(width)
          lines(width - 2).map { |line| quote(line) }.join(" \\\n")
        end

        private
          def quote(parts)
            return Literal.string(parts.join) if parts.none?(Value)

            "\"#{Literal.merge(parts).map { |part| part.is_a?(Value) ? "\#{#{part.code}}" : Literal.escape(part) }.join}\""
          end

          # Breaks after spaces, and after each newline.
          def lines(width)
            room = width - 4 # the quotes and the backslash
            words = parts.flat_map { |part| part.is_a?(Value) ? [part] : part.scan(/[^\s]*(?:\n| +|\s|\z)/).reject(&:empty?) }
            words.each_with_object([[]]) do |word, lines|
              last = lines.last.last
              breakable = last.is_a?(String) && last.match?(/\s\z/)
              full = breakable && quote([*lines.last, word]).size > room
              lines << [] if full || (last.is_a?(String) && last.end_with?("\n"))
              lines.last << word
            end
          end
      end

      # A keyword argument
      Pair = Struct.new(:key, :value) do
        def inline
          "#{key} #{value.inline}"
        end

        def wrapped(width)
          return "#{key} #{value.wrapped(width)}" if value.is_a?(Collection) || value.is_a?(Value) || inline.size <= width

          lines = value.wrapped(width)
          lines.include?("\n") ? "#{key}\n#{Literal.indent(lines, 1)}" : "#{key} #{lines}"
        end
      end

      # What a Hash and an Array have in common: +items+ between brackets
      Collection = Struct.new(:items) do
        def inline
          "#{brackets.first}#{padding}#{items.map(&:inline).join(', ')}#{padding}#{brackets.last}"
        end

        def wrapped(width)
          return inline if !inline.include?("\n") && inline.size + 12 <= width # 12: the key

          lines = items.map { |item| item.wrapped(width - 2) }.join(",\n")
          "#{brackets.first}\n#{Literal.indent(lines, 1)}\n#{brackets.last}"
        end
      end

      # A Hash of pairs
      class Group < Collection
        private
          def brackets = %w[{ }]
          def padding = ' '
      end

      # An Array
      class List < Collection
        private
          def brackets = %w[[ ]]
          def padding = nil
      end
    end
  end
end
