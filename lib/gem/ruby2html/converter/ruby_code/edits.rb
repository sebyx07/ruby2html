# frozen_string_literal: true

module Ruby2html
  class Converter
    class RubyCode
      # Replacements in the source, by byte offset.
      class Edits
        def initialize(source, edits = [])
          @source = source
          @edits = edits
        end

        def replace(from, to, text)
          @edits << [from, to, text]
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
          inside = @edits.select { |start, finish, _| start >= from && finish <= to }.uniq
          inside.sort_by.with_index { |(start, _, _), index| [start, index] }.each do |start, finish, text|
            result << @source.slice(cursor, start) << text
            cursor = finish
          end
          result << @source.slice(cursor, to)
        end
      end
    end
  end
end
