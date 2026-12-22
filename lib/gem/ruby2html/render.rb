# frozen_string_literal: true

require_relative 'render/pure_ruby'

module Ruby2html
  # Loads the C extension (Ruby2html::Native). Without it (JRuby, a failed
  # build, or RUBY2HTML_DISABLE_EXT=1) the pure-Ruby twin is used instead.
  # Installed gems find the extension on the load path; this repo builds it
  # into lib/ruby2html.
  def self.load_native_extension
    return false if ENV['RUBY2HTML_DISABLE_EXT'] == '1'
    # JRuby has no C extension (it uses a Java escaper over the pure-Ruby twin,
    # see load_java_escaper). TruffleRuby *can* load it via Sulong, but renders
    # ~28x slower that way than on pure Ruby under the Graal JIT, so never do.
    return false if RUBY_ENGINE == 'jruby' || RUBY_ENGINE == 'truffleruby'

    begin
      require 'ruby2html/ruby2html'
    rescue LoadError
      require_relative '../../ruby2html/ruby2html'
    end
    defined?(Native) ? true : false
  rescue LoadError => e
    # On CRuby a missing extension means a broken build: say so instead of
    # silently rendering about 3x slower.
    warn "ruby2html: C extension not loaded (#{e.message}); using the pure-Ruby renderer"
    false
  end
  private_class_method :load_native_extension

  # The module providing tag methods, #plain and #component: Native or PureRuby.
  IMPLEMENTATION = load_native_extension ? Native : PureRuby

  def self.native?
    IMPLEMENTATION != PureRuby
  end

  def self.escape_html(obj)
    IMPLEMENTATION.escape_html(obj)
  end

  # The <svg> tag of both implementations: a tag like any other, except that a
  # block that takes an argument gets a Ruby2html::SVG builder.
  module SvgTag
    def svg(content = nil, **attributes, &block)
      # Only a lambda minds an argument it doesn't take.
      return custom_element('svg', content, **attributes, &block) if block.nil? || (block.lambda? && block.arity.zero?)

      builder = SVG.new(self)
      custom_element('svg', **attributes) { yield builder }
    end
  end

  class Render
    HTML5_TAGS = %w[
      a abbr address area article aside audio b base bdi bdo blockquote body br button canvas caption
      cite code col colgroup data datalist dd del details dfn dialog div dl dt em embed fieldset
      figcaption figure footer form h1 h2 h3 h4 h5 h6 head header hgroup hr html i iframe img input
      ins kbd label legend li link main map mark math menu meta meter nav noscript object ol optgroup
      option output p param picture pre progress q rp rt ruby s samp script search section select
      selectedcontent slot small source span strong style sub summary sup svg table tbody td template
      textarea tfoot th thead time title tr track u ul var video wbr turbo-frame turbo-stream
    ].freeze

    TAG_METHODS = HTML5_TAGS.map { |tag| tag.tr('-', '_').to_sym }.zip(HTML5_TAGS).to_h.freeze # turbo_frame: 'turbo-frame'

    VOID_ELEMENTS = %w[area base br col embed hr img input link meta param source track wbr].freeze
    VOID_ELEMENT_NAME = /\A(?:#{VOID_ELEMENTS.join('|')})\z/i # HTML reads tag names in any case
    # The DSL besides the tags: what a template may also call without a receiver.
    DSL_METHODS = %i[plain component doctype html_comment custom_element].freeze
    # Rails helpers that write their markup into the page themselves (see
    # RailsComponents::BaseComponent). Apps add theirs with register_output_helper.
    OUTPUT_HELPERS = %i[link_to button_to image_tag form_with].freeze
    # Context ivars that would clobber the renderer's own state if copied. Those
    # that start with @_ are not copied either: they are Rails' own and ours.
    SKIPPED_IVARS = %i[@output @output_buffer @current_output @context @root].freeze

    # Only the implementation in use gets the tags: compiling PureRuby's would
    # triple the time `require 'ruby2html'` takes with the C extension.
    def self.define_tags(implementation)
      implementation.include(SvgTag)
      TAG_METHODS.except(:svg).each { |method, tag| implementation.define_tag(method, tag, VOID_ELEMENTS.include?(tag)) }
    end
    private_class_method :define_tags

    define_tags(IMPLEMENTATION)
    include IMPLEMENTATION

    # No `output` reader: it would shadow the <output> tag method.
    attr_accessor :current_output

    def initialize(context = nil, &root)
      @context = context
      @root = root
      @output = String.new(capacity: 4096, encoding: Encoding::UTF_8)
      @current_output = @output
    end

    # Without arguments renders the root block and returns the HTML (a
    # SafeBuffer under ActiveSupport). With arguments it is the context's
    # render (partials, components), appended to the output; a block is
    # captured from this renderer's buffer, and without a context there are
    # still Ruby2html::Components to render (see TemplateHelpers#render).
    def render(*args, **options, &block)
      copy_instance_variables(@context) if @context && !@__vars_copied

      unless args.empty? && options.empty? && block.nil?
        return plain @context.render(*args, **options) if @context && !block

        return RailsComponents::TemplateHelpers.new(self, @context).render(*args, **options, &block)
      end

      return __r2h_written if @__r2h_start # a compiled template: no root block, its code is running

      instance_exec(&@root)
      defined?(ActiveSupport::SafeBuffer) ? ActiveSupport::SafeBuffer.new(@output) : @output
    end

    # For the renderer of a compiled template, which is allocated without a String:
    # it writes to +output+, where the ruby2html code around has written +start+ bytes.
    def __r2h_write_to(output, start)
      @output = @current_output = output
      @__r2h_start = start
    end

    # What the compiled template wrote so far.
    def __r2h_written
      ActiveSupport::SafeBuffer.new(@__r2h_start.zero? ? @output : @output.byteslice(@__r2h_start..))
    end

    private
      def method_missing(method_name, ...)
        if @context.respond_to?(method_name)
          @context.send(method_name, ...)
        else
          super
        end
      end

      def respond_to_missing?(method_name, include_private = false)
        @context.respond_to?(method_name) || super
      end

      OUTPUT_HELPERS.each do |name|
        define_method(name) do |*args, **options, &block|
          RailsComponents::BaseComponent.new(self, @context, name, *args, **options).render(&block)
        end
      end if defined?(ActionView)

      def escape_html(text)
        IMPLEMENTATION.escape_html(text)
      end

      # Templates read the view's assigns (@users, ...) as their own ivars.
      def copy_instance_variables(context)
        context.instance_variables.each do |name|
          next if name.start_with?('@_') || SKIPPED_IVARS.include?(name)

          instance_variable_set(name, context.instance_variable_get(name))
        end
        @__vars_copied = true
      end
  end
end
