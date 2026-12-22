# frozen_string_literal: true

module Ruby2html
  module RailsComponents
    # Takes back what a block wrote to a ruby2html buffer.
    #
    # Components and blocks nested in one render all append to the same String,
    # through different writers. Cutting the markup off its end catches every
    # writer; swapping one writer's buffer would miss the others.
    #
    # Mixed into the wrappers that hand a ruby2html block to a Rails helper
    # (OutputBridge does it for the view's own captures). Including classes
    # must set +@render+.
    module OutputCapture
      class << self
        # Runs the block and returns the String it appended to +output+, which is
        # left as it was, also when the block raises or throws.
        def cut(output)
          mark = output.bytesize
          yield
          written = take(output, mark)
        ensure
          take(output, mark) unless written
        end

        # Removes and returns what +output+ has after its first +mark+ bytes.
        # slice! on bytes copies that only. byteslice would turn +output+ into a
        # shared string, and the next append would copy all of it.
        def take(output, mark)
          size = output.bytesize - mark
          return '' unless size.positive?

          encoding = output.encoding
          output.force_encoding(Encoding::BINARY)
          output.slice!(mark, size).force_encoding(encoding)
        ensure
          output.force_encoding(encoding) if encoding
        end
      end

      private
        # Wraps +block+ in a proc for a Rails helper: it returns the block's
        # markup as html_safe instead of leaving it in the page. +block_arg+ lets
        # subclasses swap yielded objects (e.g. wrap a FormBuilder) before the
        # user sees them.
        def capturing(block)
          return unless block

          proc { |*yielded| capture_output(*yielded.map! { |arg| block_arg(arg) }, &block) }.ruby2_keywords
        end

        # Same rule as ActionView's capture: markup wins, otherwise the block's
        # return value is used (Rails escapes it if unsafe).
        ruby2_keywords def capture_output(*args)
          value = nil
          written = OutputCapture.cut(@render.current_output) { value = yield(*args) }
          written.empty? ? value : written.html_safe
        end

        def block_arg(arg)
          arg
        end
    end
  end
end
