# frozen_string_literal: true

module Ruby2html
  # Click-to-source, for development:
  #
  #   # config/environments/development.rb
  #   config.ruby2html.source_locations = true
  #
  # Every tag of a compiled .html.rb template below the app root then says
  # where it was written (data-r2h-source="app/views/posts/show.html.rb:12").
  # In the browser, hold Alt and point at an element to see that line, and
  # click to open it in your editor: config.ruby2html.editor_url
  # ('idea://open?file=%{path}&line=%{line}'), else the RAILS_EDITOR that Rails
  # knows (8.1 and later), else VS Code.
  #
  # The attribute shows file names to whoever can load the page, so an app with
  # the option on does not boot in production, nor where
  # config.consider_all_requests_local is false.
  #
  # Nothing here is loaded while the option is off. The attribute is added by
  # RailsComponents::TemplateCompiler; not to what is written by an SVG builder,
  # a Rails helper, a component class or a template without Prism, for which the
  # browser finds the closest tag around it.
  module SourceLocations
    ATTRIBUTE = :'data-r2h-source'
    CACHE_KEY = 'ruby2html-source-locations'
    VS_CODE = 'vscode://file/%{path}:%{line}'

    autoload :Middleware, File.expand_path('source_locations/middleware', __dir__)

    class << self
      # What the option does to an app that is booting.
      def enable(app)
        refuse('in production') if Rails.env.production?
        refuse('with config.consider_all_requests_local off') unless app.config.consider_all_requests_local

        root = app.root.to_s
        TemplateHandler.source_locator = locator(root)
        separate_caches
        app.config.middleware.use(Middleware, editor_url(root, app.config.ruby2html.editor_url))
      end

      # Template => its path below +root+, or nil: a gem's templates and
      # `render inline:` are not the app's files.
      def locator(root)
        lambda do |template|
          path = template.identifier.to_s
          relative = path.delete_prefix("#{root}/")
          relative unless relative == path || relative.split('/').include?('..')
        end
      end

      # +attributes+ with the source added, last: where the attributes of a tag
      # name it twice, which only a data: Hash can do, browsers keep the first.
      # The template's own wins, nil included. (`**{}` passes no attributes.)
      def stamp(source, attributes = {})
        set = attributes.any? do |name, value|
          name = name.to_s
          name == ATTRIBUTE.name || (name == 'data' && Hash === value && value.any? { |key, _| key.to_s.tr('_', '-') == 'r2h-source' })
        end
        set ? attributes : attributes.merge(ATTRIBUTE => source)
      end

      # The URL that opens a file below +root+ in the editor, with %{path}
      # (relative to it) and %{line} for the browser to fill in.
      def editor_url(root, configured)
        url = configured || rails_editor_url || VS_CODE
        unless url.include?('%{path}') && url.include?('%{line}')
          raise Error, "config.ruby2html.editor_url must have a %{path} and a %{line}, as in #{VS_CODE.inspect}: #{url.inspect}"
        end

        url.sub('%{path}') { "#{root.gsub(%r{[^/:]+}) { |segment| ERB::Util.url_encode(segment) }}/%{path}" }
      end

      private
        def refuse(where)
          raise Error, "config.ruby2html.source_locations can't be on #{where}: it shows your file names to every visitor. " \
                       'Set it in config/environments/development.rb only.'
        end

        # A page or fragment cached with the option on must not be served with
        # it off, nor the other way round. Keys that skip the template digest
        # are kept apart too.
        def separate_caches
          ActiveSupport.on_load(:action_controller_base) do
            fragment_cache_key CACHE_KEY
            etag { CACHE_KEY }
          end
          ActiveSupport.on_load(:action_mailer) { fragment_cache_key CACHE_KEY }
        end

        # Rails only fills its pattern in, so give it the placeholders. The line
        # has to be a number, and Rails 8.1's pattern for Cursor makes it a Float.
        def rails_editor_url
          editor = ActiveSupport::Editor.current if defined?(ActiveSupport::Editor)
          editor&.url_for('%{path}', 987_654_321)&.sub(/987654321(\.0+)?/, '%{line}')
        end
    end
  end
end
