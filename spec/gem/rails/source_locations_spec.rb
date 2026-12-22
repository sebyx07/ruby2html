# frozen_string_literal: true

require 'rails_helper'
require 'open3'
require_relative 'support/template_rendering'
require_relative '../../../lib/gem/ruby2html/source_locations'

RSpec.describe Ruby2html::SourceLocations do
  compiler = Ruby2html::RailsComponents::TemplateCompiler
  path = 'app/views/posts/show.html.rb'

  describe 'the attribute the compiler adds' do
    # The page of a template compiled with a source path.
    define_method(:page) do |source, source_path: path, **locals|
      renderer = Ruby2html::Render.new
      code = compiler.compile(source, locals.keys, source_path:).source
      view = Object.new
      view.define_singleton_method(:capture) { |&block| block.call }
      view.singleton_class.class_eval("def page(__r2h_renderer#{locals.keys.map { |name| ", #{name}:" }.join})\n#{code}\nend", __FILE__, __LINE__)
      view.page(renderer, **locals)
      renderer.current_output
    end

    def at(line) = %( data-r2h-source="app/views/posts/show.html.rb:#{line}")

    it 'says which line wrote a tag, whatever the shape of the call' do
      source = <<~RUBY
        # locals: (text:)
        div do
          h1 'Title', class: 'big'
          p text
          br
        end

        a 'Home',
          href: text,
          id: 'home'
        turbo_frame { text }
        custom_element 'my-card', text
      RUBY
      expect(page(source, text: 'a&b')).to eq(
        "<div#{at(2)}><h1 class=\"big\"#{at(3)}>Title</h1><p#{at(4)}>a&amp;b</p><br#{at(5)} /></div>" \
        "<a href=\"a&amp;b\" id=\"home\"#{at(8)}>Home</a><turbo-frame#{at(11)}>a&amp;b</turbo-frame><my-card#{at(12)}>a&amp;b</my-card>"
      )
    end

    {
      "div(**x, id: 1) { plain 'y' }" => '<div class="c" id="1"%s>y</div>',
      'div(id: 1, **x)' => '<div id="1" class="c"%s></div>',
      'div(*[1])' => '<div%s>1</div>', 'div *[1]' => '<div%s>1</div>', 'div(*[1], id: 2)' => '<div id="2"%s>1</div>',
      'div(&:nil?)' => nil, 'div(&-> { 1 })' => '<div%s>1</div>', 'div &-> { 1 }' => '<div%s>1</div>', 'div(2, &-> { 1 })' => '<div%s>1</div>',
      'div(id: 3, &-> { 1 })' => '<div id="3"%s>1</div>', 'div(x.size, id: 1) { 2 }' => '<div id="1"%s>2</div>',
      'br(x) { 1 }' => '<br%s />', 'br { 1 }' => '<br%s />', 'br() { 1 }' => '<br%s />', 'br x.fetch :class' => '<br%s />',
      "div 'a' => 1, \"b\#{1}\": 2" => '<div a="1" b1="2"%s></div>', "p <<~T,\n  text\nT\n  id: 1" => "<p id=\"1\"%s>text\n</p>",
      'svg(width: 1) { |s| s.g }' => '<svg width="1"%s><g></g></svg>', 'svg { |s| s.g }' => '<svg%s><g></g></svg>',
      "custom_element x[:class], 'y'" => '<c%s>y</c>', "capture { b 'y' }" => '<b%s>y</b>', 'span(**{})' => '<span%s></span>',
      "plain 'a'\ncomponent '<i>'\nhtml_comment 'c'\ndoctype" => 'a<i><!-- c --><!DOCTYPE html>'
    }.each do |source, html|
      next unless html

      it "is added to #{source.inspect}" do
        expect(page(source, x: { class: 'c' })).to eq(format(html, at(1)))
      end
    end

    it 'gives way to the attribute of the template' do
      own = '<p data-r2h-source="mine"></p>'
      ["p 'data-r2h-source': 'mine'", "p 'data-r2h-source' => x", "p data: { r2h_source: 'mine' }", "p(**{ 'data-r2h-source': x })",
       "p(**{ data: { 'r2h-source' => x } })"].each { |source| expect(page(source, x: 'mine')).to eq(own), source }
      expect(page("p 'data-r2h-source': nil")).to eq('<p></p>')
      # A Hash only the render knows: the browser keeps the first of two.
      expect(page('p data: x', x: { r2h_source: 'mine' })).to start_with('<p data-r2h-source="mine" ')
    end

    it 'escapes the path' do
      expect(page('br', source_path: %(app/a "b" & 'c'.rb))).to eq('<br data-r2h-source="app/a &quot;b&quot; &amp; &#39;c&#39;.rb:1" />')
    end

    it 'changes neither the page nor its line numbers otherwise' do
      source = "div(class: 'a',\n    id: x) do\n  li(*[1])\n  p(**{ b: 1 }) { __LINE__ }\nend\nplain __LINE__\nli defined?(b(1)), title: (defined? p(*[1]))"
      stamped = page(source, x: 1)
      expect(stamped.scan(/show.html.rb:(\d+)/).flatten).to eq(%w[1 3 4 7])
      expect(stamped.gsub(/ data-r2h-source="[^"]*"/, '')).to eq(page(source, source_path: nil, x: 1))
    end

    it 'is not in the compiled source without a path' do
      source = "div(class: 'a') { p title }\nli(*[1])"
      expect(compiler.compile(source, source_path: nil).source).to eq(compiler.compile(source).source)
      expect(compiler.compile(source).source).not_to include('source')
    end
  end

  # What the Railtie does when the option is on, undone after the example.
  def with_source_locations(root:)
    previous = Ruby2html::TemplateHandler.source_locator
    Ruby2html::TemplateHandler.source_locator = described_class.locator(root)
    yield
  ensure
    Ruby2html::TemplateHandler.source_locator = previous
  end

  describe 'the templates it applies to' do
    include TemplateRendering

    def template(identifier)
      ActionView::Template.new("p 'x'", identifier, Ruby2html::TemplateHandler, locals: [], format: :html)
    end

    def render(identifier) = template(identifier).render(ActionView::Base.with_empty_template_cache.empty, {})

    it 'stamps those below the app root, relative to it' do
      with_source_locations(root: '/srv/app') do
        expect(render('/srv/app/app/views/x.html.rb')).to eq('<p data-r2h-source="app/views/x.html.rb:1">x</p>')
        ['/srv/application/x.html.rb', '/gems/engine/app/views/x.html.rb', 'inline template', 'spec/x.html.rb', '/srv/app/../x.html.rb'].each do |identifier|
          expect(render(identifier)).to eq('<p>x</p>'), identifier
        end
      end
      expect(render('/srv/app/app/views/x.html.rb')).to eq('<p>x</p>')
    end

    it 'stamps ViewComponent templates' do
      component = Struct.new(:identifier, :format).new('/srv/app/app/components/x.html.rb', :html)
      with_source_locations(root: '/srv/app') do
        expect(Ruby2html::TemplateHandler.call(component, 'hr')).to include('app/components/x.html.rb:1')
      end
    end
  end

  describe described_class::Middleware do
    let(:page) { '<html><body><p>é</p></body></html>' }
    let(:headers) { { 'Content-Type' => 'text/html; charset=utf-8' } }

    def call(body, headers, status: 200, env: {})
      described_class.new(->(_env) { [status, headers, body] }, 'x://%{path}:%{line}').call(Rack::MockRequest.env_for('/', env))
    end

    it 'adds the script before the end of the body and corrects the length' do
      _, headers, body = call(['<html><body><script>"</body>"</script>', '<p>é</p></BODY ></html>'], self.headers.merge('Content-Length' => '9'))
      html = body.join
      expect(html).to match(%r{<p>é</p><script src="/__ruby2html/source_locations-\h+\.js" data-editor-url="x://%{path}:%{line}"></script></BODY ></html>\z})
      expect(html.scan('<script src').size).to eq(1)
      expect(headers).to eq('Content-Type' => 'text/html; charset=utf-8', 'Content-Length' => html.bytesize.to_s)
    end

    it 'takes only the end tag of the body for one, not text that looks like it' do
      text = ['<textarea></body></textarea>', '<TEXTAREA rows=1></body></TextArea >', '<!-- </body> -->', "<script>'</body>'</script>", '<style>/*</body>*/</style>',
              '<title></body></title>', %(<iframe srcdoc="<body>x</body>"></iframe>), "<p title='</body>'>", '<p title = "it\'s </body>">']
      left_open = ['<textarea>1 </body>', '<!-- </body>']
      (text + left_open).each { |html| expect(call(["<turbo-frame>#{html}"], headers).last).to eq(["<turbo-frame>#{html}"]) }
      text.each do |html|
        page = call(["<body>#{html}", "</body></html>#{html}"], headers).last.join
        expect(page.sub(%r{<script src=[^>]*></script>(?=</body></html>)}, '')).to eq("<body>#{html}</body></html>#{html}"), html
      end
    end

    it 'finds the end tag after an element without content in an <svg>' do
      ['<svg><title/></svg>', '<svg><title>a</title><foreignObject><p>a</p></foreignObject></svg>', '<svg><style /><script href="x"/></svg>', '<svg><title>a</title><g/></svg>', '<svg/>', '<math><style/></math>'].each do |html|
        expect(call(["<body>#{html}</body>"], headers).last.join).to match(%r{\A<body>#{Regexp.escape(html)}<script src=[^>]*></script></body>\z}), html
      end
      # An element of HTML in it may hold what looks like the end of the <svg>.
      ['<foreignObject><textarea></svg></body></textarea></foreignObject>', '<desc><style></svg></body></style></desc>', '<foreignObject><title/></svg></body></title></foreignObject>',
       '<desc><textarea title="/>"></svg></body></textarea></desc>', '<foreignObject><TEXTAREA></svg></body></textarea></foreignObject>',
       '<p><script>"</svg></body>"</script>'].each { |inside| expect(call(["<body><svg>#{inside}</svg>"], headers).last).to eq(["<body><svg>#{inside}</svg>"]) }
      # Only there: elsewhere browsers ignore the slash. An <svg> left open could hold anything.
      ['<textarea/></body>', '<body><script />const text = "</body>";</script>', '<title/></body>', '<svg><title/></body>'].each { |html| expect(call([html], headers).last).to eq([html]) }
    end

    it 'finds the end tag after markup a browser forgives' do
      ['<p title="a>', '<p a=\'">b</p>', '< b', '<!doctype html>', '<3 <a href=x>', "it's", '<textareas>'].each do |html|
        expect(call(["<body>#{html}</body>"], headers).last.join).to match(%r{<script src=[^>]*></script></body>\z}), html
      end
    end

    it 'serves the script it links to, below the path the app is mounted at' do
      src = call([page], headers, env: { 'SCRIPT_NAME' => '/blog' }).last.join[/src="([^"]+)"/, 1]
      expect(src).to start_with('/blog/__ruby2html/')
      status, headers, body = described_class.new(->(_env) { raise 'reached the app' }, 'x').call(Rack::MockRequest.env_for(src.delete_prefix('/blog')))
      expect([status, headers['content-type'], headers['content-length']]).to eq([200, 'text/javascript; charset=utf-8', body.join.bytesize.to_s])
      expect(body.join).not_to match(/eval|innerHTML|outerHTML|insertAdjacentHTML|document\.write|new Function/)
    end

    it 'carries the nonce of the content security policy, once per request' do
      nonces = ('a'..'z').each
      env = { 'action_dispatch.content_security_policy_nonce_generator' => ->(_request) { "#{nonces.next}\"" } }
      expect(call([page], headers, env:).last.join).to include(' nonce="a&quot;"')
      env['action_dispatch.content_security_policy_nonce'] = 'view'
      expect(call([page], headers, env:).last.join).to include(' nonce="view"')
      expect(call([page], headers).last.join).not_to include('nonce')
    end

    it 'closes the body it replaces' do
      body = Class.new(Array) { attr_reader :closed; def close = @closed = true }.new([page])
      call(body, headers)
      expect(body.closed).to be(true)
    end

    it 'leaves every other response alone' do
      stream = Enumerator.new { |yielder| yielder << page }
      [
        [[page], { 'content-type' => 'application/json' }], [[page], {}], [stream, headers],
        [[page], headers.merge('Content-Encoding' => 'gzip')], [[page], headers.merge('transfer-encoding' => 'chunked')],
        [['<turbo-frame id="a"></turbo-frame>'], headers], [[], headers]
      ].each do |body, response_headers|
        status, returned_headers, returned_body = call(body, response_headers)
        expect([status, returned_headers]).to eq([200, response_headers])
        expect(returned_body.equal?(body) || returned_body == body.to_a).to be(true)
      end
      [204, 206, 304, 101].each { |status| expect(call([page], headers, status:).last).to eq([page]) }
    end

    it 'survives bytes that are not UTF-8' do
      expect(call(["<body>\xFF".b, 'é</body>'], headers).last.join.b).to start_with("<body>\xFFé<script".b)
    end
  end

  describe '.editor_url' do
    def editor_url(configured = nil, root: '/srv/my app') = described_class.editor_url(root, configured)

    def with_rails_editor(name)
      skip 'this Rails has no ActiveSupport::Editor' unless defined?(ActiveSupport::Editor)
      allow(ActiveSupport::Editor).to receive(:current).and_return(name && ActiveSupport::Editor.find(name))
    end

    it "is the configured one, else Rails' editor, else VS Code" do
      expect(editor_url('idea://open?file=%{path}&line=%{line}')).to eq('idea://open?file=/srv/my%20app/%{path}&line=%{line}')
      with_rails_editor('rubymine')
      expect(editor_url).to eq('x-mine://open?file=/srv/my%20app/%{path}&line=%{line}')
      with_rails_editor('cursor') # whose pattern formats the line as a Float
      expect(editor_url).to eq('cursor://file//srv/my%20app/%{path}:%{line}')
      with_rails_editor(nil)
      expect(editor_url).to eq('vscode://file//srv/my%20app/%{path}:%{line}')
    end

    it 'refuses a pattern without a place for the path and the line' do
      ['vscode://file/%s:%d', 'x://%{path}', 'x://%{line}'].each do |pattern|
        expect { editor_url(pattern) }.to raise_error(Ruby2html::Error, /config\.ruby2html\.editor_url/)
      end
    end
  end

  # Each boots an app of its own: the option acts at boot.
  describe 'the Railtie option' do
    app = <<~'RUBY'
      require 'action_controller/railtie'
      require 'action_mailer/railtie'
      require 'tmpdir'
      require File.join(ARGV[0], 'lib/gem/ruby2html')

      root = File.realpath(Dir.mktmpdir)
      at_exit { FileUtils.rm_rf(root) }
      write = ->(name, text) { FileUtils.mkdir_p(File.dirname("#{root}/#{name}")); File.write("#{root}/#{name}", text) }
      write['app/views/pages/show.html.rb', "body do\n  cache('k') { p 'x' }\nend"]
      write['config/initializers/late.rb', ARGV[2].to_s]
      Object.const_set(:App, Class.new(Rails::Application) do
        config.root = root
        config.eager_load = false
        config.logger = Logger.new(nil)
        config.secret_key_base = 'x' * 64
        config.hosts.clear
        config.consider_all_requests_local = true
        config.action_controller.perform_caching = true
        config.cache_store = :file_store, ARGV[3] if ARGV[3]
        class_eval(ARGV[1])
      end)
      App.initialize!
      class PagesController < ActionController::Base
        def show = (render if stale?(etag: 'page'))
      end
      App.routes.draw { root 'pages#show' }
      response = Rack::MockRequest.new(App).get('/')
      puts response.status, response.headers['etag'], response.body
    RUBY

    define_method(:boot) do |config, env: 'development', late: '', store: nil|
      arguments = [Rails.root.to_s, config, late, *store]
      Open3.capture3({ 'RAILS_ENV' => env, 'RAILS_EDITOR' => 'none' }, RbConfig.ruby, '-W0', '-e', app, *arguments)
    end

    let(:on) { 'config.ruby2html.source_locations = true' }

    it 'is off by default, and keeps cached pages of both kinds apart when switched' do
      Dir.mktmpdir do |store|
        outputs = ['', on, '', on].map { |config| boot(config, store:) }
        expect(outputs.map(&:last)).to all(be_success), outputs.map { |_, error, _| error }.join
        off, stamped, off_again, stamped_again = outputs.map { |output, *| output.gsub(%r{(?<=vscode://file/).*?(?=/%\{path\})}, 'root').lines(chomp: true) }
        expect(off.last).to eq('<body><p>x</p></body>')
        expect(stamped.last).to start_with('<body data-r2h-source="app/views/pages/show.html.rb:1"><p data-r2h-source="app/views/pages/show.html.rb:2">x</p><script src=')
        expect([off_again, stamped_again]).to eq([off, stamped])
        expect(stamped[1]).not_to eq(off[1]) # the ETag, or a browser keeps the page of before
      end
    end

    it 'refuses to boot in production, and where error pages are not shown' do
      [
        [on, { env: 'production' }], ['', { env: 'production', late: "Rails.application.#{on}" }],
        ["#{on}; config.consider_all_requests_local = false", {}]
      ].map { |config, options| Thread.new { boot(config, **options) } }.map(&:value).each do |output, error, status|
        expect(status).not_to be_success
        expect(output).to eq('')
        expect(error).to include('Ruby2html::Error', 'config.ruby2html.source_locations', 'development.rb')
      end
    end
  end
end
