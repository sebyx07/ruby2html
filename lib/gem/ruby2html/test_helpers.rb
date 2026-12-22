# frozen_string_literal: true

module Ruby2html
  # Renders tags and components in tests, with RSpec, Minitest or anything else:
  #
  #   include Ruby2html::TestHelpers
  #
  #   html = render_component(CardComponent.new(title: 'Hi')) { p 'Body' }
  #   render_html { link_to user.name, user_path(user) }
  #
  #   page      # the last render as a Capybara node: page.assert_selector 'h2', text: 'Hi'
  #   rendered  # the last render as a Nokogiri fragment: rendered.at_css('h2').text
  #
  # In a Rails app both render with the view context of ApplicationController and a test request.
  module TestHelpers
    # Runs a block as Render.new { } does, and besides the view's helpers the block reaches the
    # test's own public methods (RSpec's `let`) and instance variables. A component rendered in the
    # block gets the plain view: what works in a test only by accident would fail in the app.
    class BlockRenderer < Render
      def initialize(view, test, &block)
        super(view, &block)
        @__test = test
        copy_instance_variables(test)
        @__vars_copied = false # the view's are still to come
      end

      private
        def method_missing(name, ...)
          return super if @context.respond_to?(name) || !@__test.respond_to?(name)

          @__test.public_send(name, ...)
        end

        def respond_to_missing?(name, include_private = false)
          super || @__test.respond_to?(name)
        end
    end
    private_constant :BlockRenderer

    # The HTML of a block of ruby2html code.
    def render_html(&block)
      renderer = BlockRenderer.new(view_context, self, &block)
      bridge = RailsComponents::OutputBridge.open(view_context, renderer) # as RailsHelper#html
      @__r2h_html = RailsComponents::OutputBridge.result(bridge, renderer)
    ensure
      bridge&.close
    end

    # The HTML of a component. A block is ruby2html code too: the component's content.
    def render_component(component, &block)
      return @__r2h_html = component.render_in(view_context) unless block

      render_html { render(component) { |*yielded| instance_exec(*yielded, &block) } }
    end

    # The view behind both, one per test, so a test can prepare it (`view_context.request`,
    # `view_context.params`) or stub its helpers. nil without Rails; override it to use your own.
    # A view test (ActionView::TestCase, RSpec's view and helper specs) has one already.
    def view_context
      return _view if respond_to?(:_view, true)
      return unless defined?(::ActionController::Base)

      @__r2h_view_context ||= begin
        base = ::ActionController::Base
        controller = (defined?(::ApplicationController) && ::ApplicationController <= base ? ::ApplicationController : base).new
        controller.request = ::ActionDispatch::TestRequest.create('rack.session' => {})
        controller.view_context
      end
    end

    # The last render as a Capybara node. Needs the capybara gem.
    def page
      return super if !@__r2h_html && defined?(super) # a system test's page

      require 'capybara'
      ::Capybara.string(__r2h_last_html)
    end

    # The last render as a Nokogiri fragment. Needs the nokogiri gem, which Rails depends on.
    def rendered
      return super if !@__r2h_html && defined?(super) # a view test's

      require 'nokogiri'
      (defined?(::Nokogiri::HTML5) ? ::Nokogiri::HTML5 : ::Nokogiri::HTML4).fragment(__r2h_last_html)
    end

    private
      def __r2h_last_html
        @__r2h_html || raise(Error, 'nothing rendered yet: call render_html or render_component first')
      end
  end
end
