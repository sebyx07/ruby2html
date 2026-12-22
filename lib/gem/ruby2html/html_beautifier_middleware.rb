# frozen_string_literal: true

module Ruby2html
  # Rack middleware for development and test: re-indents HTML responses, so
  # "view source" and failing-spec output are readable. ruby2html itself writes
  # no whitespace between tags.
  #
  #   # Gemfile
  #   gem 'htmlbeautifier', group: :development
  #
  #   # config/environments/development.rb
  #   config.middleware.use Ruby2html::HtmlBeautifierMiddleware
  #
  # What is inside +<pre>+, +<textarea>+, +<script>+ and +<style>+ keeps its
  # exact bytes: whitespace there is content (a template literal, a CSP hash).
  # Elsewhere indentation adds whitespace around block elements, which is why
  # this does not belong in production.
  #
  # A response passes through untouched when it is not +text/html+, has no body
  # (204, 304), is partial (206), compressed or streamed, or cannot be parsed by
  # htmlbeautifier (reported on +rack.errors+). The ETag is kept: equal original
  # bytes give equal beautified bytes.
  class HtmlBeautifierMiddleware
    CONTENT_TYPE = 'content-type'
    CONTENT_LENGTH = 'content-length'
    CONTENT_ENCODING = 'content-encoding'
    TRANSFER_ENCODING = 'transfer-encoding'
    # 206: re-indenting a byte range would contradict its Content-Range.
    SKIPPED_STATUSES = [204, 206, 304].freeze
    # htmlbeautifier re-indents these (and only these) from the inside.
    VERBATIM_ELEMENT = %r{(<(script|style)\b[^>]*>)(.*?)(</\2\s*>)}mi

    # Raises LoadError with instructions when the htmlbeautifier gem is missing.
    def initialize(app)
      self.class.load_beautifier
      @app = app
    end

    # Requires htmlbeautifier, an optional dependency only this middleware needs.
    def self.load_beautifier
      require 'htmlbeautifier'
    rescue LoadError => e
      raise LoadError, "Ruby2html::HtmlBeautifierMiddleware needs the htmlbeautifier gem. Add `gem 'htmlbeautifier'` " \
                       "to your Gemfile (e.g. in the :development group) or remove the middleware. (#{e.message})"
    end

    # The Rack entry point: returns the app's response, re-indented when it is HTML.
    def call(env)
      status, headers, body = @app.call(env)
      return [status, headers, body] unless beautify?(status, headers, body)

      chunks = read_body(body)
      headers = headers.dup if headers.frozen? # legal before Rack 3
      if chunks.all?(&:empty?)
        # The app dropped the body itself: the GET's beautified length is unknown.
        headers.delete(header_key(headers, CONTENT_LENGTH)) if env['REQUEST_METHOD'] == 'HEAD'
        return [status, headers, chunks]
      end

      html = beautify(chunks, env['rack.errors'])
      return [status, headers, chunks] unless html

      set_header(headers, CONTENT_LENGTH, html.bytesize.to_s)
      [status, headers, [html]]
    end

    private
      def beautify?(status, headers, body)
        status >= 200 && !SKIPPED_STATUSES.include?(status) &&
          header(headers, CONTENT_TYPE)&.include?('text/html') &&
          header(headers, CONTENT_ENCODING).nil? && # gzip etc.: bytes aren't HTML
          header(headers, TRANSFER_ENCODING).nil? && # streamed by the app
          body.respond_to?(:to_ary) # Rack 3: only buffered bodies; never drain a stream
      end

      # Per Rack spec the original body must be closed once consumed.
      def read_body(body)
        body.to_ary
      ensure
        body.close if body.respond_to?(:close)
      end

      # Beautifies the document as a whole: chunk boundaries can fall inside
      # tags. Works on bytes, as Rack does: a body may hold invalid UTF-8, or
      # chunks in several encodings, which String#join and a UTF-8 regex reject.
      # Returns nil when htmlbeautifier gives up (e.g. on text ending in a bare
      # "<"): a page browsers render must not become a 500.
      def beautify(chunks, errors)
        html = chunks.map(&:b).join
        contents = []
        shell = html.gsub(VERBATIM_ELEMENT) do
          contents << $3
          "#{$1}#{$4}"
        end
        pretty = HtmlBeautifier.beautify(shell)
        pretty = pretty.gsub(VERBATIM_ELEMENT) { "#{$1}#{contents.shift}#{$4}" }
        pretty.force_encoding(chunks.first.encoding)
      rescue RuntimeError => e # what htmlbeautifier raises
        errors&.puts("Ruby2html::HtmlBeautifierMiddleware: response left as is (#{e.message})")
        nil
      end

      # Rack 3 headers are lowercase (and Rails uses case-insensitive
      # Rack::Headers); fall back to a scan for plain hashes from older apps.
      def header(headers, name)
        key = header_key(headers, name)
        key && headers[key]
      end

      def set_header(headers, name, value)
        headers[header_key(headers, name) || name] = value
      end

      def header_key(headers, name)
        return name if headers.key?(name)

        headers.each_key.find { |key| key.casecmp?(name) }
      end
  end
end
