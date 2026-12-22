# frozen_string_literal: true

require 'json'
require 'stringio'
require_relative 'pretty'

# The Ruby half of the playground: what the page asks the interpreter to do.
# assets/worker.js calls Playground.call in ruby.wasm; bin/build-site and the
# spec call the same methods in an ordinary Ruby.
#
# Nothing here is a sandbox. That is the worker (no JavaScript, no network) and
# the preview's <iframe sandbox>.
module Playground
  PATH = 'playground.html.rb'
  OUTPUT_LIMIT = 300_000 # bytes of HTML
  TEXT_LIMIT = 10_000 # bytes of what the code prints, and of an error message
  LINKS_OFF = '<base target="_blank">'
  SYNTAX_ERROR_LINE = /^#{Regexp.escape(PATH)}:(\d+)/

  # Runs the editor's code like a .html.rb template: self has the tags, and
  # `render CardComponent.new` works. A component does that without Rails.
  # Classes the code defines belong to this one instance, so the next run
  # starts without them.
  class Template < Ruby2html::Component
    def initialize(source)
      @__source = source
    end

    def view_template
      instance_eval(@__source, PATH, 1)
    end
  end

  # What the code renders into. It ends the render when it is full, so
  # `loop { p 'x' }` shows its first lines instead of using up the memory.
  class Output < String
    def <<(markup)
      room = [OUTPUT_LIMIT - bytesize, 0].max
      return super if markup.bytesize <= room

      super(markup.byteslice(0, room))
      throw :full
    end
  end

  # What the code prints to. The page has no console to show it in, and what is
  # too much to show is dropped.
  class Printed < StringIO
    def write(*texts)
      texts.sum do |text|
        text = text.to_s
        super(text.byteslice(0, [TEXT_LIMIT - string.bytesize, 0].max))
        text.bytesize
      end
    end
  end

  class << self
    # JSON in, JSON out: {"op": "render", "source": "..."}
    def call(request)
      op, source = JSON.parse(request).values_at('op', 'source')
      raise ArgumentError, "unknown operation: #{op}" unless %w[render lint convert].include?(op)

      JSON.generate(public_send(op, source))
    end

    def render(source)
      printed = Printed.new
      output = Output.new(encoding: Encoding::UTF_8)
      truncated = true
      catch(:full) do
        printing_to(printed) { Template.new(source).render_into(output, nil) }
        truncated = false
      end
      html = output.scrub
      { html: html, pretty: Pretty.format(html), preview: preview(html), bytes: html.bytesize, truncated: truncated, printed: printed.string.scrub }
    rescue Exception => e # rubocop:disable Lint/RescueException -- exit, a syntax error or a stack overflow is an answer too
      { error: describe(e), printed: printed.string.scrub }
    end

    def lint(source)
      offenses = Ruby2html::Linter.lint(source, path: PATH)
      { findings: offenses.map { |offense| offense.to_h.slice(:line, :rule, :severity, :message, :hint) } }
    end

    def convert(source)
      converter = Ruby2html::Converter.new(source)
      { code: converter.convert, warnings: converter.warnings }
    rescue Ruby2html::Converter::Error => e
      { error: { type: 'Not converted', message: e.reason, line: e.line } }
    end

    private
      # The document of the preview's frame. A link would replace it; with a
      # target it does nothing, as the sandbox opens no windows (assets/app.js
      # handles one that names its own target). A fragment gets a plain font, a
      # whole page is left as it is.
      def preview(html)
        doctype = html[/\A\s*<!doctype[^>]*>/i]
        return "#{doctype}#{LINKS_OFF}#{html.delete_prefix(doctype)}" if doctype

        "<!DOCTYPE html>#{LINKS_OFF}<style>body { font: 16px/1.5 system-ui, sans-serif; margin: 16px; }</style>#{html}"
      end

      def printing_to(io)
        stdout, stderr = $stdout, $stderr
        $stdout = $stderr = io
        yield
      ensure
        $stdout, $stderr = stdout, stderr
      end

      def describe(error)
        { type: plain_names(error.class.to_s), message: message_of(error), line: line_of(error), hint: hint_for(error) }
      end

      # Without the place of a syntax error, which is shown next to it.
      def message_of(error)
        plain_names(error.message.to_s.byteslice(0, TEXT_LIMIT).scrub).sub(/\A#{Regexp.escape(PATH)}:\d+: syntax errors? found\n/o, '')
      end

      # Without the class behind the scenes, and the one that owns the code's classes.
      def plain_names(text)
        text.gsub(/ for an instance of Playground::Template\b|\bPlayground::Template(?:::|#)|#<Class:0x\h+>::/, '')
      end

      def line_of(error)
        return error.message[SYNTAX_ERROR_LINE, 1]&.to_i if error.is_a?(SyntaxError)

        error.backtrace_locations&.find { |location| location.path == PATH }&.lineno
      end

      def hint_for(error)
        return unless error.is_a?(NameError) || error.is_a?(Ruby2html::Error)

        'The playground has ruby2html and plain Ruby, not Rails: no helpers, routes or records.'
      end
  end
end
