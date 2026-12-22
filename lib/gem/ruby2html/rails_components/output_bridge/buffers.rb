# frozen_string_literal: true

require_relative '../output_capture'

# Loaded by OutputBridge.install: needs ActionView::OutputBuffer.
module Ruby2html
  module RailsComponents
    module OutputBridge
      # The output buffer of a view that has ruby2html code around: of an ERB
      # template or ViewComponent rendered in it, and (TagBuffer) of that code.
      #
      # A block may be written in one template and run in another, so nothing says
      # whether it is ERB, tags or both. While #capture runs one, the buffer
      # therefore writes where the tags do: to the end of the one String that all
      # nested ruby2html code shares. The block's markup is cut off that end.
      class Buffer < ActionView::OutputBuffer
        # The Render or Component around.
        attr_reader :writer
        # Whether there is a form builder that has to ask #tags?.
        attr_reader :forms

        # +output+:: what the template itself writes to
        # +around+:: the Buffer of the code it is rendered in, or nil
        def initialize(output, around, writer = around.writer) # rubocop:disable Lint/MissingSuper -- it would allocate a String to replace
          @raw_buffer = output
          @writer = writer
          @forms = around&.forms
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
          Captured.new(OutputCapture.cut(@raw_buffer) { yield(*args) })
        ensure
          @raw_buffer, @tag_output, @code = raw_buffer, tag_output, code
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

        def initialize(view, context, writer, output)
          @view = view
          @displaced = view.output_buffer
          if (around = OutputBridge.around(@displaced))
            output = around.writer.current_output
            @mark = output.bytesize
          end
          super(output, around, writer)
          @output = @tag_output = output
          @code = true
          @writer_output = writer.current_output
          writer.current_output = output
          view.output_buffer = self
          # ViewComponent 4 keeps a reference to the buffer its view had; what it writes there belongs here too.
          @displaced_output = redirect(@displaced, output)
          displace_own_buffer(context) unless context.equal?(view)
        end

        # What the code wrote. +html+ is all there is in the writer's own String.
        def result(html)
          @mark ? ActiveSupport::SafeBuffer.new(OutputCapture.take(@output, @mark)) : html
        end

        def close
          OutputCapture.take(@output, @mark) if @mark # left there by an exception
          @writer.current_output = @writer_output
          redirect(@displaced, @displaced_output)
          @component.output_buffer = @component_buffer if @component
          @view.output_buffer = @displaced # last: now another thread may take the view
        end

        private
          # Points +buffer+ at another String, returning the one it had. Not a StreamingBuffer or nil.
          def redirect(buffer, output)
            return unless ActionView::OutputBuffer === buffer

            previous = buffer.raw_buffer
            buffer.instance_variable_set(:@raw_buffer, output)
            previous
          end

          # ViewComponent 3 has a buffer of its own.
          def displace_own_buffer(component)
            return unless component.respond_to?(:output_buffer=)

            @component = component
            @component_buffer = component.output_buffer
            component.output_buffer = self
          end
      end

      # The markup of a block. ActionView's capture asks for its #presence, and
      # prefers the block's return value to blank output. For tags that is nil, and
      # would drop a lone non-breaking space; and only emptiness can be told of
      # invalid UTF-8.
      class Captured < ActiveSupport::SafeBuffer
        def presence
          (html_safe? ? ActiveSupport::SafeBuffer.new(self) : self) unless empty? # gsub! makes it unsafe
        end
      end
    end
  end
end
