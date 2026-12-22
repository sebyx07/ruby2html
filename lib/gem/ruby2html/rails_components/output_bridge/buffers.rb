# frozen_string_literal: true

require_relative '../output_capture'

# Loaded by OutputBridge.install: needs ActionView::OutputBuffer.
module Ruby2html
  module RailsComponents
    module OutputBridge
      # Included in ActionView::OutputBuffer.
      module Redirect
        # Writes to another String from now on; returns the one before.
        def __r2h_redirect(output)
          previous = @raw_buffer
          @raw_buffer = output
          previous
        end
      end

      # The output buffer of a view that has ruby2html code around: of an ERB
      # template or ViewComponent rendered in it, and (TagBuffer) of that code.
      #
      # A block may be written in one template and run in another, so nothing says
      # whether it is ERB, tags or both. While #capture runs one, the buffer
      # therefore writes where the tags do: to the end of the one String that all
      # nested ruby2html code shares. The block's markup is cut off that end.
      class Buffer < ActionView::OutputBuffer
        WHITESPACE = /\A[[:space:]]*\z/
        private_constant :WHITESPACE

        # The Render or Component around.
        attr_reader :writer
        # Whether there is a form builder that has to ask #tags?.
        attr_reader :forms

        # +output+:: what the template itself writes to
        # +around+:: the Buffer of the code it is rendered in, or nil
        def initialize(output, around) # rubocop:disable Lint/MissingSuper -- it would allocate a String to replace
          @raw_buffer = output
          @writer = around.writer
          @forms = around.forms
          @fiber = Fiber.current
        end

        # Whether another fiber or thread is at work with it.
        def elsewhere?
          !@fiber.equal?(Fiber.current)
        end

        def capture(*args, &block)
          raw_buffer, tag_output, code = @raw_buffer, @tag_output, @code
          @code = [block, tag_output.equal?(raw_buffer) && code] if @forms # a Proc to allocate
          @tag_output = @raw_buffer = @writer.current_output # maybe swapped since the render began
          value = nil
          markup = OutputCapture.cut(@raw_buffer) { value = yield(*args) }
          return Captured.new(markup) if markup.empty? || !whitespace?(markup)

          # Not for a String the block returns, and in ERB for nothing at all, as in ActionView.
          kept = !(String === value && !whitespace?(value)) && OutputBridge.tags?(block)
          (kept ? Captured : ActiveSupport::SafeBuffer).new(markup)
        ensure
          @raw_buffer, @tag_output, @code = raw_buffer, tag_output, code
        end

        # Runs the block while +buffer+ writes where this one does, and gives it what
        # was written, also when the block raises: Rails would have written it by then.
        def lend(buffer)
          page = @raw_buffer
          mark = page.bytesize
          own = buffer.__r2h_redirect(page)
          yield
        ensure
          buffer.__r2h_redirect(own)
          buffer.safe_concat(OutputCapture.take(page, mark))
        end

        # A form builder is there from now on; the code that gets the first one writes tags.
        def track_forms
          @forms ||= @code = true
        end

        # Whether the code that is running writes tags. No: ERB, which prints what a helper returns.
        # ViewComponent 4 swaps @raw_buffer while a component renders.
        def tags?
          return false unless @tag_output.equal?(@raw_buffer) # nil outside of a capture

          @code = tag_code?(@code)
        end

        private
          # As ActiveSupport's blank?, which raises for invalid UTF-8.
          def whitespace?(text)
            first = text.getbyte(0)
            return false if first && first > 32 && first < 128 # nearly always

            text.valid_encoding? && WHITESPACE.match?(text)
          end

          # +code+: the answer, or [the block captured, the same for the code that captured it].
          def tag_code?(code)
            return code unless Array === code

            block, around = code
            answer = OutputBridge.tags?(block)
            answer.nil? ? tag_code?(around) : answer
          end
      end

      # A view's output buffer while ruby2html code runs in it. It writes into the
      # ruby2html String, so +concat+ and fragments read from the cache land
      # between the tags.
      class TagBuffer < Buffer
        # The String the code has to write to: the one of the ruby2html code
        # around, or +output+ when there is none.
        attr_reader :output
        attr_reader :view

        # Sets every instance variable itself, always the same ones in the same order.
        # Through Buffer#initialize, which also runs for a Buffer, the interpreter would
        # miss its inline cache on each of them: this runs for every template.
        #
        # +capacity+ is only given for a compiled template, whose +writer+ has no
        # String yet: the size of the one it gets when there is no code around.
        def initialize(view, context, writer, output, capacity = nil) # rubocop:disable Lint/MissingSuper -- see above
          displaced = view.output_buffer
          around = displaced if Buffer === displaced && !displaced.elsewhere?
          if around
            output = around.writer.current_output
          else
            output ||= String.new(capacity:, encoding: Encoding::UTF_8)
          end
          @view = view
          @displaced = displaced
          @mark = around ? output.bytesize : nil
          @raw_buffer = @output = @tag_output = output
          @writer = writer
          @forms = around ? around.forms : nil
          @fiber = Fiber.current
          @code = true
          @template = !capacity.nil?
          if capacity
            @writer_output = +'' # a block kept from a template that is done writes to nowhere
            writer.__r2h_write_to(output, @mark || 0)
          else
            @writer_output = writer.current_output
            writer.current_output = output
          end
          view.output_buffer = self
          # ViewComponent 4 keeps a reference to the buffer its view had; what it writes there belongs here too.
          # A StreamingBuffer or nil has no String to replace.
          @displaced_output = displaced.__r2h_redirect(output) if ActionView::OutputBuffer === displaced
          @component = nil
          displace_own_buffer(context) if !context.equal?(view) && context.class.__r2h_own_buffer?
        end

        # What the code wrote to the String around; nil when it wrote to its own.
        def nested_result
          return unless (mark = @mark)

          @mark = nil
          ActiveSupport::SafeBuffer.new(OutputCapture.take(@output, mark))
        end

        def close
          discard if @mark # nobody took the result: an exception
          @writer.current_output = @writer_output
          @displaced.__r2h_redirect(@displaced_output) if ActionView::OutputBuffer === @displaced
          @component.output_buffer = @component_buffer if @component
          @view.output_buffer = @displaced # last: now another thread may take the view
        end

        private
          def discard
            OutputCapture.take(@output, @mark) if @output.bytesize > @mark
            @writer.__r2h_write_to(@writer_output, 0) if @template # for who kept it: not the page around
          end

          def displace_own_buffer(component)
            @component = component
            @component_buffer = component.output_buffer
            component.output_buffer = self
          end
      end

      # Stands in for a String given to +with_output_buffer+, which can't be made to
      # write elsewhere. +concat+ goes straight to it, as in Rails, after the tags
      # written before. The String gets those no sooner, so what the block itself
      # appends to it between two tags ends up in front of them.
      class StringBuffer < Buffer
        def initialize(string, around, block)
          @code = [block, around.tags?] if around.forms
          super(string, around)
          @string = @tag_output = string
          @page = around.raw_buffer
          @mark = @page.bytesize
        end

        def <<(value)
          return super unless @raw_buffer.equal?(@string) # in a capture

          flush
          @string << value.to_s
          self
        end
        alias concat <<
        alias append= <<

        def safe_concat(value)
          @raw_buffer.equal?(@string) ? self << value.to_s.html_safe : super
        end
        alias safe_append= safe_concat

        def flush
          tags = OutputCapture.take(@page, @mark)
          @string << tags.html_safe unless tags.empty?
        end
      end

      # The markup of a block. ActionView's capture asks for its #presence, and
      # takes the block's return value in place of blank output. For tags that is
      # nil, and would drop a lone non-breaking space; and only emptiness can be
      # told of invalid UTF-8.
      class Captured < ActiveSupport::SafeBuffer
        def presence
          (html_safe? ? ActiveSupport::SafeBuffer.new(self) : self) unless empty? # gsub! makes it unsafe
        end
      end
    end
  end
end
