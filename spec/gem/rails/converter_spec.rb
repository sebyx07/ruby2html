# frozen_string_literal: true

require 'rails_helper'
require_relative 'support/template_rendering'

# An ERB template and what the converter makes of it, both rendered by
# ActionView: the pages have to be the same but for whitespace nobody sees.
RSpec.describe Ruby2html::Converter do
  include TemplateRendering

  inline = 'a|abbr|b|button|code|em|i|input|label|select|small|span|strong|sup|svg|textarea|turbo-frame'
  let(:inline_start) { / ?(<(?:#{inline})\b[^>]*>) ?/ }
  let(:inline_end) { %r{ (</(?:#{inline})>)} }
  let(:block_tag) { %r{ ?(</?(?!(?:#{inline})\b)[a-z][^>]*>) ?} }

  # JRuby's Nokogiri has no HTML5 parser. Both sides of a comparison go through the same one.
  html5 = defined?(Nokogiri::HTML5)
  define_method(:parse) do |html|
    parser = html5 ? Nokogiri::HTML5 : Nokogiri::HTML4
    html = first_attributes(html) unless html5
    html.match?(/<html/i) ? parser.parse(html) : parser.fragment(html)
  end

  # Of attributes with the same name a browser takes the first, JRuby's parser the last.
  # Not in what only looks like a tag: a script, a comment.
  def first_attributes(html)
    html.gsub(%r{<(script|style|textarea|title)\b(?>(?:="[^"]*"|[^>])*)>.*?</\1>|<!--.*?-->|<[a-z][^\s>]*(?:\s+[^\s=>]+(?:="[^"]*")?)+\s*>}mi) do |tag|
      next tag if $1 || tag.start_with?('<!--')

      names = Set.new
      tag.gsub(/\s+([^\s=>]+)(?:="[^"]*")?/) { |attribute| names.add?($1) ? attribute : '' }
    end
  end

  def needs_prism
    skip 'converting ERB needs Prism' unless described_class::RubyCode.prism?
  end

  it 'is compared by the first of two attributes, and by the whole text of a script' do
    text = '<script>"<i id="a" id="b">"</script><script title="</script>">"<i id="a" id="b">"</script><!-- <i id="a" id="b"> -->'
    expect(first_attributes(%(<i id="a" class="c" id="b" hidden>#{text}</i>))).to eq(%(<i id="a" class="c" hidden>#{text}</i>))
  end

  # The document without indentation: whitespace next to block-level tags goes,
  # any other run of it is one space, outside of inline elements. Attributes
  # are in alphabetical order, and an empty one is none: `id: nil`.
  def normalize(html)
    document = parse(html)
    document.traverse do |node|
      if node.element?
        attributes = node.attribute_nodes.sort_by(&:name).to_h { |attribute| [attribute.name, attribute.value.squish] }
        node.keys.each { |name| node.delete(name) }
        attributes.each { |name, value| node[name] = value unless value.empty? }
      elsif (node.text? || node.cdata?) && !%w[pre textarea].include?(node.parent.name)
        node.content = node.content.gsub(/[ \n\t]+/, ' ')
      end
    end
    html = document.to_html(save_with: Nokogiri::XML::Node::SaveOptions::AS_HTML) # HTML4 would be indented
    html = html.gsub(inline_end, '\1 ').gsub(inline_start) { |tag| tag.end_with?(' ') ? " #{$1}" : tag }
    html.squeeze(' ').gsub(block_tag, '\1').gsub(/(<!--) ?| ?(-->) ?/, '\1\2').strip
  end

  def expect_same_page(source, partial: true, **options)
    needs_prism
    code = described_class.convert(source, partial:)
    erb = render_template({ 'spec/show.html.erb' => source, 'spec/_card.html.erb' => '<p><%= text %> <%= yield %></p>' }, **options)
    ruby = render_template({ 'spec/show.html.rb' => code, 'spec/_card.html.erb' => '<p><%= text %> <%= yield %></p>' }, **options)
    expect(normalize(ruby)).to eq(normalize(erb)), -> { "#{code}\nrenders\n#{ruby}\ninstead of\n#{erb}" }
    preformatted = [ruby, erb].map { |html| parse(html).css('pre, textarea').map(&:text) }
    expect(preformatted.first).to eq(preformatted.last)
  end

  {
    'text and output, escaped and raw' => <<~ERB,
      <h1><%= '<b>' %></h1>
      <p>a &amp; <%= 'x < y' %> <%= '<i>z</i>'.html_safe %>, <%= raw '<b>r</b>' %><%== '<b>s</b>' %></p>
      <p><%= nil %></p><p><%= 1.5 %> <%= :sym %> <%= true %></p>
      <p><%= 'if' if 1 > 0 %><%= 'unless' unless 1 > 0 %></p>
    ERB
    'helpers' => <<~ERB,
      <nav>
        <%= link_to 'Home', '/', class: 'a' %>
        <%= link_to 'Two', '/2' if 1 > 0 %>
        <%= link_to '/3' do %>
          <i class="icon"></i> Three
        <% end %>
        <%= link_to('/4') { image_tag '/a.png' } %>
        <%= button_to 'Go', '/go', method: :delete %>
      </nav>
      <p><%= number_to_currency(3) %> <%= pluralize 2, 'comment' %></p>
      <p><%= [link_to('a', '/a'), link_to('b', '/b')].join(', ').html_safe %></p>
      <td><%= 1 > 2 ? link_to('a', '/a') : 'none' %></td>
      <%= content_tag :div, link_to('in', '/in'), class: 'x' %>
      <%= content_tag :section, class: 'y' do %><p>a <%= link_to 'b', '/b' %></p><% end %>
      <%= tag.aside(id: 'z') do %>aside<% end %>
      <%= select_tag :s, options_for_select([%w[A a], %w[B b]], 'b') %>
      <%= label :post, :title %>
    ERB
    'partials with and without a block' => <<~ERB,
      <%= render 'spec/card', text: '<1>' %>
      <%= render layout: 'spec/card', locals: { text: 2 } do %><b>in</b> <%= link_to 'c', '/c' %><% end %>
      <% card = render('spec/card', text: 3) %>
      <div><%= card %></div>
    ERB
    'collections of check boxes and radio buttons' => <<~ERB,
      <% sizes = [['s', 'Small & <b>'], ['l', 'Large']] %>
      <%= form_with url: '/', scope: :post do |f| %>
        <%= f.collection_check_boxes(:a, sizes, :first, :last) { |b| b.label { b.check_box + b.text } } %>
        <%= f.collection_check_boxes :b, sizes, :first, :last do |b| %>
          <div><%= b.check_box %></div>
          <%= b.label { b.check_box + b.text } %>
          <%= b.label(class: 'x') do %><%= b.check_box(class: 'y') %> <%= b.text %><% end %>
        <% end %>
        <%= f.collection_radio_buttons :c, sizes, :first, :last do |f| %><p><%= f.radio_button %> <%= f.label %></p><% end %>
        <%= f.collection_radio_buttons :d, sizes, :first, :last %>
        <%= f.label :a %>
      <% end %>
      <%= collection_check_boxes(:post, :e, sizes, :first, :last) do |b| %><i><%= b.value %></i><%= b.label %><% end %>
    ERB
    'captured content' => <<~ERB,
      <% content_for :side do %><p>a <%= 'b' %></p><% end %>
      <% content_for :side, 'plain <' %>
      <% box = capture do %><em>c</em><% end %>
      <div><%= content_for :side %></div><div><%= box %><%= box %></div>
      <div><%= content_for?(:nope) ? content_for(:nope) : 'none' %></div>
    ERB
    'a form' => <<~ERB,
      <%= form_with url: '/posts', scope: :post, class: 'form' do |f| %>
        <div class="field">
          <%= f.label :title, 'T <' do %>Title <abbr title="required">*</abbr><% end %>
          <%= f.text_field :title, required: true %>
          <%= f.select :kind, %w[a b] %>
          <small><%= f.field_id :title %></small>
          <%= content_tag :p, f.label(:body) %>
          <%= f.label(:x) + f.text_area(:x) %>
        </div>
        <%= f.fields_for :tag do |g| %><%= g.text_field :name %><% end %>
        <% f.object_name.to_s.each_char do |c| %><%= c %><% end %>
        <%= f.button do %><b>Save</b><% end %>
      <% end %>
      <%= form_tag '/search' do %><%= text_field_tag :q %> <%= submit_tag 'Go' %><% end %>
    ERB
    'control flow' => <<~ERB,
      <ul>
        <% %w[a b].each_with_index do |item, index| %>
          <li class="<%= 'first' if index.zero? %>"><%= item %><% if index > 0 %>, last<% end %></li>
        <% end %>
      </ul>
      <p>Tags:
        <% %w[x y].each do |name| %>
          <span><%= name %></span>
        <% end %>
        end
      </p>
      <% case 2 %>
      <% when 1 %><p>one</p>
      <% when 2 %><p>two</p>
      <% end %>
      <% if 1 > 2 %><p>a</p><% elsif 2 > 1 %><p>b</p><% else %><p>c</p><% end %>
      <% unless 1 > 2 %>u<% end %>
    ERB
    'tag.attributes with names nobody sees' => <<~ERB,
      <% [{ id: nil }, { id: 'later', title: nil, lang: 'x' }, { class: %w[b c], title: 'y' }].each do |more| %>
        <i id="first" class="a <%= nil %>" <%= tag.attributes(**more) %>>x</i>
      <% end %>
    ERB
    'variables and jumps' => <<~ERB,
      <div><% total = 0 %><% [1, 2, 3].each do |n| %><% next if n == 2 %><p><% total += n %><%= n %></p><% end %></div>
      <p><%= total %></p>
      <% [1, 2].each do |n| %><p><% last ||= n %></p><b id="b<%= last %>"><%= last.inspect %></b><% end %>
      <p><% name = 'text' %></p><p><% 3.times do |n| %><%= n if n > 9 %><% end %></p><p><% box = capture do %>x<% end %></p>
    ERB
    'attributes' => <<~ERB,
      <% on = true; off = nil; url = '/?a=1&b="2"' %>
      <a href="<%= url %>" title="<%= 'say "x"' %>" class="btn <%= 'on' if on %> <%= 'off' if off %>">a</a>
      <a class="<%= class_names('a', '[&>p]:b': on, c: off) %> d" data-url="<%= url %>" data-<%= 'dyn' %>-x="1">b</a>
      <input type="checkbox" <%= 'checked' if on %> <%= 'disabled' if off %><%= ' required' if on %>>
      <input value="<%= off.nil? %>" data-on="<%= !on %>" max="<%= 1 > 2 %>">
      <input <% if on %>id="y" value="1"<% else %>id="n"<% end %> <%= tag.attributes(aria: { label: 'L' }, max: 3) %>>
      <i title="<%= h 'a < b' %>" lang="<%= truncate("it's < that", length: 9) %>">c</i>
      <i id="a-<% if off %>1<% else %>2<% end %>" data-json='<%= raw({ a: 1 }.to_json) %>'></i>
    ERB
    'script, style and comments' => <<~ERB,
      <script>
        var a = <%= raw [1, '</b>'].to_json %>, b = "<%= 'x < "y"' %>", c = '<%= j "it's" %>';
        <% if 1 > 0 %>
        if (a < b && c) { d("\\n"); }
        <% end %>
      </script>
      <%= javascript_tag do %>
        e('<%= 1 %>' > 2);
      <% end %>
      <style>a > b { width: <%= 5 %>px }</style>
      <!-- <%= 'c' %> --><!--[if IE]><p>ie</p><![endif]-->
    ERB
    'preformatted text' => <<~ERB,
      <pre>
        a
      <% [1, 2].each do |n| %>
        n <%= n %>
      <% end %>
      </pre>
      <textarea>
        <%= 'x < y' %>
      </textarea>
    ERB
    'svg' => <<~ERB
      <svg viewBox="0 0 24 24"><defs><linearGradient id="g"><stop offset="1"/></linearGradient></defs>
        <% [1, 2].each do |n| %><path d="M<%= n %> 0"/><% end %><text>a <tspan>b</tspan></text></svg>
    ERB
  }.each do |name, source|
    it("renders #{name} as ERB does") { expect_same_page(source) }
  end

  it 'gives a builder passed to a partial the same form, whichever of the two files is converted' do
    needs_prism
    erb = {
      'spec/show.html.erb' => "<%= form_with url: '/' do |f| %><section><%= render 'spec/fields', f: f %></section>" \
                              "<%= f.fields_for :a do |g| %><%= render 'spec/fields', f: g %><% end %><% end %>",
      'spec/_fields.html.erb' => '<div class="field"><%= f.text_field :name %></div><% x = f.label(:b) %><i><%= x %></i>' \
                                 '<%= content_tag :b, f.label(:c) %><p><%= f.object_name %></p>'
    }
    ruby = erb.to_h { |path, source| [path.sub('.erb', '.rb'), described_class.convert(source, partial: path.include?('_'))] }
    page = normalize(render_template(erb))
    expect(page).to match(%r{<div class="field"><input[^>]*></div><i><label[^>]*>B</label></i><b><label[^>]*>C</label></b>})
    [ruby, erb.first(1).to_h.merge(ruby.drop(1).to_h), ruby.first(1).to_h.merge(erb.drop(1).to_h)].each do |templates|
      expect(normalize(render_template(templates))).to eq(page)
    end
  end

  it 'uses the locals of a partial and the helpers of a view' do
    needs_prism
    source = "<h2><%= title %></h2><%= render 'spec/card', text: title %>"
    expect_same_page(source, locals: { title: 'a < b' })

    controller = template_controller('spec/show.html.erb' => source, 'spec/_card.html.erb' => '<p><%= text %></p>',
                                     'spec/new.html.rb' => described_class.convert(source, partial: false))
    controller.helper(Module.new { def title = 'from the helper' })
    expect(controller.render(template: 'spec/show', layout: false)).to include('<h2>from the helper</h2>')
    expect(controller.render(template: 'spec/new', layout: false)).to eq(controller.render(template: 'spec/show', layout: false))
  end

  # What `convert --write` and llms.txt say about the originals
  it 'is not what Rails renders while the .html.erb file is there' do
    Dir.mktmpdir do |views|
      render = -> { ActionView::Base.with_empty_template_cache.with_view_paths([views]).render(template: 'page', formats: [:html]) }
      File.write("#{views}/page.html.erb", 'old')
      File.write("#{views}/page.html.rb", "plain 'new'")
      expect(render.call).to eq('old')
      File.delete("#{views}/page.html.erb")
      expect(render.call).to eq('new')
    end
  end

  it 'keeps strict locals' do
    needs_prism
    templates = { 'spec/show.html.erb' => "<%= render 'spec/box', title: 'T' %>" }
    box = "<%# locals: (title:, size: 1) -%>\n<b><%= title %></b><%= size %>"
    erb = render_template({ **templates, 'spec/_box.html.erb' => box })
    expect(render_template({ **templates, 'spec/_box.html.rb' => described_class.convert(box) })).to eq(erb)
    expect { render_template({ 'spec/show.html.erb' => "<%= render 'spec/box' %>", 'spec/_box.html.rb' => described_class.convert(box) }) }
      .to raise_error(ActionView::Template::Error, /missing (?:local|keyword): :?title/) # keyword: Rails on JRuby
  end

  describe 'the templates of this repository' do
    def convert_file(path)
      needs_prism if path.end_with?('.erb')
      described_class.convert(File.read(Rails.root.join(path)), erb: path.end_with?('.erb'), partial: File.basename(path).start_with?('_'))
    end

    # The app's own controller, so its helpers and partials are there.
    def render_with(template, source, assigns: {}, **options)
      controller = Class.new(ApplicationController)
      controller.prepend_view_path(ActionView::FixtureResolver.new(template => source))
      controller.render(template: 'spec/show', layout: false, assigns:, **options)
    end

    Dir[Rails.root.join('app/views/**/*.html.erb')].map { |path| path.delete_prefix("#{Rails.root}/") }.each do |path|
      next if path.include?('/layouts/')

      it "renders #{path} as ERB does" do
        assigns = { items: [{ title: 'a < b' }], complex_data: BenchmarkController::COMPLEX_DATA }
        erb = render_with('spec/show.html.erb', File.read(Rails.root.join(path)), assigns:)
        ruby = render_with('spec/show.html.rb', convert_file(path), assigns:)
        expect(normalize(ruby)).to eq(normalize(erb))
      end
    end

    %w[application mailer].each do |layout|
      it "renders app/views/layouts/#{layout}.html.erb as ERB does" do
        page = "<% content_for :title, 'T <' %><% content_for :head do %><meta name=\"x\"><% end %><p>page</p>"
        source = File.read(Rails.root.join("app/views/layouts/#{layout}.html.erb"))
        erb, ruby = { 'erb' => source, 'rb' => convert_file("app/views/layouts/#{layout}.html.erb") }.map do |handler, code|
          template_controller('spec/show.html.erb' => page, "layouts/spec.html.#{handler}" => code).render(template: 'spec/show', layout: 'spec')
        end
        expect(normalize(erb)).to include('<p>page</p>')
        expect(normalize(ruby)).to eq(normalize(erb))
      end
    end

    Dir[Rails.root.join('public/*.html')].map { |path| path.delete_prefix("#{Rails.root}/") }.each do |path|
      it "renders #{path} as it is" do
        ruby = render_source(convert_file(path))
        expect(normalize(ruby)).to eq(normalize(File.read(Rails.root.join(path))))
      end
    end
  end

  # Random fragments that leave out end tags, also at the end of a branch or a
  # loop, read by an HTML5 parser before and after: each text has to be in the
  # same elements. Most are rejected; the others show that is enough.
  describe 'optional end tags' do
    # What may be in what; in any other element, +flow+ may.
    flow = %i[text br hr div section b b x-y x-y ins p p p ul dl table select button object ruby datalist]
    content = { ul: %i[li], ruby: %i[text rt rt rp], datalist: %i[option], dl: %i[dt dd], table: %i[tbody tr tr td], tbody: %i[tr], tr: %i[td th],
                select: %i[option optgroup], optgroup: %i[option], option: %i[text] }
    generate = lambda do |random, depth, parent|
      Array.new(random.rand(1..3)) do
        inside = ->(name) { generate.call(random, [depth - 1, 0].max, name) }
        case random.rand(depth.zero? ? 3..9 : 0..9)
        when 0 then "<% if #{%w[x y].sample(random:)} %>#{inside.call(parent)}<% end %>"
        when 1 then "<% if #{%w[x y].sample(random:)} %>#{inside.call(parent)}<% else %>#{inside.call(parent)}<% end %>"
        when 2 then "<% 2.times do %>#{inside.call(parent)}<% end %>"
        else
          name = content.fetch(parent, depth.zero? ? %i[text] : flow).sample(random:)
          next %w[a b c].sample(random:) if name == :text
          next "<#{name}>" if %i[br hr].include?(name)

          end_tag = !described_class::Parser::ENDED_BY.key?(name.to_s) || random.rand(4).zero?
          "<#{name}>#{inside.call(name)}#{"</#{name}>" if end_tag}"
        end
      end.join
    end

    places = lambda do |html|
      Nokogiri::HTML5("<!doctype html>#{html}").xpath('//body//text()[normalize-space()]|//br|//hr').map do |node|
        [node.name, node.text, node.ancestors.map(&:name)]
      end
    end

    it 'does not put what an ended element had open somewhere else' do
      source = '<p><x-y><dl></dl></x-y><x-y><p></x-y><div><br></div>'
      expect { described_class.convert(source) }.to raise_error(described_class::Error, /add the missing <.p>/)
      expect(described_class.convert('<p><x-y><dl></dl></x-y><x-y><p></p></x-y><div><br></div></p>')).to end_with("  div do\n    br\n  end\nend\n")
    end

    it 'ends elements where an HTML5 parser does' do
      skip 'Nokogiri has no HTML5 parser on JRuby' unless html5
      needs_prism
      random = Random.new(RSpec.configuration.seed)
      converted = Array.new(1000) { generate.call(random, 3, :flow) }.count do |source|
        code = described_class.convert(source)
        [true, false].product([true, false]).each do |x, y|
          erb = ERB.new(source).result_with_hash(x:, y:)
          ruby = Ruby2html::Render.new(nil) { eval(code, binding, 'converted.html.rb') }.render
          expect(places.call(ruby)).to eq(places.call(erb)), -> { "#{source}\nx=#{x} y=#{y}\n#{code}\nrenders\n#{ruby}\ninstead of\n#{erb}" }
        end
        true
      rescue Ruby2html::Converter::Error
        false
      end
      expect(converted).to be > 300
    end
  end
end
