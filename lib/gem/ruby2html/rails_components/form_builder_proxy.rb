# frozen_string_literal: true

require_relative 'output_bridge'

module Ruby2html
  module RailsComponents
    # Forwards every call to the wrapped ActionView FormBuilder and appends
    # markup results (html_safe strings) to the output, so
    # <tt>f.text_field :name</tt> is all a template writes; it returns nil, so
    # that a block's return value can't re-emit them. Anything else (f.object,
    # f.field_id, ...) is returned unchanged. Builder methods that clash with
    # private Kernel methods (select, format, ...) still reach method_missing.
    #
    # The builder may be passed on to a partial (<tt>render 'fields', f: f</tt>):
    # an .html.rb partial gets the markup in its own output, an ERB one as the
    # return value that <tt><%= f.text_field :name %></tt> prints.
    class FormBuilderProxy
      include OutputCapture

      # +arg+ is anything a helper yields to its block.
      def self.wrap(render, context, arg)
        return arg unless defined?(ActionView::Helpers::FormBuilder) && arg.is_a?(ActionView::Helpers::FormBuilder)

        new(render, context, arg)
      end

      def initialize(render, context, builder)
        @render = render
        @context = context if OutputBridge.track_forms(context, render)
        @builder = builder
      end

      # The underlying ActionView builder.
      def __builder__
        @builder
      end

      def method_missing(name, ...)
        return super unless @builder.respond_to?(name)

        forward(name, ...)
      end

      def respond_to_missing?(name, include_private = false)
        @builder.respond_to?(name, include_private)
      end

      private
        def forward(name, *args, **options, &block)
          result = @builder.public_send(name, *args, **options, &capturing(block))
          return result unless result.is_a?(String) && result.html_safe?

          writer = OutputBridge.writer(@context, @render)
          return result unless writer

          writer.plain(result)
          nil
        end

        # Nested builders (fields_for / fields) are wrapped as well.
        def block_arg(arg)
          FormBuilderProxy.wrap(@render, @context, arg)
        end
    end
  end
end
