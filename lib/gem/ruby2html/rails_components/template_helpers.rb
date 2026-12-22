# frozen_string_literal: true

require_relative 'output_capture'
require_relative 'output_bridge'
require_relative 'base_component'

module Ruby2html
  module RailsComponents
    # Receiver for the calls of a compiled .html.rb template (see
    # TemplateCompiler) whose markup must land in the Ruby2html buffer. Other
    # helpers (capture, content_for, cache, concat, ...) are called on the view
    # itself; OutputBridge makes them see the template's tags.
    class TemplateHelpers
      include OutputCapture

      def initialize(render, context)
        @render = render
        @context = context
      end

      Render::OUTPUT_HELPERS.each do |name|
        define_method(name) do |*args, **options, &block|
          BaseComponent.new(@render, @context, name, *args, **options).render(&block)
        end
      end

      # Ruby2html::Component instances write straight into the template's
      # buffer; anything else (partials, ViewComponents, ...) goes through the
      # view's render and is appended. A block is captured from the Ruby2html
      # buffer so its tags end up inside the rendered output.
      def render(*args, **options, &block)
        first = args.first
        if args.size == 1 && options.empty? && first.is_a?(Ruby2html::Component)
          first.render_into(@render.current_output, OutputBridge.helpers(@context), block && first.__r2h_block_content(block, @render))
        else
          raise Error, 'render needs a view for anything but a Ruby2html::Component: Ruby2html::Render.new(view) { ... }' unless @context

          @render.plain(@context.render(*args, **options, &capturing(block)))
        end
        nil
      end

      # Kept for templates written against the old instance_exec evaluation,
      # where Render's private escape_html was callable. Returns a plain String.
      def escape_html(text)
        ERB::Util.unwrapped_html_escape(text.to_s)
      end
    end
  end
end
