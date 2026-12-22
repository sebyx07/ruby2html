# frozen_string_literal: true

require 'rails_helper'
require_relative 'support/template_rendering'

RSpec.describe Ruby2html::TemplateHandler do
  include TemplateRendering

  it 'renders tags, instance variables and locals' do
    html = render_template(
      { 'spec/show.html.rb' => "h1 @title\np greeting\n" },
      assigns: { title: 'Hello' }, locals: { greeting: 'Hi' }
    )
    expect(html).to eq('<h1>Hello</h1><p>Hi</p>')
  end

  it 'returns an html_safe string' do
    expect(render_source("div 'x'")).to be_html_safe
  end

  it 'runs the template in the view, so assigned instance variables reach the layout' do
    html = render_template(
      { 'spec/show.html.rb' => "@page_title = 'From template'\nh1 'body'",
        'layouts/spec.html.erb' => '<title><%= @page_title %></title><%= yield %>' },
      layout: 'spec'
    )
    expect(html).to eq('<title>From template</title><h1>body</h1>')
  end

  it 'renders partials in place, without double escaping them' do
    html = render_template(
      { 'spec/show.html.rb' => "div do\n  render partial: 'spec/item', locals: { name: '<b>' }\nend",
        'spec/_item.html.rb' => 'span name' }
    )
    expect(html).to eq('<div><span>&lt;b&gt;</span></div>')
  end

  it 'routes Rails helpers through Ruby2html so they are emitted in place' do
    html = render_source("div do\n  link_to 'Home', '/'\nend")
    expect(html).to eq('<div><a href="/">Home</a></div>')
  end

  it 'keeps backtrace line numbers aligned with the template source' do
    templates = { 'spec/show.html.rb' => "# frozen_string_literal: true\n\nh1 'ok'\nraise 'boom'\n" }
    expect { render_template(templates) }.to raise_error(ActionView::Template::Error) { |error|
      expect(error.cause.backtrace_locations.first.lineno).to eq(4)
    }
  end

  it 'keeps no renderer in thread/fiber-global state' do
    keys_before = Thread.current.keys
    render_source("h1 'x'")
    expect(Thread.current.keys).to eq(keys_before)
  end

  it 'restores the view renderer slot when a nested partial raises' do
    templates = {
      'spec/show.html.rb' => "div do\n  begin\n    render partial: 'spec/bad'\n  rescue ActionView::Template::Error\n  end\n  " \
                             "p @__r2h.nil? ? 'lost' : 'kept'\nend",
      'spec/_bad.html.rb' => "raise 'boom'"
    }
    expect(render_template(templates)).to eq('<div><p>kept</p></div>')
  end

  it 'transcodes binary template sources so non-ASCII literals work' do
    html = render_source("h1 'café ✓'".b)
    expect(html).to eq('<h1>café ✓</h1>')
    expect(html.encoding).to eq(Encoding::UTF_8)
  end

  it 'leaves methods defined inside a template alone' do
    source = "def self.shout(text) = text.upcase\nh1 shout('hi')"
    expect(render_source(source)).to eq('<h1>HI</h1>')
  end

  # Ruby may read on after the template's last line: into the code the handler puts there.
  describe 'the last line of a template' do
    let(:whole) do
      { "render 'spec/form', post:" => '<i>P</i>', "render 'spec/form', post:\n\n" => '<i>P</i>', "render 'spec/form', post: # the form" => '<i>P</i>',
        'render "spec/form", { post: }' => '<i>P</i>', 'b post, id:' => '<b id="7">P</b>', 'b post, **options, id:' => '<b class="c" id="7">P</b>',
        'plain content_tag :b, post, id:' => '<b id="7">P</b>', 'b post \\' => '<b>P</b>', "b post \\\n" => '<b>P</b>',
        "b post\nrest = 1.." => '<b>P</b>', "b post\n=begin\nend\n=end" => '<b>P</b>', "b <<~TEXT\n  P\nTEXT" => "<b>P\n</b>" }
    end
    let(:unfinished) do
      ['b post if post &&', 'b post ||', 'b post +', 'b post,', 'b post.', 'b post&.', 'b(post', 'b post, id: [', 'x =', 'b post ? 1 :', 'b post, *',
       'b post, &', 'b post rescue', 'not', "b 'P", 'b "P', 'b %w[P', "b <<~TEXT\n  P", "=begin\nb post", 'div {', "div do\n  b post", "b post\nend", 'b post }']
    end

    def render_last_line(source)
      render_template({ 'spec/show.html.rb' => "post = 'P'\nid = 7\noptions = { class: 'c' }\n#{source}", 'spec/_form.html.rb' => 'i post' })
    end

    { 'compiled' => false, 'compiled, annotated' => true }.each do |name, annotate|
      it "ends there, however it is written (#{name})" do
        allow(ActionView::Base).to receive(:annotate_rendered_view_with_filenames).and_return(annotate)
        whole.each do |source, html|
          expect(render_last_line(source).gsub(/<!-- .*? -->/, '')).to eq(html), source
        end
      end

      it "is a syntax error when it isn't finished (#{name})" do
        allow(ActionView::Base).to receive(:annotate_rendered_view_with_filenames).and_return(annotate)
        unfinished.each { |source| expect { render_last_line(source) }.to raise_error(ActionView::SyntaxErrorInTemplate), source }
      end
    end

    it 'is a syntax error when a stray `end` and an open block cancel each other out' do
      ["b post\nend\n[1].each do |x|\n  b x", "b post\nend\nif post\n  b post", "end\ndef other\n  b post"].each do |source|
        expect { render_last_line(source) }.to raise_error(ActionView::SyntaxErrorInTemplate), source
        expect { render_last_line("#{source}\nend") }.to raise_error(ActionView::SyntaxErrorInTemplate), source
      end
    end

    it 'ends there in the closure fallback too' do
      allow(Ruby2html::RailsComponents::TemplateCompiler).to receive(:compile).and_return(nil)
      whole.except("b post\n=begin\nend\n=end").each { |source, html| expect(render_last_line(source)).to eq(html), source }
      unfinished.each { |source| expect { render_last_line(source) }.to raise_error(ActionView::SyntaxErrorInTemplate), source }
    end

    it 'keeps the partial it renders a dependency' do
      compiled = described_class.call(ActionView::Template.new('', 'x', described_class, locals: ['post'], format: :html), "render 'spec/form', post:")
      expect(ActionView::RenderParser.new('spec/show', compiled).render_calls).to eq(['spec/_form']) if defined?(ActionView::RenderParser.new)
    end
  end

  # The template is the body of a method, so it may have these without a `begin`.
  describe 'a template with rescue, else or ensure at the top level' do
    let(:sources) do
      { "b 1\nrescue ArgumentError\ni 2" => '<b>1</b>', "b 1\nraise ArgumentError, 'x'\nrescue ArgumentError => e\ni e.message" => '<b>1</b><i>x</i>',
        "b 1\nensure\n@done = 1 # last" => '<b>1</b>', "b 1\nensure\ni 2" => '<b>1</b><i>2</i>', "b 1\nrescue ArgumentError\ni 2\nelse\nu 3\nensure\ns 4" => '<b>1</b><u>3</u><s>4</s>',
        "@try = @try.to_i + 1\nraise if @try < 3\nb @try\nrescue RuntimeError\nretry" => '<b>3</b>',
        "post = 'P'\nb 1\nrescue ArgumentError\nrender 'spec/form', post:" => '<b>1</b>' }
    end

    [[false, false], [true, false], [false, true], [true, true]].each do |annotate, fallback|
      it "renders its page, on its own and as a partial (#{fallback ? 'closure' : 'compiled'}#{', annotated' if annotate})" do
        allow(ActionView::Base).to receive(:annotate_rendered_view_with_filenames).and_return(annotate)
        allow(Ruby2html::RailsComponents::TemplateCompiler).to receive(:compile).and_return(nil) if fallback
        sources.each do |source, html|
          expect(render_source(source).gsub(/<!-- .*? -->/, '')).to eq(html), source
          partial = render_template({ 'spec/show.html.rb' => "h1 0\nrender 'spec/part'\nhr", 'spec/_part.html.rb' => source })
          expect(partial.gsub(/<!-- .*? -->/, '')).to eq("<h1>0</h1>#{html}<hr />"), source
        end
      end

      it "names the line of an error (#{fallback ? 'closure' : 'compiled'}#{', annotated' if annotate})" do
        allow(ActionView::Base).to receive(:annotate_rendered_view_with_filenames).and_return(annotate)
        allow(Ruby2html::RailsComponents::TemplateCompiler).to receive(:compile).and_return(nil) if fallback
        { "b 1\nraise 'x'\nensure\ni 2" => 2, "b 1\nraise ArgumentError\nrescue ArgumentError\n\nraise 'x'" => 5, "b 1\nrescue ArgumentError\nelse\nraise 'x'" => 4 }.each do |source, line|
          expect { render_source(source) }.to raise_error(ActionView::Template::Error) { |error|
            expect(error.cause.backtrace_locations.first.lineno).to eq(line), source
          }
        end
      end
    end
  end

  # `@__r2h` in a template, `__ruby2html_renderer__` in a component.
  describe 'the renderer of a template that is running' do
    let(:part) { "div { b 'part'; own = @__r2h.render; pre own.class.name; code own }" }
    let(:expected) { '<div><b>part</b><pre>ActiveSupport::SafeBuffer</pre><code><div><b>part</b></code></div>' }

    it 'renders what that template wrote so far, not the page around it' do
      expect(render_source(part)).to eq(expected)
      templates = { 'spec/show.html.rb' => "h1 'page'\nrender 'spec/part'\nrender 'spec/erb'\nhr", 'spec/_part.html.rb' => part, 'spec/_erb.html.erb' => "erb<%= render 'spec/part' %>" }
      expect(render_template(templates)).to eq("<h1>page</h1>#{expected}erb#{expected}<hr />")
    end

    it 'renders nothing when it was kept from a partial that an exception or a throw ended' do
      ['throw :out', "raise 'boom'"].each do |leave|
        page = "div { b 'before'; catch(:out) { render 'spec/part' } rescue i 'rescued' }\nh2 'after é'\npre @kept.render.inspect"
        html = render_template({ 'spec/show.html.rb' => page, 'spec/_part.html.rb' => "@kept = @__r2h\n#{leave}" })
        expect(html.sub('<i>rescued</i>', '')).to eq('<div><b>before</b></div><h2>after é</h2><pre>&quot;&quot;</pre>'), leave
      end
    end

    it 'renders the same when it was kept, not what the page wrote since' do
      part = "b 'é'\n@kept = @__r2h"
      rest = "; i 'later'; own = @kept.render; pre own }; pre @kept.render"
      page = '<b>é</b><i>later</i><pre><b>é</b></pre>'
      expect(render_template({ 'spec/show.html.rb' => "div { render 'spec/part'#{rest}", 'spec/_part.html.rb' => part })).to eq("<div>#{page}</div><pre><b>é</b></pre>")
      # Cut off the end of the page before it is asked.
      captured = "text = capture { p 'long'; render 'spec/part' }\npre @kept.render\nplain text"
      expect(render_template({ 'spec/show.html.rb' => captured, 'spec/_part.html.rb' => part })).to eq('<pre><b>é</b></pre><p>long</p><b>é</b>')
    end

    it 'keeps the page when the code left it writing elsewhere' do
      source = "b 1\n@__r2h.current_output = +'scratch'\ni 2"
      expect(render_source(source)).to eq('<b>1</b>')
      expect(render_template({ 'spec/show.html.rb' => "p 0\nrender 'spec/part'\np 3", 'spec/_part.html.rb' => source })).to eq('<p>0</p><b>1</b><p>3</p>')
    end
  end

  context 'with annotate_rendered_view_with_filenames' do
    around do |example|
      previous = ActionView::Base.annotate_rendered_view_with_filenames
      ActionView::Base.annotate_rendered_view_with_filenames = true
      example.run
    ensure
      ActionView::Base.annotate_rendered_view_with_filenames = previous
    end

    it 'wraps HTML templates in BEGIN/END comments computed at compile time' do
      html = render_source("h1 'x'")
      # FixtureResolver identifiers start with '/', real templates are relative to Rails.root.
      expect(html).to match(%r{\A<!-- BEGIN /?spec/show\.html\.rb --><h1>x</h1><!-- END /?spec/show\.html\.rb -->\z})
      expect(html).to be_html_safe
    end
  end

  context 'with the closure fallback (no Prism / unparsable source)' do
    before { allow(Ruby2html::RailsComponents::TemplateCompiler).to receive(:compile).and_return(nil) }

    it 'renders the same output' do
      html = render_template(
        { 'spec/show.html.rb' => "h1 @title\ndiv do\n  link_to 'Home', '/'\nend\np greeting" },
        assigns: { title: 'Hello' }, locals: { greeting: 'Hi' }
      )
      expect(html).to eq('<h1>Hello</h1><div><a href="/">Home</a></div><p>Hi</p>')
    end
  end

  describe 'XSS' do
    let(:evil) { '<script>alert(1)</script>' }
    let(:escaped) { '&lt;script&gt;alert(1)&lt;/script&gt;' }

    it 'escapes tag content, plain text and attribute values' do
      html = render_template(
        { 'spec/show.html.rb' => "div @evil\nplain @evil\nspan(title: @evil) { @evil }" },
        assigns: { evil: }
      )
      expect(html).not_to include('<script>')
      expect(html).to include("<div>#{escaped}</div>")
    end

    it 'does not escape html_safe content passed to plain' do
      html = render_source("plain '<br>'.html_safe")
      expect(html).to eq('<br>')
    end

    it 'escapes link text but not the generated anchor' do
      html = render_source("link_to @evil, '/'", assigns: { evil: })
      expect(html).to eq(%(<a href="/">#{escaped}</a>))
    end
  end
end
