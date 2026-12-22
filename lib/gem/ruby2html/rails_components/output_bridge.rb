# frozen_string_literal: true

module Ruby2html
  module RailsComponents
    # Lets ActionView see what ruby2html tags write.
    #
    # Rails helpers that take a block (content_tag, link_to, content_for, ...)
    # and fragment caching ask the view's output buffer what the block wrote:
    # ActionView::OutputBuffer#capture. Tags append to their renderer's String
    # instead. So while a template, an +html+ block or a top-level
    # Ruby2html::Component renders in a view, the view's output buffer is a
    # TagBuffer (output_bridge/buffers.rb), which makes the two one.
    #
    # The state is the view's own @output_buffer, which Rails already saves and
    # restores around templates and swaps between the fibers of a streamed page;
    # nothing is kept per thread or fiber. What starts to render in a view while
    # another fiber or thread is at it gets a copy of the view (View#__r2h_copy).
    # A view without ruby2html runs ActionView's code, except for one check per
    # template (NestedTemplates).
    module OutputBridge
      CLAIM = Mutex.new
      private_constant :CLAIM

      # Prepended to ActionView::Base. A template rendered inside ruby2html code
      # gets a buffer that knows it: a block of tags passed to it is captured from
      # where it writes. Every template of an app comes through here, so the
      # keywords are named (a Hash for them would cost more than the check), and a
      # Rails with other ones is left alone (see .install).
      module NestedTemplates
        def _run(method, template, locals, buffer, add_to_stack: true, has_strict_locals: false, &block)
          around = @output_buffer
          if Buffer === around
            return __r2h_copy._run(method, template, locals, buffer, add_to_stack:, has_strict_locals:, &block) if around.elsewhere?

            buffer = Buffer.new(buffer.raw_buffer, around)
          end
          super(method, template, locals, buffer, add_to_stack:, has_strict_locals:, &block)
        end
      end

      # Included in ActionView::Base.
      module View
        def __r2h_view
          self
        end

        # <tt>ApplicationController.helpers</tt> is one view for every thread. It
        # has no controller, and no template can run in it.
        def __r2h_shared?
          @current_template.nil? && !@__r2h_own && controller.nil?
        end

        # For the gems that still use it: it swaps the buffer, which tags don't write to.
        # What the block writes to +buffer+ itself has to land between them.
        def with_output_buffer(buffer = nil, &block)
          return super unless (around = OutputBridge.around(@output_buffer))

          buffer ||= ActionView::OutputBuffer.new
          around.capture { ActionView::OutputBuffer === buffer ? around.lend(buffer, &block) : __r2h_fill(buffer, around, &block) }
          buffer
        end

        # A view whose buffer may be replaced: this one, or a copy if other threads or
        # fibers may be using it. The copy of a shared view has nothing that a render
        # changes, or one user's content shows up in the page of the next.
        def __r2h_own_view
          unless __r2h_shared?
            around = @output_buffer # read once: its thread may be putting the old one back
            return Buffer === around && around.elsewhere? ? __r2h_copy : self
          end

          copy = __r2h_copy
          copy.instance_eval do
            @view_flow = ActionView::OutputFlow.new # content_for
            @_cycles = {} # cycle
          end
          copy
        end

        # Runs the block with +string+ as the output buffer.
        def __r2h_fill(string, around, &block)
          @output_buffer = filling = StringBuffer.new(string, around, block)
          yield
        ensure
          filling&.flush
          @output_buffer = around
        end

        # Another view of the same request, to use at the same time.
        def __r2h_copy
          copy = clone
          copy.instance_eval do
            @__r2h_own = true
            @output_buffer = ActionView::OutputBuffer.new
            @tag_builder = nil # +tag+ memoizes a builder that captures on the original
          end
          copy
        end
      end

      # Included in ViewComponent::Base (3.x is an ActionView::Base as well).
      module ViewComponentView
        def __r2h_own_view
          self
        end

        # The ActionView::Base it renders in, nil when it isn't rendering.
        def __r2h_view
          __vc_original_view_context
        end
      end

      # Extends ViewComponent::Base.
      module ViewComponentClass
        # Whether the components have an output buffer of their own: all do in version 3,
        # only those that bring one in 4. Remembered per class, because Ruby searches
        # every ancestor for a method that isn't there.
        def __r2h_own_buffer?
          @__r2h_own_buffer = method_defined?(:output_buffer=) if @__r2h_own_buffer.nil?
          @__r2h_own_buffer
        end
      end

      # Prepended to ViewComponent::Base.
      module NestedComponents
        def render_in(view_context, **options, &block)
          OutputBridge.nest(self, view_context) { |context| super(context, **options, &block) }
        end
      end

      # The same for older versions, which take no options: Rails 8.2 looks at the arity.
      module NestedComponentsWithoutOptions
        def render_in(view_context, &block)
          OutputBridge.nest(self, view_context) { |context| super(context, &block) }
        end
      end

      # For the versions of ViewComponent that capture in the buffer their view
      # had when the render began. Later ones look again, as this does.
      module ViewComponentCapture
        def capture(...)
          return super(...) unless __vc_original_view_context

          begin
            previous = @output_buffer
            @output_buffer = output_buffer
            super(...)
          ensure
            @output_buffer = previous
          end
        end
      end

      # Classes, not the modules above: `Module === object` walks the ancestors, with
      # all of the app's helpers among them. Set by the load hooks in railtie.rb.
      @view_class = @component_class = Class.new

      class << self
        attr_writer :view_class, :component_class

        # Makes the view of +context+ and +writer+ (a Render or a Component) write to
        # one String: +output+, or the one of the ruby2html code around. Returns the
        # TagBuffer, which has the result and which the caller must #close; nil when
        # there is no Rails view, or a shared one (see .claim).
        def open(context, writer, output = writer.current_output)
          return if (view = view_of(context)).nil? || view.__r2h_shared?

          TagBuffer.new(view, context, writer, output)
        end

        # The same for the +renderer+ of a compiled template, which needs a String of
        # its own (of +capacity+ bytes) only without ruby2html code around.
        def open_template(context, renderer, capacity)
          view = view_of(context)
          return TagBuffer.new(view, context, renderer, nil, capacity) if view && !view.__r2h_shared?

          renderer.__r2h_write_to(String.new(capacity:, encoding: Encoding::UTF_8), 0)
          nil
        end

        # Opens the bridge in +context+, or in a copy of it (see View#__r2h_own_view),
        # before another thread takes the same view.
        def claim_and_open(context, writer, output)
          CLAIM.synchronize { open(own_view(context), writer, output) }
        end

        # The HTML of +renderer+, for which +bridge+ (or nil) was opened.
        def result(bridge, renderer)
          html = renderer.render
          bridge&.nested_result || html
        end

        # The same for a compiled template, which has run: its tags are written.
        def template_result(bridge, renderer)
          html = bridge&.nested_result
          return renderer.__r2h_written unless html

          renderer.__r2h_write_to(html, 0) # for who kept it: not what the page writes there next
          html
        end

        # Yields the context to render in, +context+ or a copy of it, for the block to
        # #open the bridge before another thread takes the same view.
        def claim(context)
          CLAIM.synchronize { yield own_view(context) }
        end

        # The context to render in instead of +context+: see View#__r2h_own_view.
        def own_view(context)
          @view_class === context ? context.__r2h_own_view : context
        end

        # Yields the context for a ViewComponent to render in: +context+, or a copy
        # if another fiber or thread is running ruby2html code in it.
        def nest(component, context)
          view = view_of(context)
          around = view&.output_buffer
          return yield(context) unless Buffer === around
          return yield(view.equal?(context) ? view.__r2h_copy : context) if around.elsewhere?
          return yield(context) unless ActionView::Base === component

          # 3.x renders into a buffer of its own: the view's says that the code that runs is the component's now.
          begin
            view.output_buffer = Buffer.new(around.raw_buffer, around)
            yield context
          ensure
            view.output_buffer = around
          end
        end

        # The ActionView::Base behind +context+ (a view, or a ViewComponent being rendered).
        def view_of(context)
          context.__r2h_view if @view_class === context || @component_class === context
        end

        def component?(context)
          @component_class === context
        end

        # What a Ruby2html::Component rendered in +context+ has as its helpers: in a
        # ViewComponent its view, since the component itself lacks the app's helpers.
        def helpers(context)
          view_of(context) || context
        end

        # +buffer+ if there is ruby2html code around the code that writes to it.
        def around(buffer)
          buffer if Buffer === buffer && !buffer.elsewhere?
        end

        # Prepares the view's buffer for #writer, before +render+ gives its code a
        # form builder. False when +render+ writes to a String of its own, as
        # `Render.new(view) { }` does without a bridge.
        def track_forms(context, render)
          buffer = around(view_of(context)&.output_buffer)
          return false unless buffer&.writer&.current_output.equal?(render.current_output)

          buffer.track_forms
        end

        # The renderer or component to append to for the code that the view of +context+
        # is running; nil when that is ERB. +default+ without ruby2html code around.
        def writer(context, default)
          buffer = around(view_of(context)&.output_buffer)
          return default unless buffer

          buffer.writer if buffer.tags?
        end

        # Whether +block+ was written in ruby2html code (a compiled template has the
        # renderer in a local, elsewhere +self+ is one) or in another template; nil
        # for other Ruby. A helper may have wrapped the block it was given in its
        # own, as ActionView's capture does.
        def tags?(block)
          seen = []
          while Proc === block && seen.none? { |wrapper| wrapper.equal?(block) } # a block may name itself
            binding = block.binding
            return true if IMPLEMENTATION === binding.receiver || binding.local_variable_defined?(:__r2h_renderer)
            return false if binding.local_variable_defined?(:local_assigns)

            seen << block
            block = binding.local_variable_defined?(:block) ? binding.local_variable_get(:block) : nil
          end
        rescue ArgumentError # a Method or Symbol has no binding
          nil
        end

        # Called when ActionView::Base has loaded.
        def install
          require_relative 'output_bridge/buffers'
          base = ActionView::Base
          base.include(View)
          ActionView::OutputBuffer.include(Redirect)
          known = NestedTemplates.instance_method(:_run).parameters == base.instance_method(:_run).parameters
          base.prepend(NestedTemplates) if known
        end

        def install_view_component(base)
          base.include(ViewComponentView)
          base.extend(ViewComponentClass)
          base.include(ViewComponentCapture) unless base.instance_method(:capture).owner == base
          # Not its arity: JRuby's UnboundMethod says 1 with options, too.
          options = base.instance_method(:render_in).parameters.any? { |type, _name| type == :keyrest }
          base.prepend(options ? NestedComponents : NestedComponentsWithoutOptions)
        end
      end
    end
  end
end
