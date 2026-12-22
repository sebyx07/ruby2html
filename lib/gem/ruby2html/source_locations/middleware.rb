# frozen_string_literal: true

require 'digest'

module Ruby2html
  module SourceLocations
    # Rack middleware that serves the browser side of SourceLocations and links
    # it from every HTML document. Like HtmlBeautifierMiddleware it leaves alone
    # what is not +text/html+, partial (206), without a body, compressed or
    # streamed; and here also HTML without a +</body>+, such as a Turbo Frame.
    #
    # A file, not an inline script: a content security policy that allows the
    # app's own scripts allows it, by origin or by the nonce it carries.
    class Middleware
      SKIPPED_STATUSES = HtmlBeautifierMiddleware::SKIPPED_STATUSES
      # Comments, elements whose content is text, and tags with their attributes: a
      # </body> in one of them (a textarea's value) is not the end tag. As browsers
      # do, one that is left open goes on to the end. An <svg> is skipped as a whole:
      # only there does <title/> have no content. A page that is hard to tell gets no script.
      MARKUP = %r{
        <!--.*?(?:-->|\z) |
        (?<end></body\s*>) |
        <(?:svg|math)(?=[\s/>])\g<tag_end>(?<=/>) |
        <(?<text>script|style|textarea|title|iframe|noembed|noframes|xmp|svg|math)(?=[\s/>])\g<tag_end>.*?(?:</\k<text>(?=[\s/>])|\z) |
        <[a-z]\g<tag_end>
        (?<tag_end>(?>(?:=\s*(?:"[^"]*"|'[^']*')|[^>])*)(?:>|\z)){0}
      }minx
      # In the HTML that an <svg> or <math> may hold, its end tag can be the text of a
      # <textarea>. Then that is still open there, or looks empty but isn't in HTML.
      TEXT_TAG = %r{<(?<text>script|style|textarea|title|iframe|noembed|noframes|xmp)(?=[\s/>])(?>(?:=\s*(?:"[^"]*"|'[^']*')|[^>])*)>}i
      LEFT_OPEN = %r{#{TEXT_TAG}(?<!/>)(?!.*?</\k<text>[\s/>])}mi
      EMPTY = %r{#{TEXT_TAG}(?<=/>)}mi
      HOLDS_HTML = %r{<(?:foreignobject|desc|annotation-xml|mtext|m[inos])(?=[\s/>])}i
      private_constant :MARKUP, :TEXT_TAG, :LEFT_OPEN, :EMPTY, :HOLDS_HTML

      SCRIPT = <<~'JS'
        (() => {
          'use strict'
          const script = document.currentScript
          // Turbo runs the scripts in <body> again on every visit.
          if (!script || window.__ruby2htmlSourceLocations) return
          window.__ruby2htmlSourceLocations = true

          const ATTRIBUTE = 'data-r2h-source'
          const editorUrl = script.dataset.editorUrl
          let hovered = null

          // 'app/views/x.html.rb:12' -> the editor's URL, or null for what is not below the app root.
          const urlFor = (source) => {
            const [, path, line] = /^([^\\\u0000-\u001f]+):(\d+)$/.exec(source) || []
            const segments = path ? path.split('/') : ['']
            if (segments.some((segment) => ['', '.', '..'].includes(segment))) return null

            const values = { path: segments.map(encodeURIComponent).join('/'), line }
            return editorUrl.replace(/%{(path|line)}/g, (_, name) => values[name])
          }

          const box = document.createElement('div')
          const label = document.createElement('div')
          box.setAttribute('aria-hidden', 'true')
          box.popover = 'manual' // shown in the top layer, above an open <dialog>
          // Property by property: a content security policy forbids style attributes, not this.
          Object.assign(box.style, {
            all: 'initial', display: 'none', position: 'fixed', pointerEvents: 'none',
            boxSizing: 'border-box', border: '2px solid #cc342d', background: 'rgba(204, 52, 45, 0.12)'
          })
          Object.assign(label.style, {
            all: 'initial', position: 'fixed', padding: '2px 6px', background: '#cc342d', color: '#fff',
            font: '12px/1.4 ui-monospace, Menlo, Consolas, monospace', whiteSpace: 'nowrap', pointerEvents: 'none'
          })
          box.append(label)

          const visible = () => box.matches(':popover-open')
          const hide = () => {
            if (visible()) box.hidePopover()
            box.style.display = 'none'
          }
          const show = () => {
            const source = hovered && hovered.isConnected && hovered.getAttribute(ATTRIBUTE)
            if (!source || !urlFor(source)) return hide()

            const { left, top, width, height } = hovered.getBoundingClientRect()
            // On <html>, which outlives the <body> that Turbo replaces.
            if (!box.isConnected) document.documentElement.append(box)
            label.textContent = source
            if (!visible()) box.showPopover()
            Object.assign(box.style, { display: 'block', left: `${left}px`, top: `${top}px`, width: `${width}px`, height: `${height}px` })
            // Above the element where there is room, and never outside the window.
            label.style.left = `${Math.max(0, Math.min(left, window.innerWidth - label.offsetWidth))}px`
            label.style.top = `${Math.max(0, top >= label.offsetHeight ? top - label.offsetHeight : Math.min(top, window.innerHeight - label.offsetHeight))}px`
          }

          const find = (event) => event.composedPath().find((node) => node instanceof Element && node.hasAttribute(ATTRIBUTE)) || null
          const on = (type, listener) => window.addEventListener(type, listener, true)

          on('mousemove', (event) => {
            hovered = find(event)
            event.altKey ? show() : hide()
          })
          on('scroll', () => { if (visible()) show() })
          on('keydown', (event) => { if (event.key === 'Alt') show() })
          on('keyup', (event) => { if (event.key === 'Alt') hide() })
          on('blur', hide)
          on('click', (event) => {
            const element = event.altKey && event.button === 0 && find(event)
            const url = element && urlFor(element.getAttribute(ATTRIBUTE))
            if (!url) return

            event.preventDefault()
            event.stopImmediatePropagation()
            window.location.assign(url)
          })
        })()
      JS
      # Named after its content, so a browser may keep it forever.
      PATH = "/__ruby2html/source_locations-#{Digest::SHA256.hexdigest(SCRIPT)[0, 12]}.js"

      # +editor_url+: see SourceLocations.editor_url.
      def initialize(app, editor_url)
        @app = app
        @editor_url = editor_url
      end

      # The Rack entry point.
      def call(env)
        return script if env['PATH_INFO'] == PATH

        status, headers, body = response = @app.call(env)
        return response unless html?(status, headers, body)

        chunks = read_body(body)
        html = chunks.map(&:b).join
        position = body_end(html)
        return [status, headers, chunks] unless position

        html.insert(position, tag(env).b).force_encoding(chunks.first.encoding)
        [status, with_length(headers, html.bytesize), [html]]
      end

      private
        def script
          headers = { 'content-type' => 'text/javascript; charset=utf-8', 'content-length' => SCRIPT.bytesize.to_s,
                      'cache-control' => 'private, max-age=31536000, immutable' }
          [200, headers, [SCRIPT]]
        end

        def html?(status, headers, body)
          status >= 200 && !SKIPPED_STATUSES.include?(status) &&
            header(headers, 'content-type')&.last&.include?('text/html') &&
            !header(headers, 'content-encoding') && !header(headers, 'transfer-encoding') &&
            body.respond_to?(:to_ary) # never drain a stream
        end

        # Where the last end tag of a body starts in the binary +html+; nil without one,
        # or when it is hard to tell.
        def body_end(html)
          position = nil
          html.scan(MARKUP) do
            markup = $~
            return if markup[:text]&.match?(/\A(?:svg|math)\z/i) && unclear?(markup[0])

            position = markup.begin(:end) || position
          end
          position
        end

        def unclear?(svg)
          svg.match?(LEFT_OPEN) || (svg.match?(HOLDS_HTML) && svg.match?(EMPTY))
        end

        # Header names are lowercase since Rack 3 only.
        def header(headers, name)
          headers.find { |key, _| key.casecmp?(name) }
        end

        # Per Rack spec the original body must be closed once consumed.
        def read_body(body)
          body.to_ary
        ensure
          body.close if body.respond_to?(:close)
        end

        def with_length(headers, length)
          name, = header(headers, 'content-length')
          return headers unless name

          headers = headers.dup if headers.frozen? # legal before Rack 3
          headers[name] = length.to_s
          headers
        end

        def tag(env)
          request = ActionDispatch::Request.new(env)
          attributes = { src: "#{request.script_name}#{PATH}", nonce: request.content_security_policy_nonce, 'data-editor-url': @editor_url }
          Render.new.tap { |renderer| renderer.script(**attributes) }.current_output
        end
    end
  end
end
