# frozen_string_literal: true

require_relative 'render'

module Ruby2html
  # Lightweight component without ViewComponent:
  #
  #   class CardComponent < Ruby2html::Component
  #     def initialize(title:) = @title = title
  #
  #     def view_template
  #       div class: 'card' do
  #         h2 @title
  #         content            # block given to render, if any
  #         link_to 'More', helpers.root_path
  #       end
  #     end
  #   end
  #
  #   render CardComponent.new(title: 'Hi')   # ERB, controllers, .html.rb
  #
  # Why it is fast: the tag methods are mixed straight into the component and
  # write into a buffer it is handed, so templates run with +self+ = the
  # component (own ivars, no copying, no instance_exec, no method_missing).
  # Nested in another Ruby2html component or .html.rb template it writes into
  # the parent's buffer directly; only the outermost render allocates one.
  #
  # Define +view_template+ (or +call+). +yield+ in it runs the block given to
  # render, like #content; what it yields is passed on. +template+ is accepted
  # when a subclass overrides it, but shadows the <template> tag for that
  # component.
  #
  # Rails is optional: a component that uses no Rails helper renders without a
  # view context, <tt>BadgeComponent.new('New').render_in</tt>. #helpers and what
  # needs it (link_to, content_for, partials, ...) raises there.
  class Component
    include Ruby2html::IMPLEMENTATION

    INITIAL_CAPACITY = 1000 # with Ruby's and malloc's own bytes still in glibc's fast size classes
    # One huge page must not make every later render of the class allocate as much.
    MAX_CAPACITY = 32 * 1024

    # What #capture returns without ActiveSupport::SafeBuffer: markup that
    # #plain and the tags don't escape again. Frozen, and a copy or an unfrozen
    # one (from Marshal) isn't safe: anything could be appended to it.
    class Markup < String
      def initialize(html)
        super
        @html_safe = true
        freeze
      end

      def initialize_copy(other)
        super
        @html_safe = false
      end

      def html_safe?
        frozen? && @html_safe
      end
    end
    private_constant :Markup

    # Rails helpers whose markup must land in the component's buffer. The
    # component itself is the RailsComponents "renderer" (it has #plain and
    # #current_output).
    Render::OUTPUT_HELPERS.each do |name|
      define_method(name) do |*args, **options, &block|
        RailsComponents::BaseComponent.new(self, helpers, name, *args, **options).render(&block)
      end
    end

    class << self
      # The method that renders the component, resolved once per class: the
      # template itself, unless the class has a #render? to ask first.
      def __r2h_entry
        @__r2h_entry ||= instance_method(:render?).owner == Component ? __r2h_template : :__r2h_render_if
      end

      def __r2h_template
        @__r2h_template ||=
          if method_defined?(:view_template) then :view_template
          elsif method_defined?(:call) then :call
          elsif instance_method(:template).owner != Ruby2html::IMPLEMENTATION then :template
          else raise NotImplementedError, "#{name} must define #view_template (or #call)"
          end
      end

      # Last output size, so the next top-level render pre-sizes its buffer.
      # A benign race between threads only affects the capacity hint.
      attr_writer :__r2h_capacity

      def __r2h_capacity
        @__r2h_capacity || INITIAL_CAPACITY
      end
    end

    # The buffer currently written to (the tag methods write here).
    attr_accessor :current_output

    # Rails' entry point: `render component` in views and controllers. Without a
    # view context it renders outside Rails, and returns a plain String when
    # ActiveSupport isn't loaded. Rails 8.2+ passes `locals:` (render_in without
    # options is deprecated there); a component takes its data through
    # #initialize, so options are accepted and ignored.
    def render_in(view_context = nil, **_options, &block)
      component_class = self.class
      buffer = String.new(capacity: capacity = component_class.__r2h_capacity, encoding: Encoding::UTF_8)
      if view_context && (bridge = RailsComponents::OutputBridge.claim_and_open(view_context, self, buffer))
        view_context = bridge.view unless view_context.equal?(bridge.view) || RailsComponents::OutputBridge.component?(view_context)
      end
      content = block && (view_context ? __r2h_captured_content(view_context, block, bridge&.output) : __r2h_block_content(block))
      render_into(bridge ? bridge.output : buffer, bridge ? bridge.view : view_context && RailsComponents::OutputBridge.helpers(view_context), content)
      html = defined?(ActiveSupport::SafeBuffer) ? ActiveSupport::SafeBuffer.new(buffer) : buffer
      html = bridge.nested_result || html if bridge
      size = html.bytesize
      component_class.__r2h_capacity = size.clamp(capacity, MAX_CAPACITY) if size > capacity && capacity < MAX_CAPACITY
      html
    ensure
      bridge&.close
    end

    # Writes the component into +buffer+ (a parent's output) and returns nil.
    # +content+ is a Proc, or another object with +call+, that emits the block
    # given to render: #content calls it, and it is the template's own block.
    # Re-entrant: state is restored.
    def render_into(buffer, view_context, content = nil)
      previous_output = @current_output
      previous_helpers = @__r2h_helpers
      previous_content = @__r2h_content
      @current_output = buffer
      @__r2h_helpers = view_context
      @__r2h_content = content
      content = __r2h_callable_content(content) if content && !(Proc === content)
      __send__(self.class.__r2h_entry, &content)
      nil
    ensure
      @current_output = previous_output
      @__r2h_helpers = previous_helpers
      @__r2h_content = previous_content
    end

    # Override to render nothing when it returns false. Asked on every render,
    # with #helpers available.
    def render?
      true
    end

    # The view context (Rails helpers, routes, request, ...).
    def helpers
      return @__r2h_helpers if @__r2h_helpers

      raise Ruby2html::Error, "#{self.class.name}#helpers is only available while rendering in a view"
    end

    # Emits the block given to render (see #render_in / #render).
    def content
      @__r2h_content&.call
      nil
    end

    # Renders another component into this buffer, or anything Rails can
    # render (partials, ViewComponents) via the view context. A block is
    # captured from this component's buffer (see TemplateHelpers#render).
    def render(*args, **options, &block)
      first = args.first
      if args.size == 1 && options.empty? && first.is_a?(Component)
        first.render_into(@current_output, @__r2h_helpers, block && first.__r2h_block_content(block, self))
      elsif block
        RailsComponents::TemplateHelpers.new(self, helpers).render(*args, **options, &block)
      else
        plain(helpers.render(*args, **options))
      end
      nil
    end

    # The block's markup, html_safe, instead of writing it to the page. A String
    # returned by a block that wrote nothing is escaped, as in Rails.
    ruby2_keywords def capture(*args, &block)
      return helpers.capture(*args, &block) if @__r2h_helpers || @current_output.nil?

      markup = RailsComponents::OutputCapture.cut(@current_output) { __r2h_emit(block, *args) }
      return if markup.empty?

      defined?(ActiveSupport::SafeBuffer) ? ActiveSupport::SafeBuffer.new(markup) : Markup.new(markup)
    end

    # Rails' content_for and provide, for the layout.
    def content_for(...)
      helpers.content_for(...)
    end

    def provide(...)
      helpers.provide(...)
    end

    # Rails' fragment caching. The key has the digest of the template being
    # rendered, not of this class: put a version in +name+ when that matters.
    # Without a view context there is no cache store, so the block just runs.
    def cache(name = {}, options = {}, &block)
      @__r2h_helpers ? @__r2h_helpers.cache(name, options, &block) : yield
      nil
    end

    def cache_if(condition, name = {}, options = {}, &block)
      condition ? cache(name, options, &block) : yield
      nil
    end

    def cache_unless(condition, name = {}, options = {}, &block)
      cache_if(!condition, name, options, &block)
    end

    # The #render_into content for a block written in Ruby2html code
    # (`render(card) { em 'x' }`): the code around it, +parent+, writes to the
    # same buffer as this component, so the block just runs. When the component
    # has set another #current_output, the markup moves there. The block gets what
    # the template yields, or else the component, as with ActionView's capture.
    def __r2h_block_content(block, parent = nil)
      lambda do |*args|
        args = [self] if args.empty?
        page = parent&.current_output
        next __r2h_emit(block, *args) if page.nil? || page.equal?(@current_output)

        value = nil
        markup = __r2h_write_to(page) { RailsComponents::OutputCapture.cut(page) { value = block.call(*args) } }
        next component(markup) unless markup.empty?

        plain(value) if value.is_a?(String)
      end.ruby2_keywords # for `yield item: 1`, without a Hash when there are none
    end

    private
      # The entry of a class that overrides #render?.
      def __r2h_render_if(&content)
        __send__(self.class.__r2h_template, &content) if render?
      end

      # The same for a block given to Rails' render: it may be ERB. +page+ is what
      # the code in the view writes to, nil when that isn't ruby2html's String.
      def __r2h_captured_content(view_context, block, page)
        lambda do |*args|
          args = [self] if args.empty?
          next plain(view_context.capture(*args, &block)) if page.nil? || page.equal?(@current_output)

          plain(__r2h_write_to(page) { view_context.capture(*args, &block) })
        end.ruby2_keywords
      end

      # The same for an object that only has to have +call+ (a BasicObject has nothing else).
      def __r2h_callable_content(callable)
        ->(*args, **options, &block) { callable.call(*args, **options, &block) }
      end

      # The block can call this component's tags, those of the code around and of
      # other templates. To keep their order all have to write to one String: the
      # page, where the markup is then cut off.
      def __r2h_write_to(page)
        own = @current_output
        @current_output = page
        yield
      ensure
        @current_output = own
      end

      # Runs a block of tags in place. A String it returns without writing
      # anything is its (escaped) content.
      ruby2_keywords def __r2h_emit(block, *args)
        size = @current_output.bytesize
        value = block.call(*args)
        plain(value) if value.is_a?(String) && @current_output.bytesize == size
      end
  end
end
