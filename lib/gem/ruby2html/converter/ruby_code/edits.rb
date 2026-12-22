# frozen_string_literal: true

module Ruby2html
  class Converter
    class RubyCode
      # Replacements in the source, by byte offset.
      class Edits
        # +opened+: for the closing part of a pair, where the opening one is.
        Edit = Struct.new(:from, :to, :text, :opened) do
          # At one place pairs are closed first, the innermost of them before
          # the others.
          def order
            [from, opened ? 0 : 1, -opened.to_i]
          end
        end

        def initialize(source, edits = [])
          @source = source
          @edits = edits
        end

        def replace(from, to, text)
          @edits << Edit.new(from, to, text)
        end

        def close(at, text, opened)
          @edits << Edit.new(at, at, text, opened)
          self
        end

        def wrap(from, to, before, after)
          insert(from, before)
          close(to, after, from)
        end

        def insert(at, text)
          replace(at, at, text)
        end

        def +(other)
          Edits.new(@source, @edits + other.to_a)
        end

        def to_a
          @edits
        end

        # The source between two offsets with the edits that fall into it.
        # Edits at the same offset apply in the order they were made, equal
        # ones (from two statements that share a tag) once.
        def slice(from, to)
          cursor = from
          result = +''
          inside = @edits.select { |edit| edit.from >= from && edit.to <= to }.uniq
          inside.sort_by.with_index { |edit, index| [*edit.order, index] }.each do |edit|
            result << @source.slice(cursor, edit.from) << edit.text
            cursor = edit.to
          end
          result << @source.slice(cursor, to)
        end
      end
    end
  end
end
