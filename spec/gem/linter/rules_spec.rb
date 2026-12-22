# frozen_string_literal: true

require_relative '../linter_spec_helper'

# Each rule with code it must find (`»` marks the place) and code it must leave
# alone. The clean examples are checked with every rule.
LinterSpecHelper.describe Ruby2html::Linter::Rules do
  component = lambda do |body, head = ''|
    "class CardComponent < Ruby2html::Component\n  #{head}\n  def view_template\n    #{body}\n  end\nend\n"
  end
  view_component = lambda do |body, head = ''|
    "class CardComponent < ApplicationComponent\n  #{head}\n  def call = html { #{body} }\nend\n"
  end

  def self.finds(rule, *examples, path: LinterSpecHelper::TEMPLATE)
    examples.each { |source| it("#{rule} finds #{source.inspect}") { expect_offenses(rule, source, path: path) } }
  end

  def self.accepts(*examples, path: LinterSpecHelper::TEMPLATE)
    examples.each { |source| it("accepts #{source.inspect}") { expect_clean(source, path: path) } }
  end

  describe 'lost-output' do
    finds 'lost-output',
          "»t('.title')",
          "h1 'x'\n»t '.title'\np 'y'",
          "»content_tag :span, 'x'",
          "»content_tag(:div) { p 'x' }",
          "tag.»span 'x'",
          "»raw '<b>x</b>'",
          '»number_to_currency 5',
          "'<hr>'.»html_safe",
          'if @a then »csrf_meta_tags end',
          "@a && »t('.title')",
          "@a ? »t('.a') : p('x')",
          "case @a\nwhen 1 then »t('.a')\nelse »t('.b')\nend",
          "begin\n  »t('.a')\nrescue KeyError\n  »t('.b')\nensure\n  »t('.c')\nend",
          "div { strong 'Total'; »number_to_currency @total }",
          "div { if @bold then strong 'Total' else b 'Total' end; »number_to_currency @total }",
          '@items.each { |item| »number_to_currency item }',
          'ul { @items.map { |item| »t(item) } }',
          "link_to('/') { image_tag 'a.png', alt: ''; »t('.home') }",
          "form_with(url: '/') { |f| f.label :name; »t('.hint') }",
          '»yield',
          '»yield :sidebar',
          '»content_for :sidebar',
          '»capture { p 1 }',
          '»content',
          "»turbo_frame_tag('list') { p 1 }",
          "I18n.»t('title')",
          "self.»t('.title')",
          "self.»link_to 'Home', '/'",
          "div { h2 'x'; @date.»strftime('%F') }",
          "div { h2 'x'; @item.»[](:name) }",
          "Ruby2html::Render.new { »t('.x') }"
    finds 'lost-output',
          component.call("»t('.x')"),
          component.call("helpers.»t('.x')"),
          component.call("helpers.»link_to 'x', '/'"),
          component.call("helpers.»render 'x'"),
          view_component.call("div { h2 'x'; »t('.more') }"),
          view_component.call('»content'),
          "class CardComponent < Ruby2html::Component\n  def row\n    »t('.a')\n    t('.b')\n  end\nend",
          path: LinterSpecHelper::COMPONENT
    # The block may get to its last value without having written: that is the content then.
    accepts "div { strong 'Total' if @bold; number_to_currency @total }",
            "ul { @items.each { |item| li item }; t('.none') }",
            "div { content_for(:x) { p 'x' }; t('.x') }"
    accepts "h1 t('.title')",
            "td { t('.title') }",
            "td { @a ? t('.a') : t('.b') }",
            "plain content_tag(:em, 'x')",
            "p { plain t('.x') }",
            "link_to 'Home', '/'\nbutton_to 'Go', '/'\nimage_tag 'x.png', alt: ''\nrender 'nav'",
            "link_to('/') { t('.home') }",
            "content_for(:sidebar) { nav 'x' }\ncontent_for :title, 'x'\nprovide :title, t('.title')",
            "plain content_for(:sidebar)\nplain yield",
            "cache(@post) { p 'x' }",
            "form_with(url: '/') { |f| f.label :name; f.text_field :name }",
            "name = t('.name')\np name",
            "names = @items.map { |item| t(item) }\np names.join(', ')",
            'plain safe_join(@items.map { |item| t(item) })',
            '@items.each { |item| next if item.nil?; li item }',
            "@counter.increment!\ncycle('a', 'b')",
            'def label_for(x) = t(x)'
    accepts component.call('content'),
            component.call("t('.x')", 'def t(key) = plain(key)'),
            view_component.call("highlight 'x'", 'def highlight(text) = mark(text)'),
            "class CardComponent < Ruby2html::Component\n  def title_text\n    t('.a')\n  end\nend",
            "class CardComponent < ApplicationComponent\n  def heading\n    t('.a')\n    nil\n  end\nend",
            path: LinterSpecHelper::COMPONENT

    it 'suggests the tag method for content_tag and tag.name' do
      expect(lint("content_tag :span, 'x'").first.hint).to include('`span ...`')
      expect(lint("tag.turbo_frame 'x'").first.hint).to include('`turbo_frame ...`')
    end

    it 'leaves out the helpers given as output helpers' do
      expect_clean("turbo_frame_tag('x') { p 1 }", output_helpers: %w[turbo_frame_tag])
    end

    it 'takes a call of an output helper as output' do
      expect_offenses('lost-text', "div { icon :x; »'text' }", output_helpers: [:icon])
      expect_clean("div { icon :x; 'text' }")
    end
  end

  describe 'lost-text' do
    finds 'lost-text',
          "div { h2 'x'; »'suffix' }",
          "div { »'prefix'; h2 'x' }",
          "»'text'",
          "»\"Hello \#{@name}\"",
          "div do\n  h2 'x'\n  »@name\nend",
          "div { h2 'x'; »:sym }",
          "div { h2 'x'; »42 }",
          "div { link_to 'x', '/'; »'suffix' }",
          "div { if @a then h2 'x'; »'suffix' end }",
          "div { h2 'x'; @a ? »'yes' : »'no' }",
          "name = 'x'\n»name",
          "@users.each { |user| li { strong 'Name'; »user.name } }",
          "li { strong 'Name'; »@user.name }",
          "ul { @items.map { |item| »\"\#{item}\" } }",
          "form_with(url: '/') { |f| div { f.label :name; »'*' } }",
          "span { span 'x'; »\"é\"; »'y' }"
    finds 'lost-text', view_component.call('»"text"'), component.call("»'text'"), path: LinterSpecHelper::COMPONENT
    # On every path something was written: nothing is left of the last value.
    finds 'lost-text',
          "div { if @a then b 'x' else i 'x' end; »'y' }",
          "div { if @a then b 'x' elsif @b then i 'x' else u 'x' end; »'y' }",
          "div { case @a when 1 then b 'x' else i 'x' end; »'y' }",
          "div { if @a then b 'x' else next 'z' end; »'y' }",
          "div { begin; b 'x'; rescue KeyError; i 'x'; end; »'y' }",
          "div { begin; foo; ensure; b 'x'; end; »'y' }",
          "div { b('x') && foo; »'y' }",
          "div { plain 'x'; »'y' }",
          "div { plain \"\#{@a}: \"; »'y' }",
          "div { cache(@a) { b 'x' }; »'y' }"
    accepts "div { b 'x' if @show; 'fallback' }",
            "div { b 'x' unless @show; 'fallback' }",
            "div { @show && b('x'); 'fallback' }",
            "div { @show ? b('x') : nil; 'fallback' }",
            "div { case @a when 1 then b 'x' when 2 then i 'x' end; 'fallback' }",
            "div { if @a then b 'x' elsif @b then i 'x' end; 'fallback' }",
            "div { begin; b @x.fetch(:a); rescue KeyError; nil; end; 'fallback' }",
            "div { b 'x' while more?; 'fallback' }",
            "ul { @items.each { |item| li item }; 'none' }",
            "div { cache(@a) { b 'x' if @show }; 'fallback' }",
            "div { plain @note; 'none' }",
            "div { render @posts; 'none' }",
            "div { render 'flash'; 'none' }",
            'div { b @a if @a; @b }',
            '@users.each { |user| li { b user.name if user.admin?; user.name } }'
    accepts component.call("div { content; 'fallback' }"), path: LinterSpecHelper::COMPONENT

    it 'is right about what the renderer does with a value after a write that may not happen' do
      html = ->(&block) { Ruby2html::Render.new(&block).render }
      expect(html.call { div { b 'x' if false; 'y' } }).to eq('<div>y</div>')
      expect(html.call { div { [].each { |item| li item }; 'y' } }).to eq('<div>y</div>')
      expect(html.call { div { plain nil; 'y' } }).to eq('<div>y</div>')
      expect(html.call { div { b 'x'; 'y' } }).to eq('<div><b>x</b></div>')
    end

    accepts "td { 'x' }",
            "td { @a ? 'yes' : 'no' }",
            'td { @user.name }',
            'td { name = @user.name; name.upcase }',
            "li { strong 'Name'; plain @user.name }",
            "text = if @a then 'yes' else 'no' end\np text",
            'ul { @items.each { |item| li item } }',
            "div { h2 'x'; @chart.render }",
            "div { h2 'x'; @page.render_footer }",
            "div { h2 'x'; @tabs.each { |tab| li { i 'x'; tab.call } } }",
            "div { h2 'x'; nil }",
            'div { total = 0; @items.each { |item| total += item }; total }',
            "form_with(url: '/') { |f| div { f.label :name; f.text_field :name; f.submit } }",
            "svg { |s| s.path d: 'M0 0'; s.g { s.circle r: 1 } }",
            "form_with(url: '/') { _1.label :name; _1.submit }"

    it 'only warns about a method call, which might do something' do
      expect(lint("li { strong 'x'; @user.name }").map(&:severity)).to eq([:warning])
      expect(lint("li { strong 'x'; 'y' }").map(&:severity)).to eq([:error])
    end
  end

  describe 'output-as-argument' do
    finds 'output-as-argument',
          "li »a('Home', href: '/')",
          "li »link_to('Home', '/')",
          "div(»span('a'))",
          "link_to »image_tag('x.png', alt: ''), '/'",
          "p \"Hello \#{»strong('x')}\"",
          "plain \"Hello \#{»strong('x')}\"",
          "div title: »span('x')",
          "div(@a ? »span('x') : 'y')",
          "plain safe_join([»link_to('a', '/'), »link_to('b', '/')])",
          "plain content_tag(:p, »link_to('a', '/'))",
          "td »render('x')"
    finds 'output-as-argument', "svg { |s| s.g »link_to('a', '/') }", "svg { |s| s.g s.»path(d: 'M0 0') }",
          "form_with(url: '/') { |f| div f.»label(:name), class: 'field' }",
          "form_with(url: '/') { |f| f.fields_for(:a) { |g| li g.»label(:b) } }"
    # What these yield returns its markup, unlike a form builder.
    accepts "form_with(url: '/') { |f| f.collection_check_boxes(:a, @b, :c, :d) { |b| li b.check_box } }",
            "form_with(url: '/') { |f| f.collection_radio_buttons(:a, @b, :c, :d) { |f| p { plain f.radio_button; plain f.label } } }",
            "form_with(url: '/') { |f| f.collection_check_boxes(:a, @b, :c, :d) { |b| b.label { b.check_box + b.text } } }"
    accepts "form_with(url: '/') { |f| p f.object_name; p f.object.name; p f.rating_text(:stars); x = f.label(:a) }",
            'items.each { |f| p f.label(:x) }'
    accepts "li { a 'Home', href: '/' }", "li { link_to 'Home', '/' }", "li content_tag(:b, 'x')", "link_to('/') { image_tag 'x.png', alt: '' }"
    accepts component.call("li helpers.link_to('x', '/')"), path: LinterSpecHelper::COMPONENT
  end

  describe 'tag-shadows-method' do
    finds 'tag-shadows-method',
          'h1 »title',
          "h1 \"Hello \#{»title}\"",
          'p »time.strftime("%F")',
          'td { »label }',
          "a 'x', href: »link",
          'if »summary then p 1 end',
          'x = »data',
          '»data.each { |row| p row }',
          'div »br',
          "# locals: (size:)\nh1 »title"
    finds 'tag-shadows-method',
          component.call('h1 »title'),
          view_component.call('h1 »title', 'attr_reader :title'),
          view_component.call('div { »header }', 'renders_one :header'),
          view_component.call('div { »footer; p 1 }', "def footer = 'x'"),
          'Render.new(ctx) { h1 »title }',
          path: LinterSpecHelper::COMPONENT
    accepts "title = 'x'\nh1 title",
            "# locals: (title:, label: 'x')\nh1 title\np label",
            '@posts.each { |title| h2 title }',
            'h1 page_title',
            'h1 @post.title',
            'tr { td; td }',
            'div { br; hr }',
            'h1 self.title',
            "head { title 'x' }",
            "div(role: 'main') { header { h1 'x' }; main }"
    accepts component.call('h1 title', 'attr_reader :title'),
            component.call('h1 title', 'delegate :title, to: :@post'),
            component.call('h1 title', 'def title = @title'),
            component.call('h1 title', 'include Titled'),
            view_component.call('div { component.header }', 'renders_one :header'),
            view_component.call('div { header }'),
            path: LinterSpecHelper::COMPONENT

    it 'stays silent in a partial, which may be given any local' do
      expect_clean('h1 title', path: 'app/views/posts/_post.html.rb')
      expect_offenses('tag-shadows-method', "# locals: (post:)\nh1 »title", path: 'app/views/posts/_post.html.rb')
    end

    it 'says how to reach the method, also a helper of Rails' do
      expect(lint("plain turbo_stream.remove('x')").first.hint)
        .to eq('call the method as `self.turbo_stream`, or declare the local: `# locals: (turbo_stream:)`')
      expect_clean("plain self.turbo_stream.remove('x')")
    end

    it 'is a warning in a template, which may be given locals too' do
      expect(lint('h1 title').map(&:severity)).to eq([:warning])
      expect(lint('Render.new { h1 title }', path: 'x.rb').map(&:severity)).to eq([:error])
    end
  end

  describe 'positional-arguments' do
    finds 'positional-arguments', "div 'a', »'b'", "div 'a', »'b', 'c'", "plain 'a', »'b'", "div(»{ class: 'x' })", "div 'a', »{ class: 'x' }", "br 'a', »'b'"
    finds 'positional-arguments', component.call("button 'a', »'b'"), path: LinterSpecHelper::COMPONENT
    accepts "div 'a', class: 'b'", 'div(*args)', "div('a', *rest)", "div('a', **options)", "@builder.div 'a', 'b'"
    accepts component.call("button 'a', 'b'", 'def button(text, url) = a(text, href: url)'),
            "class Base < Ruby2html::Component\n  def button(text, url) = a(text, href: url)\nend\n" \
            "class Card < Base\n  def view_template = button('a', '/')\nend",
            path: LinterSpecHelper::COMPONENT
  end

  describe 'content-and-block' do
    finds 'content-and-block', "div(»'x') { span 'y' }", "div »@text, class: 'a' do\n  span 'y'\nend"
    accepts "div(class: 'x') { span 'y' }", 'h1(@title, &block)', "div(nil) { span 'y' }"

    it 'leaves content that writes itself to output-as-argument: it needs no plain in the block' do
      expect(lint("li(link_to('a', '/')) { span 'b' }").map(&:rule)).to eq(['output-as-argument'])
    end
  end

  describe 'void-content' do
    finds 'void-content', "input »'Name'", 'br »@x', "»img(src: 'x', alt: '') { span 'y' }", 'hr »nil.to_s', '»br(&@block)'
    accepts "input type: 'text'", 'br', 'br nil', 'br(&nil)', 'col span: 2', 'input(*args)'
    accepts component.call("link 'x'", 'def link(text) = a(text)'), path: LinterSpecHelper::COMPONENT
  end

  describe 'self-tag' do
    finds 'self-tag',
          "»self.div 'x'",
          "»self.div { p 'x' }",
          "p 'x'\nif @a then »self.label(:post, :title) end",
          "div { p 'x'; »self.label(:post, :title) }",
          '@items.each { |item| »self.li item }'

    # In a template self is the view or the component: `self.label` is its own
    # method, reached that way because the bare name is a tag.
    accepts 'plain self.label(:post, :title)',
            'div class: self.style(:body)',
            "div data: { body: self.style(:body, 'x') }",
            "plain content_tag(:p, self.link_to('a', '/'))",
            "li self.link_to('a', '/')",
            "x = self.title\np x",
            "p \"\#{self.menu(:main, :top)} x\"",
            "p(self.search('a', 'b') || self.slot(:a) { 'b' })",
            "if self.input(:a, 'b') then p 'x' end",
            'td { self.label(:post, :title) }',
            'td { @a ? self.label(:post, :title) : self.meta(1) }',
            'plain self.svg({ a: 1 }, 2)',
            "plain self.math('x') { 'y' }",
            "div(id: 'a') { plain self.section('x', id: 'a') }",
            "p 'x'\nself.menu",
            "plain self.t('.intro').html_safe"

    it 'offers both things it may have been meant for' do
      expect(lint("self.div 'x'").first.hint).to eq("write `div` for the tag, or `plain self.div 'x'` for the value of a method of that name")
    end

    # There self is the renderer or a component with tag methods: `self.div` is the tag.
    in_block = view_component
    accepts component.call("self.div 'x'"), in_block.call("self.div 'x'"),
            component.call('plain self.label(:post, :title)', 'def label(a, b) = "#{a} #{b}"'),
            path: LinterSpecHelper::COMPONENT
    finds 'positional-arguments', component.call("self.div 'a', »'b'"), in_block.call("self.div 'a', »'b'"), path: LinterSpecHelper::COMPONENT
    finds 'output-as-argument',
          component.call("li self.»span('x')"), in_block.call("li self.»span('x')"),
          component.call("li self.»link_to('x', '/')"), in_block.call("li self.»link_to('x', '/')"),
          path: LinterSpecHelper::COMPONENT
    finds 'tag-shadows-method', in_block.call('h1 self.»title', 'attr_reader :title'), path: LinterSpecHelper::COMPONENT
    finds 'lost-output', component.call("self.»t('.x')"), in_block.call("self.»t('.x')"), path: LinterSpecHelper::COMPONENT
    finds 'lost-text', in_block.call("div { self.link_to 'x', '/'; »'y' }"), path: LinterSpecHelper::COMPONENT
    finds 'tag-shadows-method', 'plain Render.new { h1 self.»title }.render'
  end

  describe 'invalid-attribute-name' do
    finds 'invalid-attribute-name', "div »'x y': 1", "div »'a=b' => 1", "div data: { »'a b': 1 }", "div »'' => 1", "a »'on\"click': 1"
    accepts "div 'x-y': 1, '@click': 1, 'x-on:click.prevent': 1", "div 'x y': nil", "div style: { 'font size': 1 }", "div class: { 'btn active': @a }"
  end

  describe 'duplicate-attribute' do
    finds 'duplicate-attribute',
          "div class: 'a', »class: 'b'",
          "div 'data-id': 1, data: { »id: 2 }",
          "div aria: { label: 'x' }, »'aria-label': 'y'",
          'div data: { a: 1 }, »data: { b: 2 }',
          "div 'class' => 'a', »class: 'b'",
          "div class: 'a', »class: nil",
          "div class: 'a', »class: 'b', 'data-id': 1, data: { »id: 2 }",
          'div data: { a: 1 }, »data: { a: 2 }',
          "div 'class' => 'a', class: 'b', »class: 'c'"
    accepts "div class: 'a', id: 'b'", 'div data: { a: 1, b: { a: 2 } }', "div class: { id: @a }, id: 'x'", "div 'class' => 'a', class: nil", "div 'data-id': 1, data: { id: nil }"

    it 'proposes an Array for class alone' do
      expect(lint("div class: 'a', class: 'b'").first.hint).to eq("merge them: `class: ['a', 'b']`")
      expect(lint("div id: 'a', id: 'b'").first.hint).to eq('merge them or drop one')
    end
  end

  describe 'underscored-attribute' do
    finds 'underscored-attribute',
          "button 'X', »aria_label: 'Close'",
          'div »data_user_id: 1',
          "meta »http_equiv: 'refresh'",
          "div »hx_get: '/x'",
          "link_to 'X', '/', »aria_label: 'Close'",
          "link_to('/', »data_x: 1) { span 'x' }",
          "image_tag 'x.png', alt: '', »data_x: 1"
    accepts "button 'X', aria: { label: 'Close' }", "div 'data-user-id': 1", 'div data: { user_id: 1 }', "render 'chart', data_points: @points",
            "link_to 'X', action: 'show', data_id: 1", 'x_card data_id: 1'

    it 'suggests the nested Hash' do
      expect(lint("div aria_label: 'x'").first.hint).to include('aria: { label: ... }')
      expect(lint("meta http_equiv: 'x'").first.hint).to include("'http-equiv': ...")
    end
  end

  describe 'escaped-code' do
    finds 'escaped-code',
          "script »'if (a < b) {}'",
          'script »"alert(\'x\')"',
          "script { »'a && b' }",
          "script { plain »'a && b' }",
          "script do\n  »<<~JS\n    if (a > 1) {}\n  JS\nend",
          "style »'a > b { color: red }'",
          'script »@data.to_json, type: "application/json"',
          "script »\"x = \#{@data.to_json}\"",
          'script »JSON.generate(@data)'
    accepts "script src: '/app.js'",
            "script 'start()'",
            "style 'a { color: red }'",
            "plain javascript_tag('if (a < b) {}')",
            "script { plain 'a && b'.html_safe }",
            'script @data.to_json.html_safe',
            "p 'a < b'",
            "script json_escape(@data.to_json).html_safe, type: 'application/json'",
            "svg { script 'if (a < b && c) {}'; style 'a > b {}' }",
            "svg { |s| s.script \"if (a < b) f('x')\"; s.style 'a > b {}' }"

    it 'keeps data that is not JavaScript out of javascript_tag' do
      hint = ->(source) { lint(source).first.hint }
      expect(hint.call("script @data.to_json, type: 'application/json'"))
        .to eq("keep the type, and escape the JSON for HTML: `script json_escape(@data.to_json).html_safe, type: 'application/json'`")
      expect(hint.call("script '{\"imports\": {}}', type: 'importmap'")).to eq("if it is trusted: `script(type: 'importmap') { plain code.html_safe }`")
      ["script 'a < b'", "script 'a < b', type: 'module'", "script 'a < b', type: 'text/javascript'", 'script "x = #{@data.to_json}"'].each do |source|
        expect(hint.call(source)).to start_with('`plain javascript_tag(code)`')
      end
    end

    # An HTML integration point: what is in it is parsed as HTML again.
    finds 'escaped-code', "svg { |s| s.foreign_object { script »'a < b' } }", "svg { |s| s.desc { style »'a > b' } }"
  end

  describe 'svg-script' do
    finds 'svg-script',
          "svg { |s| s.script »\"var n = '\#{params[:n]}'\" }",
          'svg { |s| s.script »@code }',
          "svg { |s| s.g { s.script(»@code, type: 'text/javascript') } }",
          'svg { |s| s.svg { |t| t.script »@code } }',
          'svg { _1.script »@code }',
          "svg { script »\"var n = '\#{@name}'\" }",
          "svg { @names.each { |name| script »\"add('\#{name}')\" } }",
          'svg { |s| s.script { »@code } }',
          'svg { |s| s.script { plain »@code } }',
          "svg { |s| s.script { plain 'start();' if @a; »@code } }",
          "svg { |s| s.script { plain 'start();'; @names.each { |name| plain »\"add('\#{name}');\" } } }",
          "svg { |s| s.script { »(@a ? @code : 'x()') } }",
          "code = \"f('\#{@name}')\"\nsvg { |s| s.script »code }",
          "svg { |s| s.script »\"f('\#{h(@name)}')\" }",
          'svg { |s| s.script »h(@name) }',
          'svg { |s| s.script »h(@name).html_safe }',
          'svg { |s| s.foreign_object { svg { script »@code } } }'
    finds 'svg-script', component.call('svg { |s| s.script »@code }'), view_component.call('svg { |s| s.script »@code }'),
          path: LinterSpecHelper::COMPONENT
    accepts "svg { |s| s.script 'if (a < b) {}' }",
            "svg { |s| s.script href: '/a.js' }",
            "svg { |s| s.script nil, href: '/a.js' }",
            'svg { |s| s.script(*args) }',
            "svg { |s| s.script \"var data = \#{@data.to_json}\" }",
            "svg { |s| s.script \"var name = \#{JSON.generate(@name)}\" }",
            "svg { |s| s.script \"var name = '\#{j(@name)}'\" }",
            "svg { |s| s.script \"f(\#{@count.to_i}, '\#{t('.label')}')\" }",
            'svg { |s| s.script ANIMATION }',
            "svg { |s| s.script { plain 'start();' if @a } }",
            "svg { |s| s.script { plain 'if (a < b) {}' } }",
            "svg { |s| s.script { @names.each { |name| plain \"add(\#{name.to_json});\" } } }",
            'svg { |s| s.text @name; s.title @title }',
            'svg { |s| s.foreign_object { script @code } }',
            'script @code',
            "svg { |s| s.g }\n@pages.each { |s| s.script @code }",
            'svg { |s| @scripts.each { |s| s.script @code } }'

    it 'leaves a value inserted raw to unsafe-html, unless it is safe as HTML' do
      expect(lint('svg { |s| s.script @code.html_safe }').map(&:rule)).to eq(['unsafe-html'])
      expect(lint('svg { |s| s.script raw(@code) }').map(&:rule)).to eq(['unsafe-html'])
      expect(lint('svg { |s| s.script raw(h(@code)) }').map(&:rule)).to eq(['svg-script'])
    end

    it 'says that browsers decode the entities and suggests JSON' do
      offense = lint("svg { |s| s.script \"var n = '\#{params[:n]}'\" }").first
      expect(offense.message).to include('browsers decode entities in an <svg> script')
      expect(offense.hint).to include('to_json')
    end

    # What the rule rests on.
    it 'is right about what escaping leaves', skip: ('Nokogiri has no HTML5 parser here' unless defined?(Nokogiri::HTML5)) do
      scripts = lambda do |&block|
        Nokogiri::HTML5.fragment(Ruby2html::Render.new(&block).render.to_s).css('script').map(&:text)
      end
      input = "';alert(1)//\""
      expect(scripts.call { svg { |s| s.script "f('#{input}')" } }).to eq(["f('#{input}')"])
      expect(scripts.call { svg { script "f('#{input}')" } }).to eq(["f('#{input}')"])
      expect(scripts.call { svg { |s| s.script "f(#{input.to_json})" } }).to eq(["f(#{input.to_json})"])
      expect(scripts.call { script 'a < b' }).to eq(['a &lt; b'])
      %i[foreign_object desc title].each do |element|
        expect(scripts.call { svg { |s| s.public_send(element) { script 'a < b' } } }).to eq(['a &lt; b'])
      end
    end
  end

  describe 'unsafe-html' do
    finds 'unsafe-html',
          '»component @comment.body',
          '»component params[:bio]',
          'plain »raw(@bio)',
          'plain self.»raw(@bio)',
          'div @bio.»html_safe',
          "div \"<b>\#{@name}</b>\".»html_safe",
          "body_html = @post.body\n»component body_html",
          "out = +''\nout << @post.body\ndiv out.»html_safe",
          "div t('.x', name: @name).»html_safe",
          "div (@bio || '').»html_safe",
          "link_to @name.»html_safe, '/'",
          "plain '<b>x</b>'.gsub('x') { @name }.»html_safe",
          'div @items.map { |item| item.name }.join.»html_safe'
    finds 'unsafe-html', component.call('»component @html'), component.call('plain helpers.»raw(@html)'), path: LinterSpecHelper::COMPONENT
    accepts "component '<hr>'",
            "plain '<hr>'.html_safe",
            "plain raw('<hr>')",
            'plain sanitize(@bio)',
            'plain ICON.html_safe',
            'plain ICONS[@name].html_safe',
            "plain ICON.gsub(/\\s+/, ' ').html_safe",
            'component render(X.new)',
            'component X.new(@post).render_in(self)',
            'component Ruby2html::Render.new { p 1 }.render',
            "plain \"<b>\#{h(@name)}</b>\".html_safe",
            "plain \"<i>\#{@count.to_i}</i>\".html_safe",
            "plain t('.intro').html_safe",
            "plain t('.intro_html', name: @name)",
            "markup = capture { p 1 }\ncomponent markup",
            'plain safe_join(@items.map { |item| content_tag(:li, item) })',
            'plain @items.map { |item| content_tag(:li, item) }.join.html_safe',
            "div (@a ? '<b>' : '<i>').html_safe",
            'script { plain @data.to_json.html_safe }',
            'div title: @bio.html_safe',
            'svg { |s| s.a title: @bio.html_safe }'

    it 'reports the inner call of a combination once' do
      expect_offenses('unsafe-html', 'component @x.»html_safe')
      expect_offenses('unsafe-html', 'component »raw(@x)')
    end
  end

  describe 'user-controlled-url' do
    finds 'user-controlled-url',
          "a 'x', href: »params[:url]",
          "a 'x', href: »(params[:url] || '/')",
          "a 'x', href: »params[:url].presence",
          "a 'x', href: »\"\#{params[:url]}?x=1\"",
          "img src: »params.fetch(:avatar, 'x.png'), alt: ''",
          'form action: »request.params[:next]',
          "link_to 'Back', »params[:return_to]",
          "link_to(»params[:return_to]) { span 'Back' }",
          "button_to 'Go', »params[:url]",
          "url = params[:url]\na 'x', href: »url",
          "url = '/home'\nurl = params[:next] if params[:next]\na 'x', href: »url",
          "url = params[:next]\nurl ||= '/'\na 'x', href: »url",
          "url = params[:next]\nurl = '/' if url.blank?\na 'x', href: »url",
          "if @a then url = params[:next] else url = '/' end\na 'x', href: »url",
          "url = params[:next]\nurl = url.strip\na 'x', href: »url",
          "url = '/'\n@items.each { url = params[:next] }\na 'x', href: »url",
          "a 'x', href: »cookies[:back]",
          'form_with(url: »params[:url]) { |f| f.submit }',
          'svg { |s| s.a(href: »params[:u]) { s.path } }',
          "svg { |s| s.g { s.use('xlink:href': »params[:u]) } }",
          'svg { a href: »params[:u] }'
    finds 'user-controlled-url', component.call("a 'x', href: »helpers.params[:url]"), path: LinterSpecHelper::COMPONENT

    # The check failed there, or says nothing about the value.
    finds 'user-controlled-url', *[
      "a 'x', href: »url unless allowed?(url)",
      "if url == '/safe' then p 'safe' else a 'x', href: »url end",
      "allowed?(url) ? p('x') : a('x', href: »url)",
      "a 'x', href: »url if !allowed?(url)",
      "a 'x', href: »url if url != '/safe'",
      "return if allowed?(url)\na 'x', href: »url",
      "@items.each { next if url.start_with?('/'); a 'x', href: »url }",
      "allowed?(url) || a('x', href: »url)",
      "allowed?(url) && p('x')\na 'x', href: »url",
      "p 'x' if allowed?(url)\na 'x', href: »url",
      "a 'x', href: »url if @admin || allowed?(url)",
      "if url.start_with?('/') && @a then p 'x' else a 'x', href: »url end",
      "return if url.blank?\na 'x', href: »url",
      "a 'x', href: »url if url",
      "a 'x', href: »url unless url == nil",
      "url = '/' if url == '/old'\na 'x', href: »url",
      "case url when '/a' then p 'a' else a 'x', href: »url end",
      "case when allowed?(url) then p 'a' else a 'x', href: »url end",
      # Something derived from the value says nothing about it.
      "case url.length when 10 then a 'x', href: »url end",
      "a 'x', href: »url if url.length == 10",
      "a 'x', href: »url if [10, 20].include?(url.size)",
      "a 'x', href: »url if url.length.positive?",
      "a 'x', href: »url if url.split('/').last == 'x'",
      # What a rescue may start with.
      "begin; raise 'retry'; rescue; a 'x', href: »url; end",
      "begin; raise Bad unless allowed?(url); rescue Bad; a 'x', href: »url; end",
      "url = '/'\nbegin; url = params[:u]; raise 'x'; rescue; a 'x', href: »url; end",
      "begin; url = '/'; foo; rescue A; p 'a'; rescue B; a 'x', href: »url; end",
      "begin; raise Bad unless allowed?(url); rescue Bad; p 'x'; end\na 'x', href: »url",
      "url = '/'\nbegin; url = params[:u]; Integer('x'); url = '/'; rescue ArgumentError; a 'x', href: »url; end",
      "url = '/'\nbegin; begin; url = params[:u]; raise 'x'; ensure; p 'a'; end; rescue; a 'x', href: »url; end",
      "url = '/'\n(url = params[:u]; raise 'x') rescue a('x', href: »url)",
      # An ensure runs after an exception too.
      "url = '/'\nbegin; url = params[:u]; raise 'x'; ensure; a 'x', href: »url; end",
      "begin; return unless allowed?(url); ensure; a 'x', href: »url; end",
      "begin; foo; ensure; url = '/alt' if @alt; end\na 'x', href: »url",
      # Only the match says something about the value, not that there was none.
      "case URI(url).host when 'example.test' then p 'x' else a 'x', href: »url end",
      "if URI(url).host == request.host then p 'x' else a 'x', href: »url end",
      "a 'x', href: »url unless HOSTS.include?(URI(url).host)",
      "a 'x', href: »url if URI(url).host != request.host"
    ].map { |source| "url = params[:url]\n#{source}" }
    accepts(*[
      "a 'x', href: url if allowed?(url)",
      "if !allowed?(url) then p 'no' else a 'x', href: url end",
      "unless allowed?(url) then p 'no' else a 'x', href: url end",
      "a 'x', href: url unless !allowed?(url)",
      "a 'x', href: url unless url != '/safe'",
      "if allowed?(url) then p 'x' else return end\na 'x', href: url",
      "return if url.blank? || !allowed?(url)\na 'x', href: url",
      "return unless url && allowed?(url)\na 'x', href: url",
      "raise 'no' unless allowed?(url)\na 'x', href: url",
      "@items.each { next unless allowed?(url); a 'x', href: url }",
      "allowed?(url) || return\na 'x', href: url",
      "allowed?(url) or url = '/'\na 'x', href: url",
      "a 'x', href: url if @a && (url.start_with?('/') && !url.start_with?('//'))",
      "a 'x', href: url if url.nil? || allowed?(url)",
      "a 'x', href: (allowed?(url) ? url : '/')",
      "a 'x', href: url if URI(url).host == request.host",
      "case url when '/a', '/b' then a 'x', href: url end",
      "case when allowed?(url) then a 'x', href: url end",
      "a 'x', href: url if url.to_s.strip.start_with?('/')",
      "a 'x', href: url if url[0] == '/'",
      "case url.split(':').first when 'mailto', 'tel' then a 'x', href: url end",
      "a 'x', href: url if HOSTS.include?(URI(url).host)",
      "case URI(url).scheme when 'ftp' then a 'x', href: url end",
      "a 'x', href: url if allowed?(url: url)",
      "begin; raise Bad unless allowed?(url); a 'x', href: url; rescue Bad; p 'x'; end",
      "begin; raise Bad unless allowed?(url); rescue Bad; return; end\na 'x', href: url",
      "begin; url = '/' unless allowed?(url); rescue A; url = '/a'; rescue B; url = '/b'; end\na 'x', href: url",
      "raise 'x' unless allowed?(url)\nbegin; foo; rescue; a 'x', href: url; end",
      # Which outcome is the good one? These ask for something bad, by the look of it.
      "a 'x', href: url unless url.start_with?('javascript:')",
      "return if external?(url)\na 'x', href: url",
      "url = '/' if url.start_with?('//')\na 'x', href: url",
      "a 'x', href: url unless BLOCKED.include?(url)",
      "a 'x', href: url unless URI(url).host",
      "a 'x', href: url if URI(url).host.nil?",
      "a 'x', href: url unless URI(url).host != request.host",
      "case URI(url).host when 'evil.test' then p 'x' else a 'x', href: url end",
      "begin; url = '/'; foo; ensure; bar; end\na 'x', href: url",
      "begin; foo; ensure; url = '/'; end\na 'x', href: url",
      "begin; url = '/'; ensure; url = '/alt' if @alt; end\na 'x', href: url",
      "return if allowed?(url) == false\na 'x', href: url",
      "case url when /javascript/ then p 'no' else a 'x', href: url end"
    ].map { |source| "url = params[:url]\n#{source}" })
    accepts "a 'x', href: \"/search?q=\#{params[:q]}\"",
            "a 'x', href: post_path(params[:id])",
            "link_to 'x', post_path(params[:id])",
            "link_to params[:q], '/'",
            "a 'x', href: @url",
            "svg { |s| s.a(href: '/') { s.text params[:u] }; s.image href: image_path('a.png') }",
            '@links.each { |s| s.a href: params[:u] }',
            "url = params[:url]\nurl = '/' unless allowed?(url)\na 'x', href: url",
            "url = params[:url]\nurl = '/'\na 'x', href: url",
            "url = params[:url]\nif url.start_with?('/') then a 'x', href: url end",
            "url = params[:url]\na 'x', href: url if url&.start_with?('/')",
            "url = params[:url]\nurl.start_with?('/') && a('x', href: url)",
            "url = params[:url]\nreturn unless LINKS.include?(url)\na 'x', href: url",
            "url = '/'\na 'x', href: url\nurl = params[:url]",
            'p params[:q]'
  end

  describe 'javascript-url' do
    finds 'javascript-url', "a 'x', href: »'javascript:void(0)'", "a 'x', href: »' JavaScript:x()'", "link_to 'x', »'javascript:void(0)'", "a 'x', href: »\"javascript:x(\#{@id})\"",
          "svg { |s| s.a href: »'javascript:x()' }", "svg { |s| s.a('xlink:href': »'javascript:x()') }"
    accepts "a 'x', href: '#'", "p 'javascript: a language'", "a 'javascript:x', href: '/'"
  end

  describe 'duplicate-id' do
    finds 'duplicate-id',
          "div id: 'a'\ndiv id: »'a'",
          "div(id: 'a') { span id: »'a' }",
          "@items.each { |item| li item, id: »'row' }",
          "@items.each { |item| svg { title item, id: »'row' } }",
          "div id: 'a'\nif @x then div id: »'a' end",
          "if @x\n  div id: 'a'\n  div id: »'a'\nend"
    accepts "div id: 'a'\ndiv id: 'b'",
            "if @x then div id: 'a' else div id: 'a' end",
            "case @x\nwhen 1 then div id: 'a'\nwhen 2 then div id: 'a'\nelse div id: 'a'\nend",
            "if @x\n  div id: 'a'\nelsif @y\n  div id: 'a'\nend",
            "if @x\n  div id: 'a'\n  return\nend\ndiv id: 'a'",
            "@items.each { |item| li item, id: \"row-\#{item}\" }",
            "@items.each { |item| li item, id: ('current' if item == @x) }",
            "@items.each { |item| if item == @x then li item, id: 'current' end }",
            "div id: 'a'\ntemplate { div id: 'a' }"
  end

  it 'names code of more than one line without quotes' do
    { "component @a.fetch(1) {\n}" => '`component` inserts this value without escaping', "div { p 1; \"a\n\#{@b}\" }" => 'nothing writes this string',
      "a 'x', href: params[\n:a]" => 'the user chooses this URL: it may be' }.each do |source, message|
      expect(lint(source).first.message).to start_with(message)
    end
  end

  describe 'img-alt' do
    finds 'img-alt', "»img src: 'x.png'", "»image_tag 'x.png'", "»image_tag 'x.png', class: 'a'"
    accepts "img src: 'x.png', alt: 'A chart'", "img src: 'x.png', alt: ''", 'img(**attributes)', "image_tag 'x.png', options", "img src: 'x.png', 'alt' => ''"
  end

  it 'gives every rule an id, a severity and a description' do
    expect(described_class.ids).to eq(described_class.ids.uniq)
    expect(described_class::ALL.map(&:severity) - Ruby2html::Linter::SEVERITIES).to be_empty
    expect(described_class::ALL.map(&:description)).to all(match(/\A[A-Za-z].{20,}/))
  end

  it 'knows the helpers that templates write themselves' do
    names = Ruby2html::Linter::Names
    expect(Ruby2html::RailsComponents::TemplateCompiler.helper_methods.to_set - [:escape_html]).to eq(names::WRITERS)
    expect(names::RETURNING & names::CAPTURING).to be_empty
  end
end
