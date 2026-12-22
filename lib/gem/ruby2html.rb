# frozen_string_literal: true

# Entry point. Loads only the renderer eagerly; everything else is autoloaded
# on first use, so `require 'ruby2html'` outside Rails stays small and fast
# (no Prism, no ActionView glue, no htmlbeautifier).
require_relative 'ruby2html/version'
require_relative 'ruby2html/render'

module Ruby2html
  class Error < StandardError; end

  autoload :Component, File.expand_path('ruby2html/component', __dir__)
  autoload :ComponentHelper, File.expand_path('ruby2html/component_helper', __dir__)
  autoload :RailsHelper, File.expand_path('ruby2html/rails_helper', __dir__)
  autoload :HtmlBeautifierMiddleware, File.expand_path('ruby2html/html_beautifier_middleware', __dir__)
  autoload :SVG, File.expand_path('ruby2html/svg', __dir__)
  autoload :TestHelpers, File.expand_path('ruby2html/test_helpers', __dir__)
  autoload :CLI, File.expand_path('ruby2html/cli', __dir__)
  autoload :Converter, File.expand_path('ruby2html/converter', __dir__)
  autoload :Linter, File.expand_path('ruby2html/linter', __dir__)

  # Rails helper wrappers and the .html.rb template compiler (needs Prism).
  module RailsComponents
    {
      OutputCapture: 'output_capture',
      OutputBridge: 'output_bridge',
      BaseComponent: 'base_component',
      FormBuilderProxy: 'form_builder_proxy',
      TemplateHelpers: 'template_helpers',
      OutputHelpers: 'output_helpers',
      TemplateCompiler: 'template_compiler'
    }.each { |name, file| autoload name, File.expand_path("ruby2html/rails_components/#{file}", __dir__) }
  end

  # Makes Rails helpers write their result themselves, as link_to does, when
  # they are called without a receiver in a .html.rb template, a
  # Ruby2html::Component or an +html+ block:
  #
  #   # config/initializers/ruby2html.rb
  #   Ruby2html.register_output_helper(:turbo_frame_tag, :simple_format)
  #
  #   turbo_frame_tag('cart') { p 'Empty' }   # instead of: plain turbo_frame_tag(...)
  #
  # Call it at boot, on one thread: it defines methods, and a template that was
  # compiled before keeps calling the helper on the view. Raises ArgumentError,
  # registering none of the names, for a tag or another method of ruby2html.
  def self.register_output_helper(*names)
    RailsComponents::OutputHelpers.register(*names)
  end
end

# Template handler + Railtie. Registers lazily via ActiveSupport.on_load, so
# it costs nothing until ActionView loads; a no-op without ActiveSupport.
require_relative 'ruby2html/railtie' if defined?(ActiveSupport)
