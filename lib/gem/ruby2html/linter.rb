# frozen_string_literal: true

require 'set'
require_relative 'linter/report'
require_relative 'linter/names'
require_relative 'linter/type_index'
require_relative 'linter/branches'
require_relative 'linter/condition'
require_relative 'linter/reaching_values'
require_relative 'linter/values'
require_relative 'linter/call'
require_relative 'linter/scope'
require_relative 'linter/regions'
require_relative 'linter/walker'
require_relative 'linter/rule'
require_relative 'linter/rules'

module Ruby2html
  # Static checks for the mistakes ruby2html code makes silently: a dropped
  # helper value, a tag name that hides a method, unescaped user input...
  #
  #   Ruby2html::Linter.lint(File.read(path), path: path) # => [Offense, ...]
  #
  # What is checked: `*.html.rb` templates as a whole; in other Ruby files the
  # blocks that run on a renderer (+html { }+, +Ruby2html::Render.new { }+) and
  # the methods of Ruby2html::Component subclasses (see Regions). Each region is
  # walked once (Walker) and every Rule sees the calls and the dropped values in
  # it. Command is the `ruby2html lint` command line.
  #
  # Needs Prism, which is loaded on the first lint.
  class Linter
    TEMPLATE = /\.(?:html|turbo_stream)(?:\+\w+)?\.rb\z/
    # ActionView's strict locals signature (`# locals: (title:, size: 1)`).
    STRICT_LOCALS = /\#\s+locals:\s+\((.*)\)/
    # Not entered when a directory is searched for templates (nor are hidden ones).
    SKIPPED_DIRECTORIES = %w[vendor node_modules tmp].freeze
    SYNTAX_RULE = 'syntax'

    autoload :Command, File.expand_path('linter/command', __dir__)

    def self.lint(source, path:, **options)
      new(**options).lint(source, path: path)
    end

    def self.template?(path)
      TEMPLATE.match?(path)
    end

    # +only+/+except+: rule ids. +output_helpers+: names of the app's helpers
    # that write themselves. +types+: the classes of the other files, so that a
    # component is recognized through a base class (see Project).
    def initialize(only: nil, except: [], output_helpers: [], types: TypeIndex.new)
      @rules = Rules.select(only: only, except: except)
      @output_helpers = output_helpers.to_set(&:to_sym)
      @types = types
    end

    def lint(source, path:)
      Linter.require_prism
      source = source.valid_encoding? ? source : source.scrub('?')
      template = Linter.template?(path)
      signature = source[STRICT_LOCALS, 1] if template
      parsed = parse(source, signature)
      report = Report.new(path, source, parsed.comments)
      errors = syntax_errors(parsed, template)
      if errors.any?
        report.add(SYNTAX_RULE, :error, errors.first.location, "#{errors.first.message}: the file can't be checked")
      else
        regions(parsed.value, template: template, partial: signature.nil? && File.basename(path).start_with?('_')).each do |region|
          Walker.new(region.scope, @rules, report).walk(region.body, region.position)
        end
      end
      report.offenses
    end

    # A LoadError, like HtmlBeautifierMiddleware for its optional gem.
    def self.require_prism
      return if RailsComponents::TemplateCompiler.available?

      raise LoadError, 'ruby2html lint needs Prism: it ships with Ruby 3.3 and newer, on older Rubies add `gem "prism"` to the Gemfile'
    end

    private
      # The strict locals of a template are locals to Prism too: without them
      # `h2 title` would read as a call of the <title> tag.
      def parse(source, signature)
        locals = signature ? RailsComponents::TemplateCompiler.parameter_names(signature) : []
        locals.empty? ? Prism.parse(source) : Prism.parse(source, scopes: [locals])
      end

      # Prism parses a file, but a template is the body of a method (a layout has
      # a top-level `yield`) or of a block (`next`, see TemplateHandler).
      def syntax_errors(parsed, template)
        return parsed.errors unless template

        parsed.errors.reject { |error| error.message.match?(/\AInvalid (?:yield|next)\b/) && !in_definition?(parsed.value, error.location) }
      end

      # Is it in a method or class that the template defines, a body of its own?
      def in_definition?(node, location)
        around = node.compact_child_nodes.find do |child|
          child.location.start_offset <= location.start_offset && child.location.end_offset >= location.end_offset
        end
        case around
        when nil then false
        when Prism::DefNode, Prism::ClassNode, Prism::ModuleNode, Prism::SingletonClassNode then true
        else in_definition?(around, location)
        end
      end

      def regions(program, template:, partial:)
        return [Regions.template(program, output_helpers: @output_helpers, partial: partial)] if template

        @types.add(program)
        Regions.new(@types, @output_helpers).in(program)
      end
  end
end
