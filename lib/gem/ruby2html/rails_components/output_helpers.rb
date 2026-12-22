# frozen_string_literal: true

require_relative 'template_helpers'

module Ruby2html
  module RailsComponents
    # The Rails helpers that write their result into the page themselves when
    # called without a receiver: link_to and friends, plus the registered ones.
    module OutputHelpers
      NAME = /\A[a-z_][a-zA-Z0-9_]*\z/
      # They write already, and return the whole output buffer.
      BUFFER_WRITERS = %i[concat safe_concat].freeze

      @names = Render::OUTPUT_HELPERS

      class << self
        # See Ruby2html.register_output_helper.
        def register(*names)
          added = names.map { |name| validate(name) } - @names
          added.each { |name| define(name) }
          @names |= added
          nil
        end

        private
          def validate(name)
            valid = (name.is_a?(Symbol) || name.is_a?(String)) && NAME.match?(name)
            raise ArgumentError, "not the name of a helper: #{name.inspect}" unless valid

            helper = name.to_sym
            raise ArgumentError, "ruby2html already defines #{name.inspect}, so it can't be an output helper" if taken?(helper)

            helper
          end

          # A tag, part of the DSL, or a method the classes extended below need.
          def taken?(name)
            return false if @names.include?(name)

            BUFFER_WRITERS.include?(name) ||
              [Render, Component, TemplateHelpers].any? { |klass| klass.method_defined?(name) || klass.private_method_defined?(name) }
          end

          def define(name)
            TemplateHelpers.define_method(name) do |*args, **options, &block|
              BaseComponent.new(@render, @context, name, *args, **options).render(&block)
            end
            Component.define_method(name) do |*args, **options, &block|
              BaseComponent.new(self, helpers, name, *args, **options).render(&block)
            end
            # html blocks and the closure fallback run on the renderer.
            Render.define_method(name) do |*args, **options, &block|
              BaseComponent.new(self, @context, name, *args, **options).render(&block)
            end
            Render.send(:private, name) # like link_to there: not claimed by ComponentHelper
          end
      end
    end
  end
end
