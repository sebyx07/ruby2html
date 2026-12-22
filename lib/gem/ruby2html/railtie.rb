# frozen_string_literal: true

# The template handler and Railtie only make sense with ActiveSupport/ActionView.
return unless defined?(ActiveSupport)

require 'active_support/core_ext/class/attribute'
require_relative '../ruby2html' unless defined?(Ruby2html::RailsComponents) # autoloads

module Ruby2html
  # ActionView template handler for +*.html.rb+ views, partials and
  # ViewComponent sidecar templates.
  #
  # Templates are compiled once by ActionView; all decisions that don't depend
  # on the request (rewriting, annotations, whether helpers are needed) are
  # made here so the compiled method does as little as possible per render.
  #
  # Two strategies:
  # * compiled (default): TemplateCompiler rewrites the source so it runs in
  #   the view itself. No instance variable copying, no instance_exec, helper
  #   calls go straight to the view.
  # * closure (fallback when Prism is unavailable or the source doesn't
  #   parse): the source becomes a block instance_exec'd on a Render that
  #   copies the view's instance variables, as in 1.x.
  class TemplateHandler
    # Every generated prologue ends on the template's first line so that
    # backtrace line numbers point at the right line of the .html.rb file.
    # Locals are prefixed because the template code shares their scope.
    #
    # The renderer is held in a local and published on the view/component as
    # +@__r2h+ (the slot ComponentHelper#method_missing reads), restoring the
    # previous value afterwards so nested partials/components on the same
    # object stay correct. No thread/fiber-global state is involved.
    # The bridge makes Rails' captures and fragment caching see the tags (OutputBridge).
    SAVE_PREVIOUS = '__r2h_prev = @__r2h; begin; '
    COMPILED_PROLOGUE = "#{SAVE_PREVIOUS}__r2h_renderer = Ruby2html::Render.allocate; "
    HELPERS_PROLOGUE = '__r2h_helpers = Ruby2html::RailsComponents::TemplateHelpers.new(__r2h_renderer, self); '
    PUSH_TEMPLATE_RENDERER = '@__r2h = __r2h_renderer; ' \
                             '__r2h_bridge = Ruby2html::RailsComponents::OutputBridge.open_template(self, __r2h_renderer, %d)'
    PUSH_RENDERER = '@__r2h = __r2h_renderer; ' \
                    '__r2h_bridge = Ruby2html::RailsComponents::OutputBridge.open(self, __r2h_renderer)'
    RENDER = 'Ruby2html::RailsComponents::OutputBridge.result(__r2h_bridge, __r2h_renderer)'
    TEMPLATE_RESULT = 'Ruby2html::RailsComponents::OutputBridge.template_result(__r2h_bridge, __r2h_renderer)'
    CLOSURE_PROLOGUE = "#{SAVE_PREVIOUS}__r2h_renderer = Ruby2html::Render.new(self) do; "
    EPILOGUE = "\nensure\n@__r2h = __r2h_prev\n__r2h_bridge&.close\nend"

    class_attribute :default_format
    self.default_format = :html

    # Set by SourceLocations: template => the path its tags name, or nil.
    class_attribute :source_locator

    class << self
      def call(template, source)
        compiled = RailsComponents::TemplateCompiler.compile(source, template_locals(template), source_path: source_locator&.call(template))
        compiled ? compiled_code(template, compiled) : closure_code(template, source)
      end

      # This handler does no encoding work of its own, so let ActionView
      # transcode the source to Encoding.default_external (honouring an
      # `# encoding:` magic comment) before it reaches #call.
      def handles_encoding?
        false
      end

      # Called by the compiled template with its +html+. Rails doesn't look at what
      # a layout returns when it streams it (render stream: true).
      def deliver(html, output_buffer)
        ActionView::StreamingBuffer === output_buffer ? output_buffer.safe_concat(html) : html
      end

      # Rails' error page: where the error is in the template, given where it
      # is in the compiled source. nil keeps the compiled source, for a line
      # after the template's last one.
      def translate_location(spot, _backtrace_location, source)
        header = spot[:script_lines].index { |line| line.include?(SAVE_PREVIOUS) }
        return unless header && spot[:last_lineno] - header <= source.lines.size

        RailsComponents::TemplateCompiler.translate_spot(spot, source, header)
      end

      private
        # Strict-locals templates (`# locals: (title:)`) report nil locals:
        # their names come from the magic comment's parameter list instead.
        def template_locals(template)
          if template.respond_to?(:strict_locals?) && template.strict_locals?
            RailsComponents::TemplateCompiler.parameter_names(template.strict_locals!)
          else
            template.respond_to?(:locals) ? Array(template.locals) : []
          end
        end

        def compiled_code(template, compiled)
          helpers = compiled.uses_helpers ? HELPERS_PROLOGUE : ''
          # A block of its own, for a template with +rescue+ or +ensure+. The semicolon
          # ends a last line that Ruby would read on from: `render 'form', post:`.
          capacity = (compiled.source.bytesize * 2).clamp(240, 4096) # most partials are far smaller than a page
          "#{COMPILED_PROLOGUE}#{helpers}#{format(PUSH_TEMPLATE_RENDERER, capacity)}; begin; #{compiled.source}\n" \
            ";end; #{result(template, TEMPLATE_RESULT)}#{EPILOGUE}"
        end

        def closure_code(template, source)
          "#{CLOSURE_PROLOGUE}#{source}\nend\n#{PUSH_RENDERER}\n#{result(template, RENDER)}#{EPILOGUE}"
        end

        # What the template's method returns. +output_buffer+ is a parameter of it.
        def result(template, render)
          "Ruby2html::TemplateHandler.deliver(#{render_expression(template, render)}, output_buffer)"
        end

        # Mirrors the ERB handler: wrap HTML templates in BEGIN/END comments
        # when config.action_view.annotate_rendered_view_with_filenames is on.
        def render_expression(template, render)
          return render unless annotate?(template)

          path = template.short_identifier
          "ActiveSupport::SafeBuffer.new(#{"<!-- BEGIN #{path} -->".inspect})" \
            ".safe_concat(#{render})" \
            ".safe_concat(#{"<!-- END #{path} -->".inspect})"
        end

        def annotate?(template)
          defined?(ActionView::Base) &&
            ActionView::Base.annotate_rendered_view_with_filenames &&
            template.respond_to?(:format) && template.format == :html &&
            template.respond_to?(:short_identifier)
        end
    end
  end

  if defined?(Rails::Railtie)
    class Railtie < Rails::Railtie
      # Lazy by default (dev, tests, plain `require`). When the app eager-loads
      # (production), load everything up front instead: no first-request
      # latency, and forking servers share these pages copy-on-write.
      config.before_eager_load do
        Ruby2html::RailsComponents::TemplateCompiler.available? # loads Prism
        Ruby2html::RailsComponents.constants.each { |name| Ruby2html::RailsComponents.const_get(name) }
        Ruby2html::Component
        Ruby2html::ComponentHelper
        Ruby2html::SVG
      end

      initializer 'ruby2html.initializer' do
        # *.html.rb files are templates, not constants: keep Zeitwerk from
        # trying to autoload/eager-load them anywhere under app/, or beside the
        # components of an engine or another autoload path.
        paths = [Rails.root.join('app'), *ActiveSupport::Dependencies.autoload_paths]
        Rails.autoloaders.main.ignore(paths.map { |path| "#{path}/**/*.html.rb" })
      end

      # Click-to-source in development: see SourceLocations.
      config.ruby2html = ActiveSupport::OrderedOptions.new
      config.ruby2html.source_locations = false

      # After the app's own initializers, which may set the option too.
      initializer 'ruby2html.source_locations', after: :load_config_initializers do |app|
        if app.config.ruby2html.source_locations
          require_relative 'source_locations'
          SourceLocations.enable(app)
        end
      end

      # Cache digests: find the partials a template renders. RubyTracker parses
      # the handler's compiled output, where they are `__r2h_helpers.render`
      # calls.
      register_tracker = proc do
        ActiveSupport.on_load(:action_view) do
          ActionView::DependencyTracker.register_tracker :rb, ActionView::DependencyTracker::RubyTracker
        end
      end
      if Rails.gem_version < Gem::Version.new('8.2.a')
        # Not before the app has booted: the :action_view hook can fire while
        # action_view/dependency_tracker is still loading (its requires load
        # ActionView::Base), and the file then resets the tracker table after us.
        config.after_initialize do
          require 'action_view/dependency_tracker'
          register_tracker.call
        end
      else
        # Rails 8.2 fixed that, and freezes the table when the app eager-loads.
        initializer('ruby2html.dependency_tracker') { register_tracker.call }
      end
    end
  end
end

# Register lazily so requiring the gem doesn't force ActionView to load.
ActiveSupport.on_load(:action_view) do
  ActionView::Template.register_template_handler :rb, Ruby2html::TemplateHandler
  Ruby2html::RailsComponents::OutputBridge.view_class = ActionView::Base # not +self+: a hook can run for more classes
  Ruby2html::RailsComponents::OutputBridge.install
end

ActiveSupport.on_load(:view_component) do
  Ruby2html::RailsComponents::OutputBridge.component_class = ViewComponent::Base
  Ruby2html::RailsComponents::OutputBridge.install_view_component(self)
end
