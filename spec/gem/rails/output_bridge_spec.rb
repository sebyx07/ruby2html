# frozen_string_literal: true

require 'rails_helper'
require 'open3'
require_relative 'support/template_rendering'

# Any Rails helper that takes a block works with ruby2html tags in it: tags and
# the view's own output buffer are captured together (OutputBridge).
RSpec.describe 'Rails helpers around ruby2html tags' do
  include TemplateRendering

  let(:view) { ApplicationController.new.tap { |c| c.request = ActionDispatch::TestRequest.create }.view_context }

  def erb(source, **options)
    render_template({ 'spec/show.html.erb' => source }, **options)
  end

  def component(name = 'SpecComponent', parent = Ruby2html::Component, &block)
    stub_const(name, Class.new(parent) { define_method(:view_template, &block) }).new
  end

  # A ViewComponent whose #call is an html block.
  def html_component(name = 'HtmlComponent', &block)
    stub_const(name, Class.new(ApplicationComponent) { define_method(:call) { html(&block) } }).new
  end

  capturing_helpers = {
    'content_tag' => ["plain content_tag(:section, class: 'a') { p 'x' }", "<%= content_tag(:section, class: 'a') do %><p>x</p><% end %>"],
    'tag builder' => ["plain tag.section(id: 1) { p 'x' }", '<%= tag.section(id: 1) do %><p>x</p><% end %>'],
    'field_set_tag' => ["plain field_set_tag('L') { p 'x' }", "<%= field_set_tag('L') do %><p>x</p><% end %>"],
    'form_tag' => ["plain form_tag('/x') { b 'x' }", "<%= form_tag('/x') do %><b>x</b><% end %>"],
    'label_tag' => ["plain label_tag(:x) { b 'x' }", '<%= label_tag(:x) do %><b>x</b><% end %>'],
    'time_tag' => ['plain time_tag(Time.at(0).utc) { b \'x\' }', '<%= time_tag(Time.at(0).utc) do %><b>x</b><% end %>'],
    'button_tag' => ["plain button_tag(type: 'button') { b 'x' }", "<%= button_tag(type: 'button') do %><b>x</b><% end %>"],
    'link_to' => ["link_to('/') { b 'x' }", "<%= link_to('/') do %><b>x</b><% end %>"],
    'mail_to' => ["plain mail_to('a@b.c') { b 'x' }", "<%= mail_to('a@b.c') do %><b>x</b><% end %>"]
  }.freeze

  describe 'helpers with a block in an .html.rb template' do
    capturing_helpers.each do |name, (ruby, erb)|
      it "renders #{name} as ERB does" do
        expect(render_source("div { #{ruby} }")).to eq(erb("<div>#{erb}</div>"))
      end
    end

    it 'nests them, mixed with tags, in document order' do
      html = render_source(<<~RUBY)
        p 'before'
        plain content_tag(:section) {
          h1 'a'
          plain tag.div { link_to('/') { plain content_tag(:i) { b 'deep' } } }
          p 'z'
        }
        p 'after'
      RUBY
      expect(html).to eq('<p>before</p><section><h1>a</h1><div><a href="/"><i><b>deep</b></i></a></div><p>z</p></section><p>after</p>')
    end

    it 'escapes an unsafe String the block returns, once, and keeps a safe one' do
      expect(render_source("plain content_tag(:p) { '<b>&amp;' }")).to eq('<p>&lt;b&gt;&amp;amp;</p>')
      expect(render_source("plain content_tag(:p) { '<b>'.html_safe }")).to eq('<p><b></p>')
    end

    it 'keeps a block that writes only a non-breaking space' do
      expect(render_source(%(plain content_tag(:p) { plain "\\u00a0" }))).to eq("<p>\u00a0</p>")
    end

    it 'passes invalid bytes through, as the tags do' do
      html = render_source(%(x = capture { b "a\\xFF" }\nplain x\nplain capture { plain "\\xFF" }))
      expect(html.b).to eq("<b>a\xFF</b>\xFF".b)
    end

    it 'yields the arguments of capture to the block' do
      expect(render_source('plain capture(1, 2) { |a, b| i a + b }')).to eq('<i>3</i>')
    end

    it 'drops what a raising block wrote and carries on' do
      html = render_source(<<~RUBY)
        p 'a'
        begin
          capture { b 'lost'; raise 'boom' }
        rescue RuntimeError
          p 'rescued'
        end
        plain content_tag(:i) { b 'x' }
      RUBY
      expect(html).to eq('<p>a</p><p>rescued</p><i><b>x</b></i>')
    end

    it 'keeps multibyte text whole on both sides of a capture' do
      expect(render_source("p 'é✓'\nplain content_tag(:i) { b 'ü日本' }\np 'ж'")).to eq('<p>é✓</p><i><b>ü日本</b></i><p>ж</p>')
    end

    it 'follows a renderer whose current_output was swapped' do
      html = render_source(<<~RUBY)
        page = @__r2h.current_output
        @__r2h.current_output = scratch = String.new
        x = capture { b 'x' }
        plain content_tag(:i) { plain x; u 'y' }
        form_with(url: '/') { |f| f.label(:q) }
        @__r2h.current_output = page
        p scratch[%r{<i>.*</i>}]
        p scratch[%r{<label.*</label>}]
      RUBY
      expect(CGI.unescapeHTML(html)).to eq('<p><i><b>x</b><u>y</u></i></p><p><label for="q">Q</label></p>')
    end

    it 'works in the closure fallback' do
      allow(Ruby2html::RailsComponents::TemplateCompiler).to receive(:compile).and_return(nil)
      expect(render_source("div { plain content_tag(:i) { b 'x' } }")).to eq('<div><i><b>x</b></i></div>')
    end
  end

  it 'gives the buffer of with_output_buffer the tags of its block, in order' do
    html = render_source("div { x = with_output_buffer { concat '<'; b 'y'; plain capture { i 'z' } }; p x.class.name; plain x }")
    expect(html).to eq('<div><p>ActionView::OutputBuffer</p>&lt;<b>y</b><i>z</i></div>')
  end

  it 'keeps what the block of with_output_buffer writes to the buffer it was given in order, too' do
    code = "buffer = ActionView::OutputBuffer.new; buffer << 'pre'; x = with_output_buffer(buffer) { buffer << '<'; concat 'b'; %s; buffer.safe_concat('d') }"
    expect(render_source("#{format(code, "i 'c'")}; plain x; p x.equal?(buffer); buffer << 'e'; plain buffer")).to eq('pre&lt;b<i>c</i>d<p>true</p>pre&lt;b<i>c</i>de')
    expect(render_template({ 'spec/show.html.rb' => "div { render 'spec/erb' }", 'spec/_erb.html.erb' => "<% #{format(code, "concat 'c'")} %><%= x %>|" })).to eq('<div>pre&lt;bcd|</div>')
  end

  # Without a buffer of its own, ActionView writes straight to it.
  it 'leaves in the buffer of with_output_buffer what the block wrote before it raised or broke off' do
    ['ActionView::OutputBuffer.new', "+''"].each do |buffer|
      ["raise 'x'", 'break'].each do |exit|
        html = render_source("buffer = #{buffer}; begin; with_output_buffer(buffer) { buffer << 'a'; concat 'b'; i 1; #{exit} }; rescue RuntimeError; end; buffer << 'c'; b 2; plain buffer.to_s.html_safe")
        expect(html).to eq('<b>2</b>ab<i>1</i>c'), [buffer, exit].inspect
      end
    end
  end

  describe 'with_output_buffer with a String' do
    { "+'0'" => [String, '0<1<2><b>&</b>3'], "ActiveSupport::SafeBuffer.new('0')" => [ActiveSupport::SafeBuffer, '0&lt;1&lt;2&gt;<b>&</b>3'] }.each do |buffer, (type, text)|
      it "gets what concat writes to it, in order and escaped as Rails does (#{buffer})" do
        code = "buffer = #{buffer}; x = with_output_buffer(buffer) { concat '<1'; buffer << '<2>'; safe_concat '<b>&</b>'; buffer << '3' }; facts = [x.equal?(buffer), x.class, x.to_str].inspect"
        expected = ERB::Util.html_escape([true, type, text].inspect)
        expect(erb("<% #{code} %><%= facts %>")).to eq(expected)
        expect(render_source("#{code}; plain facts")).to eq(expected)
        expect(render_template({ 'spec/show.html.rb' => "div { render 'spec/erb' }", 'spec/_erb.html.erb' => "<% #{code} %><%= facts %>" })).to eq("<div>#{expected}</div>")
      end
    end

    it 'gets the tags, helpers and captures between those, too' do
      code = "x = with_output_buffer(+'') { b 1; concat 'a'; plain content_tag(:p) { i 2; concat 'c' }; link_to('/') { u 3 }; concat capture { concat 'd'; s 4 }; %s; render 'spec/part'; concat 'e'; em 5 }; h1 6; plain x.html_safe"
      form = "form_with(url: '/') { |f| f.label :q; concat 'f' }"
      html = render_template({ 'spec/show.html.rb' => format(code, form), 'spec/_part.html.rb' => "q 'part'" })
      expect(html).to match(%r{\A<h1>6</h1><b>1</b>a<p><i>2</i>c</p><a href="/"><u>3</u></a>d<s>4</s><form[^>]*><label for="q">Q</label>f</form><q>part</q>e<em>5</em>\z})
    end
  end

  it 'leaves a renderer used directly its own form' do
    html = render_source("div { b 1; plain Ruby2html::Render.new(self) { form_with(url: '/') { |f| p { f.label :q }; f.text_field :q; i 2 } }.render }")
    expect(html).to match(%r{\A<div><b>1</b><form[^>]*><p><label for="q">Q</label></p><input type="text" name="q" id="q" /><i>2</i></form></div>\z})
  end

  # The forms `ruby2html convert` writes into templates.
  describe 'forms the converter emits' do
    let(:layout) { "head { plain yield(:head) }\ntitle { plain yield(:title) }\nbody { plain yield }" }
    let(:page) { "content_for(:head) { meta name: 'a' }\ncontent_for(:head) { link rel: 'b' }\nprovide(:title, 'A & <b>')\nmain 'x'" }

    it 'renders a capturing helper given to plain' do
      stub_const('FrameHelper', Module.new { def frame_tag(id, &block) = content_tag('turbo-frame', id: id, &block) })
      controller = template_controller('spec/show.html.rb' => "plain content_tag(:div) { p 'x' }\nplain frame_tag('x') { p 'x' }")
      controller.helper(FrameHelper)
      expect(controller.render(template: 'spec/show')).to eq('<div><p>x</p></div><turbo-frame id="x"><p>x</p></turbo-frame>')
    end

    it 'runs content_for, provide and concat as statements' do
      html = render_source("content_for(:head) { b 'h' }\nprovide(:title, 'T')\nconcat '<x>'\np content_for(:title)\ndiv content_for(:head)")
      expect(html).to eq('&lt;x&gt;<p>T</p><div><b>h</b></div>')
    end

    it 'captures a builder call that writes itself' do
      html = render_source("form_with(url: '/x') { |f|\n  tag = capture { f.label(:x) }\n  div { plain tag }\n  plain capture { f.text_field(:x) }\n}")
      expect(html).to end_with('<div><label for="x">X</label></div><input type="text" name="x" id="x" /></form>')
    end

    [false, true].each do |fallback|
      it "yields the page and named content in an .html.rb layout (#{fallback ? 'closure' : 'compiled'})" do
        allow(Ruby2html::RailsComponents::TemplateCompiler).to receive(:compile).and_return(nil) if fallback
        html = render_template({ 'layouts/spec.html.rb' => layout, 'spec/show.html.rb' => page }, layout: 'spec')
        expect(html).to eq(
          '<head><meta name="a" /><link rel="b" /></head><title>A &amp; &lt;b&gt;</title><body><main>x</main></body>'
        )
      end
    end
  end

  describe 'concat and safe_concat' do
    it 'write where they are called, escaped as in ERB' do
      html = render_source("div { b 'a'; concat \"<i>'&\"; concat '<u>'.html_safe; safe_concat '<hr>'; b 'z' }")
      expect(html).to eq('<div><b>a</b>&lt;i&gt;&#39;&amp;<u><hr><b>z</b></div>')
    end

    it 'are captured in order with the tags around them' do
      expect(render_source("plain content_tag(:p) { b 'a'; concat 'c'; b 'z' }")).to eq('<p><b>a</b>c<b>z</b></p>')
    end
  end

  describe 'ERB and ruby2html on the same view' do
    it 'leaves the captures of an ERB partial alone' do
      html = render_template(
        { 'spec/show.html.rb' => "div { b 'a'; render 'spec/part'; b 'z' }",
          'spec/_part.html.erb' => '[<%= content_tag(:i) do %>erb<% end %><% x = capture do %>cap<% end %><%= x %>]' }
      )
      expect(html).to eq('<div><b>a</b>[<i>erb</i>cap]<b>z</b></div>')
    end

    it 'gives an ERB partial its block, however it asks for it' do
      html = render_template(
        { 'spec/show.html.rb' => "div { render(layout: 'spec/box') { b 'x' }; render 'spec/lambda', body: -> { b 'y' } }",
          'spec/_box.html.erb' => '[<%= yield %>]',
          'spec/_lambda.html.erb' => '(<%= capture(&body) %><%= content_tag(:i, &body) %>)' }
      )
      expect(html).to eq('<div>[<b>x</b>](<b>y</b><i><b>y</b></i>)</div>')
    end

    it 'takes the block back from every kind of nesting' do
      html = render_template(
        { 'spec/show.html.rb' => "div { render 'spec/outer', body: -> { b 'y' } }",
          'spec/_outer.html.erb' => "[<%= render 'spec/inner', body: body %>]",
          'spec/_inner.html.rb' => "p { plain content_tag(:i, &body) }\nrender 'spec/last', body: body",
          'spec/_last.html.erb' => '(<%= content_tag(:u) do %>erb<%= capture(&body) %><% end %>)' }
      )
      expect(html).to eq('<div>[<p><i><b>y</b></i></p>(<u>erb<b>y</b></u>)]</div>')
    end

    it 'gives an .html.rb partial the block of an ERB template' do
      html = render_template(
        { 'spec/show.html.erb' => "a<%= render(layout: 'spec/box') do %>erb<%= content_tag(:i) do %>i<% end %><% end %>z",
          'spec/_box.html.rb' => "div { b 'b'; plain yield; plain content_tag(:p) { plain yield } }" }
      )
      expect(html).to eq('a<div><b>b</b>erb<i>i</i><p>erb<i>i</i></p></div>z')
    end

    it 'captures a block of the template in an .html.rb partial' do
      html = render_template(
        { 'spec/show.html.rb' => "div { render 'spec/lambda', body: -> { b 'y' } }",
          'spec/_lambda.html.rb' => 'p { plain capture(&body) }' }
      )
      expect(html).to eq('<div><p><b>y</b></p></div>')
    end

    it 'leaves the output buffer of the view as it was' do
      view.output_buffer = buffer = ActionView::OutputBuffer.new
      buffer << 'erb'
      view.render(component { plain helpers.content_tag(:i) { b 'x' } })
      expect(view.output_buffer).to equal(buffer)
      expect(buffer.to_s).to eq('erb')
      expect(view.capture { view.concat 'a' }).to eq('a')
    end
  end

  # A block may run while the view writes elsewhere: a partial or a ViewComponent calls it, deep in
  # its own render. What it writes through tags, the view and a form builder stays together.
  describe 'a block that runs inside another template or component' do
    before do
      stub_const('ErbBox', Class.new(ViewComponent::Base) do
        renders_one :top
        erb_template '<%= top %>[<%= content %>]'
      end)
      stub_const('HtmlBox', Class.new(ApplicationComponent) do
        renders_one :top
        def call = html { plain top; plain '['; plain content; plain ']' }
      end)
      stub_const('PlainBox', Class.new(Ruby2html::Component) { def view_template = (plain '['; yield; plain ']') })
    end

    # Each caller of the block, as ruby2html and as ERB.
    callers = {
      'an ERB ViewComponent' => ['render(ErbBox.new) { %s }', '<%%= render(ErbBox.new) do %%>%s<%% end %%>'],
      'a slot of an ERB ViewComponent' => ['render(ErbBox.new) { |c| c.with_top { %s }; plain :- }',
                                           '<%%= render(ErbBox.new) do |c| %%><%% c.with_top do %%>%s<%% end %%>-<%% end %%>'],
      'an html block' => ['render(HtmlBox.new) { %s }', '<%%= render(ErbBox.new) do %%>%s<%% end %%>'],
      'a slot of an html block' => ['render(HtmlBox.new) { |c| c.with_top { %s }; plain :- }',
                                    '<%%= render(ErbBox.new) do |c| %%><%% c.with_top do %%>%s<%% end %%>-<%% end %%>'],
      'a component' => ['render(PlainBox.new) { %s }', '<%%= render(ErbBox.new) do %%>%s<%% end %%>'],
      'an ERB partial' => ["render(layout: 'spec/erb_box') { %s }", "<%%= render(layout: 'spec/erb_box') do %%>%s<%% end %%>"],
      'an .html.rb partial' => ["render(layout: 'spec/rb_box') { %s }", "<%%= render(layout: 'spec/erb_box') do %%>%s<%% end %%>"],
      'an .html.rb partial in an ERB one' => ["render(layout: 'spec/boxed') { %s }", "<%%= render(layout: 'spec/erb_box') do %%>%s<%% end %%>"],
      'a lambda in an ERB partial' => ["render('spec/erb_lambda', body: -> { %s })", "<%% body = -> do %%>%s<%% end %%><%%= render('spec/erb_lambda', body:) %%>"],
      'a lambda in an .html.rb partial' => ["render('spec/rb_lambda', body: -> { %s })", "<%% body = -> do %%>%s<%% end %%><%%= render('spec/erb_lambda', body:) %%>"],
      'an ERB partial and a ViewComponent' => ["render(layout: 'spec/erb_box') { render(ErbBox.new) { %s } }",
                                               "<%%= render(layout: 'spec/erb_box') do %%><%%= render(ErbBox.new) do %%>%s<%% end %%><%% end %%>"]
    }
    blocks = {
      'a cache block' => ["div { b 1; cache('k') { b 2; cache('l') { b 3 } }; b 4 }",
                          "<div><b>1</b><% cache('k') do %><b>2</b><% cache('l') do %><b>3</b><% end %><% end %><b>4</b></div>"],
      'concat' => ["b 1; div { concat '<'; i 2; concat '>' }", "<b>1</b><div><% concat '<' %><i>2</i><% concat '>' %></div>"],
      'form fields' => ['b 1; f.label :q; div { f.text_field :q }; f.label(:r) { i 2; f.check_box :r }; b 3',
                        '<b>1</b><%= f.label :q %><div><%= f.text_field :q %></div><%= f.label(:r) do %><i>2</i><%= f.check_box :r %><% end %><b>3</b>'],
      'a helper with form fields' => ['plain content_tag(:p) { f.label :q; f.text_field :q }; f.fields_for(:a) { |a| a.label :r; a.text_field :r }',
                                      '<%= content_tag(:p) do %><%= f.label :q %><%= f.text_field :q %><% end %>' \
                                      '<%= f.fields_for(:a) do |a| %><%= a.label :r %><%= a.text_field :r %><% end %>']
    }
    partials = {
      'spec/_erb_box.html.erb' => '[<%= yield %>]', 'spec/_rb_box.html.rb' => "plain '['; plain yield; plain ']'",
      'spec/_boxed.html.erb' => "<%= render(layout: 'spec/rb_box') do %><%= yield %><% end %>",
      'spec/_erb_lambda.html.erb' => '[<%= capture(&body) %>]', 'spec/_rb_lambda.html.rb' => "plain '['; plain capture(&body); plain ']'"
    }

    def render_cached(name, source, partials)
      controller = template_controller({ name => source }.merge(partials))
      controller.cache_store = ActiveSupport::Cache::MemoryStore.new
      controller.perform_caching = true
      Array.new(2) { controller.render(template: 'spec/show') }
    end

    callers.each do |caller, (ruby_caller, erb_caller)|
      blocks.each do |block, (ruby, erb)|
        it "keeps #{block} in order in #{caller}, as ERB does" do
          rendered = render_cached('spec/show.html.rb', "form_with(url: '/x') { |f| #{format(ruby_caller, ruby)} }", partials)
          expected = render_cached('spec/show.html.erb', "<%= form_with(url: '/x') do |f| %>#{format(erb_caller, erb)}<% end %>", partials)
          expect(rendered).to eq(expected)
        end
      end
    end

    it 'leaves the values of a form builder to the ERB that prints them, inside a capture too' do
      stub_const('ErbField', Class.new(ViewComponent::Base) do
        def initialize(form) = @form = form
        erb_template '<%= content_tag(:p, @form.label(:q)) %><%= content_tag(:div) do %><%= content_tag(:p, @form.label(:q) + @form.text_field(:q)) %><% end %>'
      end)
      expected = '<p><label for="q">Q</label></p><div><p><label for="q">Q</label><input type="text" name="q" id="q" /></p></div>'
      partial = '<%= content_tag(:p, f.label(:q)) %><%= content_tag(:div) do %><%= content_tag(:p, f.label(:q) + f.text_field(:q)) %><% end %>'
      html = render_template({ 'spec/show.html.rb' => "form_with(url: '/x') { |f| hr; render ErbField.new(f); hr; render 'spec/field', f: f; hr }",
                               'spec/_field.html.erb' => partial })
      expect(html).to end_with("<hr />#{expected}<hr />#{expected}<hr /></form>")
    end

    it 'drops what a partial wrote before it raised' do
      html = render_template({ 'spec/show.html.rb' => "div { b 1; begin; render 'spec/bad'; rescue ActionView::Template::Error; b 3; end }",
                               'spec/_bad.html.rb' => 'p { b 2; raise "boom" }' })
      expect(html).to eq('<div><b>1</b><b>3</b></div>')
    end
  end

  describe 'what capture returns' do
    it 'is what ERB gets: a SafeBuffer that is blank when it has only whitespace' do
      facts = 'plain [x.class, x.blank?, x.presence].inspect'
      expect(render_source("x = capture { plain ' ' }; #{facts}")).to eq(erb('<% x = capture do %> <% end %><%= [x.class, x.blank?, x.presence].inspect %>'))
      expect(render_source("x = capture { b 'x' }; plain x.class.name")).to eq('ActiveSupport::SafeBuffer')
    end

    it 'is unsafe once a helper has edited it in place' do
      stub_const('ShoutHelper', Module.new do
        def shout(name, &block)
          markup = output_buffer.capture(&block)
          markup.gsub!('NAME', name)
          content_tag(:u, markup.presence)
        end
      end)
      controller = template_controller('spec/show.html.rb' => "plain shout('<i>') { b 'NAME' }")
      controller.helper(ShoutHelper)
      expect(controller.render(template: 'spec/show')).to eq('<u>&lt;b&gt;&lt;i&gt;&lt;/b&gt;</u>')
    end
  end

  describe 'a block that writes only whitespace' do
    # ERB, rendered by ruby2html code: ActionView's rule, blank markup gives way to what the block returns.
    { %(concat(' '); 'value') => 'value', %(concat("\\u00a0"); 'value') => 'value', %(concat(' '); nil) => '', %(concat('x'); 'value') => 'x', "'value'" => 'value' }.each do |block, html|
      it "returns what ActionView does for #{block}" do
        source = "[<%= capture { #{block} } %>][<%= content_tag(:i) { #{block} } %>]"
        expect(erb(source)).to eq("[#{html}][<i>#{html}</i>]")
        expect(render_template({ 'spec/show.html.rb' => "div { render 'spec/erb' }", 'spec/_erb.html.erb' => source })).to eq("<div>[#{html}][<i>#{html}</i>]</div>")
      end
    end

    it 'gives way to a String the block of tags returns, and is kept without one' do
      expect(render_source("plain capture { concat ' '; 'value' }; p { plain content_tag(:i) { plain ' '; 'value' } }")).to eq('value<p><i>value</i></p>')
      expect(render_source(%(plain content_tag(:i) { plain "\\u00a0"; 7 }; plain content_tag(:i) { plain "\\u00a0"; ' ' }))).to eq("<i>\u00a0</i><i>\u00a0</i>")
      html = render_template({ 'spec/show.html.rb' => %(render(layout: 'spec/erb') { plain "\\u00a0" }), 'spec/_erb.html.erb' => '[<%= yield %>]' })
      expect(html).to eq("[\u00a0]")
    end
  end

  describe 'form builders' do
    it 'finds its way out of blocks that name each other' do
      stub_const('LoopHelper', Module.new do
        def itself_block(form) = (block = -> { form.label(:q) }; capture(&block))
        def two_blocks(form) = (block = nil; other = -> { form.label(:q) }.then { |label| block = -> { label.call } }; capture(&other))
      end)
      label = '<label for="q">Q</label>'
      %w[itself_block two_blocks].each do |name|
        controller = template_controller('spec/show.html.rb' => "form_with(url: '/') { |f| plain #{name}(f); render 'spec/erb', f: f }", 'spec/_erb.html.erb' => "|<%= #{name}(f) %>")
        controller.helper(LoopHelper)
        expect(controller.render(template: 'spec/show')).to end_with(">#{label}|#{label}</form>"), name
      end
    end

    let(:form) { "form_with(url: '/x') { |f| b 'a'; render 'spec/fields', f: f; b 'z' }" }

    # Attributes of the form differ between Rails versions.
    def fields(partial, source)
      render_template({ 'spec/show.html.rb' => form, partial => source })[%r{<b>a</b>.*(?=</form>)}m]
    end

    it 'write where an ERB partial prints them' do
      expect(fields('spec/_fields.html.erb', '[<%= f.text_field :q %>]<%= f.label(:q) do %>erb<% end %>'))
        .to eq('<b>a</b>[<input type="text" name="q" id="q" />]<label for="q">erb</label><b>z</b>')
    end

    it 'write into the .html.rb partial that calls them' do
      expect(fields('spec/_fields.html.rb', "div { f.text_field :q; f.label(:q) { i 'l' } }"))
        .to eq('<b>a</b><div><input type="text" name="q" id="q" /><label for="q"><i>l</i></label></div><b>z</b>')
    end

    it 'write nested fields where an ERB partial prints them' do
      expect(fields('spec/_fields.html.erb', '[<%= f.fields_for(:a) do |a| %>(<%= a.text_field :q %>)<% end %>]'))
        .to eq('<b>a</b>[(<input type="text" name="[a][q]" id="_a_q" />)]<b>z</b>')
    end
  end

  # Rails' own builder: label, check_box and radio_button return their markup.
  describe 'builders of collection_check_boxes and collection_radio_buttons' do
    let(:collection) { ':tags, [[1, "a"], [2, "<b>"]], :first, :last' }

    # What each block prints for an item, as ERB.
    items = {
      'x.label { x.check_box }' => '<%= x.label { x.check_box } %>',
      'x.label { x.check_box + x.text }' => '<%= x.label { x.check_box + x.text } %>',
      'x.label { plain x.check_box; plain x.text }' => '<%= x.label do %><%= x.check_box %><%= x.text %><% end %>',
      "x.label(class: 'c') { plain x.check_box; i x.text }" => "<%= x.label(class: 'c') do %><%= x.check_box %><i><%= x.text %></i><% end %>",
      'div x.check_box' => '<div><%= x.check_box %></div>',
      'div { x.check_box }' => '<div><%= x.check_box %></div>',
      'div { plain x.check_box; plain x.label }' => '<div><%= x.check_box %><%= x.label %></div>',
      'plain content_tag(:p) { x.check_box }; plain x.label' => '<%= content_tag(:p) { x.check_box } %><%= x.label %>'
    }

    items.each do |ruby, erb|
      it "render #{ruby} as ERB does, with and without a form" do
        expect(render_source("plain collection_check_boxes(:post, #{collection}) { |x| #{ruby} }"))
          .to eq(erb("<%= collection_check_boxes(:post, #{collection}) do |x| %>#{erb}<% end %>"))
        expect(render_source("form_with(url: '/x') { |f| f.collection_check_boxes(#{collection}) { |x| #{ruby} } }"))
          .to eq(erb("<%= form_with(url: '/x') do |f| %><%= f.collection_check_boxes(#{collection}) do |x| %>#{erb}<% end %><% end %>"))
      end
    end

    it 'render radio buttons, in components and html blocks too' do
      html = render_source("form_with(url: '/x') { |f| f.collection_radio_buttons(#{collection}) { |x| p { x.radio_button }; plain x.label } }")
      expect(html).to include('<p><input type="radio" value="1" name="tags" id="tags_1" /></p><label for="tags_1">a</label>')

      block = -> { plain helpers.collection_radio_buttons(:post, :tags, [[1, 'a']], :first, :last) { |x| x.label { plain x.radio_button; i x.text } } }
      expected = '<label for="post_tags_1"><input type="radio" value="1" name="post[tags]" id="post_tags_1" /><i>a</i></label>'
      expect(view.render(component(&block))).to end_with(expected)
      expect(view.render(html_component(&block))).to end_with(expected)
    end

    it 'print where an ERB partial asks for them' do
      html = render_template(
        { 'spec/show.html.rb' => "form_with(url: '/x') { |f| b 'a'; render 'spec/tags', f: f }",
          'spec/_tags.html.erb' => "[<%= f.collection_check_boxes(#{collection}) do |x| %><%= x.label(class: 'c') { x.check_box } %><% end %>]" }
      )
      expect(html).to match(%r{<b>a</b>\[<input.*<label class="c" for="tags_1"><input[^>]*value="1"[^>]*/></label>.*\]</form>}m)
    end
  end

  describe 'Ruby2html::Component' do
    it 'captures its tags in helpers called on the view' do
      captured = component { x = helpers.capture { b 'in' }; div { plain x } }
      expect(view.render(captured)).to eq('<div><b>in</b></div>')
      expect(view.render(component('TagComponent') { plain helpers.content_tag(:section) { p 'x' } })).to eq('<section><p>x</p></section>')
    end

    it 'stores content_for blocks and leaves its own output alone' do
      expect(view.render(component { helpers.content_for(:side) { b 'side' }; div 'x' })).to eq('<div>x</div>')
      expect(view.content_for(:side)).to eq('<b>side</b>')
    end

    it 'writes helpers.concat where it is called' do
      expect(view.render(component { b 'a'; helpers.concat '<'; b 'z' })).to eq('<b>a</b>&lt;<b>z</b>')
    end

    it 'captures through a nested component and the block given to it' do
      component('InnerComponent') { plain helpers.content_tag(:i) { content; b 'inner' } }
      outer = component('OuterComponent') { render(InnerComponent.new) { plain helpers.content_tag(:u) { b 'outer' } } }
      expect(view.render(outer)).to eq('<i><u><b>outer</b></u><b>inner</b></i>')
    end

    it 'captures the methods of a component called from the block it was given' do
      stub_const('CardComponent', Class.new(Ruby2html::Component) do
        def view_template = div { content }
        def title(text = nil, &block) = h2(text, class: 't', &block)
      end)
      html = render_source("render(CardComponent.new) { |card| link_to('/') { card.title { b 'x' } }; plain content_tag(:i) { card.title 'y' } }")
      expect(html).to eq('<div><a href="/"><h2 class="t"><b>x</b></h2></a><i><h2 class="t">y</h2></i></div>')
    end

    it 'gives its block to a partial rendered through helpers' do
      controller = template_controller('spec/show.html.erb' => '<%= render BoxedComponent.new %>', 'spec/_box.html.erb' => '[<%= yield %>]')
      component('BoxedComponent') { div { plain helpers.render(layout: 'spec/box') { b 'x' } } }
      expect(controller.render(template: 'spec/show')).to eq('<div>[<b>x</b>]</div>')
    end

    it 'keeps ERB and component output of its block in order' do
      stub_const('CardComponent', Class.new(Ruby2html::Component) do
        def view_template = div { content }
      end)
      expect(erb('<%= render(CardComponent.new) do |card| %>a<% card.b "b" %>c<%= content_tag(:i) do %>i<% end %><% end %>'))
        .to eq('<div>a<b>b</b>c<i>i</i></div>')
    end
  end

  describe 'html blocks' do
    it 'capture tags in the helpers of a ViewComponent and of its view' do
      html = view.render(html_component { div { plain content_tag(:i) { b 'x' }; plain helpers.content_tag(:u) { b 'y' }; concat 'z' } })
      expect(html).to eq('<div><i><b>x</b></i><u><b>y</b></u>z</div>')
    end

    it 'keep a block of a ViewComponent that writes only a non-breaking space' do
      expect(view.render(html_component { plain content_tag(:i) { plain "\u00a0" } })).to eq("<i>\u00a0</i>")
    end

    it 'capture slots filled with tags' do
      stub_const('SlotComponent', Class.new(ApplicationComponent) do
        renders_one :top
        def call = html { div { plain top }; section { plain content } }
      end)
      stub_const('ErbSlotComponent', Class.new(ViewComponent::Base) do
        renders_one :top
        erb_template '<div><%= top %></div><section><%= content %></section>'
      end)
      %w[SlotComponent ErbSlotComponent].each do |name|
        source = "p 'a'\nrender(#{name}.new) { |c| c.with_top { b 'top' }; i 'content' }\np 'z'"
        expected = '<div><b>top</b></div><section><i>content</i></section>'
        expect(render_source(source)).to eq("<p>a</p>#{expected}<p>z</p>")
        outer = html_component("Outer#{name}") { render(name.constantize.new) { |c| c.with_top { b 'top' }; i 'content' } }
        expect(view.render(outer)).to eq(expected)
      end
    end

    it 'capture slots of every kind, given by a template' do
      stub_const('ManySlotsComponent', Class.new(ApplicationComponent) do
        renders_one :top
        renders_many :entries
        renders_one :foot, ->(id:, &block) { content_tag(:footer, id: id, &block) }
        def call = html { div { plain top }; ul { entries.each { |entry| li { plain entry } } }; plain foot }
      end)
      html = render_source(<<~RUBY)
        p 'a'
        render(ManySlotsComponent.new) do |c|
          c.with_top { b 'top' }
          c.with_entry { i 'one' }
          c.with_entry { link_to('/') { i 'two' } }
          c.with_foot(id: 1) { u 'foot' }
        end
      RUBY
      expect(html).to eq('<p>a</p><div><b>top</b></div><ul><li><i>one</i></li><li><a href="/"><i>two</i></a></li></ul><footer id="1"><u>foot</u></footer>')
    end

    it 'store content_for and provide, and capture, without printing the block' do
      block = -> { content_for(:x) { b 'y' }; provide(:t) { i 't' }; c = capture { u 'c' }; p 'x'; plain c }
      expect(view.render(html_component(&block))).to eq('<p>x</p><u>c</u>')
      expect([view.content_for(:x), view.content_for(:t)]).to eq(['<b>y</b>', '<i>t</i>'])

      controller = template_controller('spec/show.html.erb' => "[<%= html(self) { content_for(:x) { b 'y' }; p 'x' } %>](<%= yield :x %>)")
      controller.include(Ruby2html::RailsHelper)
      expect(controller.render(template: 'spec/show')).to eq('[<p>x</p>](<b>y</b>)')
    end

    it 'capture the content of an ERB ViewComponent in place' do
      stub_const('BoxComponent', Class.new(ApplicationComponent) { def call = html { div { plain content } } })
      stub_const('ParentComponent', Class.new(ViewComponent::Base) do
        erb_template 'a<%= render(BoxComponent.new) do %>erb<%= content_tag(:i) do %>i<% end %><% end %>z'
      end)
      expect(view.render(ParentComponent.new)).to eq('a<div>erb<i>i</i></div>z')
    end

    it 'capture tags in RailsHelper#html' do
      helper = Class.new { include Ruby2html::RailsHelper }.new
      view.output_buffer = ActionView::OutputBuffer.new
      expect(helper.html(view) { div { plain content_tag(:i) { b 'x' } } }).to eq('<div><i><b>x</b></i></div>')
    end

    it 'still work outside a render' do
      stub_const('LooseComponent', Class.new(ApplicationComponent) { def build = html { b 'x' } })
      expect(LooseComponent.new.build).to eq('<b>x</b>')
    end
  end

  describe 'isolation' do
    it 'gives the view its buffer back when a render ends, also by raising' do
      view.output_buffer = buffer = ActionView::OutputBuffer.new
      buffer << 'before '
      view.render(component { plain helpers.content_tag(:i) { b 'x' } })
      expect(view.output_buffer).to equal(buffer)
      expect { view.render(component('BadComponent') { helpers.capture { raise 'boom' } }) }.to raise_error('boom')
      expect(view.output_buffer).to equal(buffer)
      expect(view.capture { view.concat 'erb' }).to eq('erb')
      view.concat 'after'
      expect(buffer.to_s).to eq('before after')
    end

    it 'leaves the capture of a view without ruby2html to ActionView' do
      expect(view.method(:capture).owner).to eq(ActionView::Helpers::CaptureHelper)
      expect(ActionView::OutputBuffer.instance_method(:capture).owner).to eq(ActionView::OutputBuffer)
    end

    it 'keeps the arity of ViewComponent#render_in, by which Rails 8.2 decides what to pass' do
      ours = ViewComponent::Base.instance_method(:render_in)
      expect(ours.owner).not_to eq(ViewComponent::Base)
      expect(ours.arity).to eq(ours.super_method.arity)
      expect(ours.parameters.map(&:first)).to eq(ours.super_method.parameters.map(&:first))
    end

    it 'gives a ViewComponent the options its version takes, and no others' do
      with, without = [->(_view, **options) { options }, ->(_view) { :none }].map do |render_in|
        Class.new { define_method(:render_in, &render_in); def capture = nil }.tap { |base| Ruby2html::RailsComponents::OutputBridge.install_view_component(base) }
      end
      allow(Ruby2html::RailsComponents::OutputBridge).to receive(:nest) { |_component, context, &render| render.call(context) }
      expect(with.new.render_in(nil, a: 1)).to eq(a: 1)
      expect(without.new.render_in(nil)).to eq(:none)
      expect { without.new.render_in(nil, a: 1) }.to raise_error(ArgumentError)
    end

    # Included for ViewComponent 4.0; the installed version may not need it.
    it 'gives a ViewComponent the buffer it had back after a capture, also when it is not rendering' do
      base = Class.new do
        def initialize(view) = (@view = view; @output_buffer = 'own')
        def __vc_original_view_context = @view
        def output_buffer = 'the view\'s'
        def capture = @output_buffer
      end
      captures = [nil, 'view'].map do |view|
        component = Class.new(base) { include Ruby2html::RailsComponents::OutputBridge::ViewComponentCapture }.new(view)
        [component.capture, component.instance_variable_get(:@output_buffer)]
      end
      expect(captures).to eq([%w[own own], ["the view's", 'own']])
    end

    it 'knows how this Rails runs a template' do
      expect(ActionView::Base.instance_method(:_run).owner).to eq(Ruby2html::RailsComponents::OutputBridge::NestedTemplates)
    end

    it 'leaves a Rails that runs templates in another way alone' do
      base = Class.new { def _run(method, template, locals, buffer, other: 1) = other }
      stub_const('ActionView::Base', base)
      Ruby2html::RailsComponents::OutputBridge.install
      expect(base.new._run(:m, nil, {}, nil, other: 2)).to eq(2)
      expect(base.instance_method(:_run).owner).to eq(base)
    end

    it 'knows every view and ViewComponent after a load hook also ran for another class' do
      script = <<~'RUBY'
        require 'action_controller'
        require 'action_view'
        require 'rails'
        require 'view_component'
        require 'ruby2html'
        [[:action_view, ActionView::Base], [:view_component, ViewComponent::Base]].each { |hook, base| ActiveSupport.run_load_hooks(hook, Class.new(base)) }
        class Box < ViewComponent::Base
          include Ruby2html::ComponentHelper
          def call = html { div { plain content_tag(:i) { b 'x' }; plain content } }
        end
        view = Class.new(ActionController::Base).new.tap { |c| c.request = ActionDispatch::TestRequest.create }.view_context
        print view.render(inline: "p { plain content_tag(:u) { s 1 } }\nrender(Box.new) { em 2 }", type: :rb)
      RUBY
      out, err, = Open3.capture3(RbConfig.ruby, '-W0', '-I', File.expand_path('../../../lib/gem', __dir__), '-e', script)
      expect(out).to eq('<p><u><s>1</s></u></p><div><i><b>x</b></i><em>2</em></div>'), err
    end

    it 'keeps captures in two interleaved fibers apart' do
      renders = %w[a b].map do |name|
        Fiber.new do
          own = ApplicationController.new.tap { |c| c.request = ActionDispatch::TestRequest.create }.view_context
          own.render(stub_const("#{name.upcase}Component", Class.new(Ruby2html::Component) do
            define_method(:view_template) { plain helpers.content_tag(:p) { b name; Fiber.yield; i name } }
          end).new)
        end
      end
      renders.each(&:resume)
      expect(renders.reverse.map(&:resume)).to eq(['<p><b>b</b><i>b</i></p>', '<p><b>a</b><i>a</i></p>'])
    end

    # Async and Falcon switch between renders in one thread, which may share the view of a request.
    context 'with one view for several fibers or threads' do
      before do
        stub_const('SwitchingComponent', Class.new(Ruby2html::Component) do
          def initialize(name, switch) = (@name, @switch = name, switch)
          def view_template
            div { h1 @name; @switch.call; link_to('/') { i @name; @switch.call; i @name }; plain helpers.content_tag(:p) { b @name; @switch.call; b @name }; u @name }
          end
        end)
        stub_const('SwitchingHtmlComponent', Class.new(ApplicationComponent) do
          def initialize(name, switch) = (@name, @switch = name, switch)
          def call = html { section { em @name; @switch.call; render SwitchingComponent.new(@name, @switch); @switch.call; plain content_tag(:p) { concat @name; @switch.call; b @name } } }
        end)
      end

      renders = {
        'components' => ->(view, name, switch) { view.render(SwitchingComponent.new(name, switch)) },
        'ViewComponents' => ->(view, name, switch) { view.render(SwitchingHtmlComponent.new(name, switch)) },
        'partials' => ->(view, name, switch) { view.render('spec/switching', name:, switch:) },
        'html blocks' => lambda do |view, name, switch|
          Class.new { include Ruby2html::RailsHelper }.new.html(view) { p { plain content_tag(:i) { b name; switch.call; concat name } } }
        end
      }
      let(:controller) do
        template_controller('spec/_switching.html.rb' => 'div { em name; switch.call; render SwitchingHtmlComponent.new(name, switch); plain content_tag(:p) { b name; switch.call; concat name }; u name }')
      end
      let(:view) { controller.new.tap { |c| c.request = ActionDispatch::TestRequest.create }.view_context }

      renders.each do |name, render|
        it "keeps #{name} apart, in whatever order they continue" do
          users = %w[alice bob carol]
          alone = users.index_with { |user| render.call(view, user, -> { }) }
          expect(alone['bob'].scan('alice') + alone['bob'].scan('carol')).to be_empty
          [:itself, :reverse].each do |order|
            fibers = users.map { |user| [user, Fiber.new { [render.call(view, user, -> { Fiber.yield })] }] }
            pages = {}
            until fibers.empty?
              fibers = fibers.public_send(order).select { |user, fiber| (html, = fiber.resume) ? !(pages[user] = html) : true }
            end
            expect(pages).to eq(alone)
          end
          expect(view.capture { view.concat 'erb' }).to eq('erb')
        end
      end

      it 'keeps components on several threads apart, and what they give to content_for together' do
        stub_const('SideComponent', Class.new(Ruby2html::Component) do
          def initialize(name) = @name = name
          def view_template = (content_for(:side) { b @name }; render SwitchingComponent.new(@name, -> { Thread.pass }))
        end)
        names = Array.new(40) { |i| "n#{i}-" }
        pages = names.each_slice(5).flat_map { |some| Thread.new { some.map { |name| view.render(SideComponent.new(name)) } }.then { |thread| [thread] } }.flat_map(&:value)
        expect(pages.map { |page| page.scan(/n\d+-/).tally }).to eq(names.map { |name| { name => 6 } })
        # Without a global lock an append can get lost: the content is ActionView's own String.
        expect(view.content_for(:side).scan(/n\d+-/)).to match_array(names) if RUBY_ENGINE == 'ruby'
      end
    end

    # ApplicationController.helpers is one view for every thread; it has no controller.
    context 'with a view shared by threads' do
      let(:shared) { ApplicationController.helpers }

      # Renders for two users at once, each stopping inside a block until the other is there.
      def render_at_once
        ready = Array.new(2) { Queue.new }
        %w[alice bob].each_with_index.map do |user, i|
          Thread.new do
            yield user, -> { ready[i] << true; Timeout.timeout(10) { ready[1 - i].pop } }
          end
        end.map(&:value)
      end

      def page(user)
        "<div><a href=\"/\"><i>#{user}</i><i>#{user}</i></a><p><b>#{user}</b><b>#{user}</b></p><section>#{user}</section></div>"
      end

      it 'keeps the components of two threads apart' do
        stub_const('SharedComponent', Class.new(Ruby2html::Component) do
          def initialize(user, wait) = (@user, @wait = user, wait)
          def view_template
            div do
              link_to('/') { i @user; @wait.call; i @user }
              plain helpers.content_tag(:p) { b @user; @wait.call; b @user }
              plain helpers.tag.section { @wait.call; plain @user }
            end
          end
        end)
        shared.tag.p # memoizes a builder that captures on the shared view
        expect(render_at_once { |user, wait| shared.render(SharedComponent.new(user, wait)) }).to eq([page('alice'), page('bob')])
        expect(shared.content_tag(:p) { 'x' }).to eq('<p>x</p>')
      end

      # What a render leaves on its view: content_for, the position of a cycle, memoized builders.
      it 'gives each render the state of a new view' do
        stub_const('SecretComponent', Class.new(Ruby2html::Component) do
          def initialize(user) = @user = user
          def view_template
            content_for(:side) { b @user }
            div(class: helpers.cycle('odd', 'even')) { plain content_for(:side) }
          end
        end)
        shared.cycle('x', 'y', name: 'other') # memoizes the Hash of all cycles
        pages = %w[alice bob].map { |user| shared.render(SecretComponent.new(user)) }
        expect(pages).to eq(%w[alice bob].map { |user| "<div class=\"odd\"><b>#{user}</b></div>" })
        helper = Class.new { include Ruby2html::RailsHelper }.new
        blocks = %w[alice bob].map { |user| helper.html(shared) { content_for(:side) { b user }; plain content_for(:side) } }
        expect(blocks).to eq(%w[<b>alice</b> <b>bob</b>])
        expect(shared.content_for(:side)).to be_nil
      ensure
        shared.reset_cycle('other')
      end

      it 'keeps html blocks of two threads apart' do
        helper = Class.new { include Ruby2html::RailsHelper }.new
        results = render_at_once do |user, wait|
          helper.html(shared) do
            div do
              link_to('/') { i user; wait.call; i user }
              plain content_tag(:p) { b user; wait.call; b user }
              plain tag.section { wait.call; plain user }
            end
          end
        end
        expect(results).to eq([page('alice'), page('bob')])
      end

      it 'keeps the html blocks of ViewComponents apart' do
        stub_const('SharedViewComponent', Class.new(ApplicationComponent) do
          def initialize(user, wait) = (@user, @wait = user, wait)
          def call = html { div { b @user; @wait.call; b @user } }
        end)
        results = render_at_once { |user, wait| shared.render(SharedViewComponent.new(user, wait)) }
        expect(results).to eq(%w[alice bob].map { |user| "<div><b>#{user}</b><b>#{user}</b></div>" })
        expect(shared.content_tag(:p) { 'x' }).to eq('<p>x</p>')
      end
    end

    # `render stream: true` runs the layout and the page in two fibers on one view, and provide switches between them.
    context 'with a streamed layout' do
      def stream(controller, user)
        env = Rack::MockRequest.env_for("/?user=#{user}", 'HTTP_VERSION' => 'HTTP/1.1', 'SERVER_PROTOCOL' => 'HTTP/1.1')
        html = +''
        # Rails 7.2 encodes the chunks itself.
        controller.action(:show).call(env).last.each { |part| html << (part[/\A\h+\r\n(.*)\r\n\z/m, 1] || part) }
        html.delete_suffix("0\r\n\r\n")
      end

      def streaming(templates)
        template_controller(templates).tap do |controller|
          controller.layout 'page'
          controller.cache_store = ActiveSupport::Cache::MemoryStore.new
          controller.perform_caching = true
          controller.define_method(:show) { @user = params[:user]; render template: 'spec/show', stream: true }
        end
      end

      before do
        stub_const('NavComponent', Class.new(Ruby2html::Component) do
          def initialize(user) = @user = user
          def view_template = header { plain helpers.content_tag(:i) { plain helpers.content_for(:title) }; b @user }
        end)
        stub_const('BodyComponent', Class.new(Ruby2html::Component) do
          def view_template = cache('k') { helpers.provide(:title, 'T'); plain helpers.content_tag(:p) { b 'x' } }
        end)
      end

      # Rails ignores what a layout returns when it streams it.
      [false, true].each do |fallback|
        it "writes an .html.rb layout (#{fallback ? 'closure' : 'compiled'}) into the stream, in place of a blank page" do
          allow(Ruby2html::RailsComponents::TemplateCompiler).to receive(:compile).and_return(nil) if fallback
          templates = { 'spec/show.html.erb' => "<% content_for(:side) do %><b>s</b><% end %><%= @user %><% provide(:title, 'T') %>",
                        'layouts/page.html.rb' => "title { plain yield(:title) }\nplain content_tag(:aside) { i 1; plain yield(:side) }\nmain { plain yield }" }
          expect(stream(streaming(templates), 'alice')).to eq('<title>T</title><aside><i>1</i><b>s</b></aside><main>alice</main>')
        end
      end

      { 'a component' => '<%= render NavComponent.new(@user) %>', 'an .html.rb partial' => "<%= render 'spec/nav' %>" }.each do |name, nav|
        it "keeps the layout, #{name}, out of what the page captures and caches" do
          templates = { 'spec/show.html.erb' => '<%= render BodyComponent.new %><%= content_tag(:u) { "y" } %>',
                    'spec/_nav.html.rb' => 'header { plain content_tag(:i) { plain content_for(:title) }; b @user }' }
          controller = streaming({ 'layouts/page.html.erb' => "#{nav}|<%= yield %>" }.merge(templates))
          pages = %w[alice bob].map { |user| stream(controller, user) }
          # The second title is empty as in ERB: provide is inside the block that is now cached.
          expect(pages).to eq(['<header><i>T</i><b>alice</b></header>|<p><b>x</b></p><u>y</u>', '<header><i></i><b>bob</b></header>|<p><b>x</b></p><u>y</u>'])
        end
      end
    end

    it 'adds nothing to a view without ruby2html' do
      expect(view.capture { '<' }).to eq('&lt;')
      expect(view.capture(1, 2) { |x, y| "#{x}#{y}" }).to eq('12')
      expect(erb('<%= capture do %> <% end %>|<%= capture { nil } %>|<%= content_tag(:i) do %>x<% end %>')).to eq(' ||<i>x</i>')
    end
  end
end
