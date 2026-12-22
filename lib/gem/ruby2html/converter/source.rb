# frozen_string_literal: true

module Ruby2html
  class Converter
    # The text to convert as UTF-8 with \n line ends. Offsets are byte offsets
    # everywhere, as StringScanner and Prism count them.
    class Source
      BOM = "\uFEFF"

      attr_reader :text

      def initialize(text)
        text = text.encoding == Encoding::BINARY ? text.dup.force_encoding(Encoding::UTF_8) : text.encode(Encoding::UTF_8)
        raise Error.new('the file is not valid UTF-8', 1) unless text.valid_encoding?

        @text = text.delete_prefix(BOM).gsub(/\r\n?/, "\n")
        # Security: it is Literal::VERBATIM, which the Emitter takes out of the finished code.
        nul = @text.b.index("\0")
        raise error('the file has a NUL byte', nul) if nul
      end

      def slice(from, to)
        @text.byteslice(from, to - from)
      end

      def line(offset)
        line_starts.bsearch_index { |start| start > offset } || line_starts.size
      end

      # Bytes between the start of the line and +offset+.
      def byte_column(offset)
        offset - line_starts[line(offset) - 1]
      end

      def error(reason, offset)
        Error.new(reason, line(offset))
      end

      private
        def line_starts
          @line_starts ||= [0].tap do |starts|
            offset = 0
            @text.each_line { |line| starts << (offset += line.bytesize) if line.end_with?("\n") }
          end
        end
    end
  end
end
