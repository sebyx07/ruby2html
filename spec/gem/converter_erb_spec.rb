# frozen_string_literal: true

require 'erb'
require_relative 'render_spec_helper'

RSpec.describe Ruby2html::Converter, 'with ERB' do
  before do
    skip 'needs Prism' unless described_class::RubyCode.prism?
  end

  def convert(source, **options)
    described_class.convert(source, **options)
  end

  # `source => code` examples; the code is compared without its last newline.
  def self.it_converts(examples, **options)
    examples.each do |source, code|
      it("converts #{source.inspect}") { expect(convert(source, **options)).to eq(code.empty? ? '' : "#{code}\n") }
    end
  end

  describe 'output' do
    it_converts({
      '<%= x %>' => 'plain x',
      '<%= @x.y(1)[2] -%>' => 'plain @x.y(1)[2]',
      '<%= t ".x", a: 1 %>' => "plain t('.x', a: 1)",
      '<%= x.map &:to_s %>' => 'plain x.map(&:to_s)',
      '<%= a ? "b" : c %>' => "plain a ? 'b' : c",
      '<%= a || b && c %>' => 'plain a || b && c',
      '<%= (a and b) %>' => 'plain((a and b))',
      '<%= [1, 2] %>' => 'plain [1, 2]',
      '<%= -x %>' => 'plain(-x)',
      '<%= x rescue "" %>' => "plain((x rescue ''))",
      '<%= x if y %>' => 'plain x if y',
      '<%= t ".x" unless y? 1 %>' => "plain t('.x') unless y? 1",
      '<%= items.map do |i| i.name end.join %>' => 'plain items.map { |i| i.name }.join',
      '<%= yield %>' => 'plain yield',
      '<%= yield :head %>' => 'plain yield(:head)',
      '<%== x %>' => 'component x',
      '<%= raw x %>' => 'plain raw(x)',
      '<%= raw(foo 1) %>' => 'plain raw(foo 1)',
      '<%= x.html_safe %>' => 'plain x.html_safe',
      '<%= %>x' => "plain 'x'",
      '<%= # nothing %>' => '',
      '<%= "it\'s #{x["a"]}" %>' => %q(plain "it's #{x['a']}")
    })

    it 'is the content argument of an element it is alone in' do
      expect(convert(<<~ERB)).to eq(<<~RUBY)
        <h1 class="x"><%= t('.x') %></h1>
        <h1><%= t '.x', a: 1 %></h1>
        <p>
          <%= a ? b : c %>
        </p>
        <p><%= x if y %></p>
        <p><%== x %></p>
        <p>a <%= x %></p>
        <main id="m"><%= yield %></main>
        <h2><%= render :undefined, user: %></h2>
      ERB
        h1 t('.x'), class: 'x'
        h1 t('.x', a: 1)
        p a ? b : c
        p do
          plain x if y
        end
        p do
          component x
        end
        p do
          plain 'a '
          plain x
        end
        main(yield, id: 'm')
        h2 do
          render(:undefined, user:)
        end
      RUBY
    end

    it 'keeps code of several lines, indented for where it is' do
      expect(convert(<<~ERB)).to eq(<<~RUBY)
        <div>
          <% x = 1
             y = 2 %>
          <p>
            <%= link_to 'a',
                        url(1,
                            2) %>
          </p>
          <%=
            number_to_currency(
              x
            )
          %>
        </div>
      ERB
        div do
          x = 1
          y = 2
          p do
            link_to 'a',
                    url(1,
                        2)
          end
          plain number_to_currency(
            x
          )
        end
      RUBY
    end

    it 'does not indent the lines of a string' do
      expect(convert("<p><%= foo \"a\n  b\", <<~X\n  c\nX\n%></p>")).to eq("p do\n  plain foo('a\n  b', <<~X)\n  c\nX\nend\n")
    end
  end

  describe 'helpers that write themselves' do
    it_converts({
      '<%= link_to "a", b, class: "c" %>' => "link_to 'a', b, class: 'c'",
      '<p><%= link_to "a", b %></p>' => "p do\n  link_to 'a', b\nend",
      '<%= render "x", y: 1 %>' => "render 'x', y: 1",
      '<%= image_tag("a.png") if b %>' => "image_tag('a.png') if b",
      '<%= button_to("a", b) { "c" } %>' => "button_to('a', b) { 'c' }",
      '<%= link_to(b) { image_tag "c" } %>' => "link_to(b) { image_tag 'c' }",
      '<% content_for :a, "b" %>' => "content_for :a, 'b'",
      '<%= content_for :a %>' => 'plain content_for(:a)',
      '<title><%= content_for(:a) || "b" %></title>' => "title content_for(:a) || 'b'",
      '<% provide(:a, "b") %>' => "provide(:a, 'b')",
      '<% concat a %>' => 'concat a',
      '<%= link_to a do %>b<% end %>' => "link_to a do\n  plain 'b'\nend",
      '<% cache a do %><p>b</p><% end %>' => "cache a do\n  p 'b'\nend",
      '<% content_for :a do %><p>b</p><% end %>' => "content_for :a do\n  p 'b'\nend",
      '<%= render(A.new) do |c| %><% c.with_b { "x" } %><% end %>' => "render(A.new) do |c|\n  c.with_b { 'x' }\nend"
    })

    # Their return value is nil in a template, the view's own helper returns the HTML.
    context 'where their value is needed' do
      it_converts({
        '<%= content_tag :p, link_to("a", b) %>' => "plain content_tag(:p, self.link_to('a', b))",
        '<%= link_to("a", b) + "c" %>' => "plain self.link_to('a', b) + 'c'",
        '<%= link_to image_tag("a"), b %>' => "link_to self.image_tag('a'), b",
        '<% x = render "a" %><%= x %>' => "x = self.render 'a'\nplain x",
        '<%= [link_to(a, b), c].join.html_safe %>' => 'plain [self.link_to(a, b), c].join.html_safe',
        '<%= xs.map { |x| link_to x, x } %>' => 'plain xs.map { |x| self.link_to x, x }',
        '<a title="<%= render "a" %>"></a>' => "a title: self.render('a')",
        '<%== render "a" %>' => "component self.render('a')",
        '<% link_to "a", b %>' => "self.link_to 'a', b"
      })
    end

    it 'turns a choice between them into branches' do
      expect(convert('<td><%= a ? link_to(b, c) : (d ? image_tag("e") : "-") %></td>')).to eq(<<~RUBY)
        td do
          if a
            link_to(b, c)
          else
            if d
              image_tag('e')
            else
              plain '-'
            end
          end
        end
      RUBY
    end
  end

  describe 'other helpers with a block' do
    it 'gives the block to the helper, not to plain' do
      expect(convert(<<~ERB)).to eq(<<~RUBY)
        <%= content_tag :div, class: "a" do %>
          <p>b</p>
        <% end %>
        <%= turbo_frame_tag(c) do |d| %><%= d %><% end %>
        <%= tag.p do %>x<% end %>
      ERB
        plain content_tag(:div, class: 'a') {
          p 'b'
        }
        plain turbo_frame_tag(c) { |d|
          plain d
        }
        plain tag.p {
          plain 'x'
        }
      RUBY
    end

    it 'keeps the text of a script raw' do
      expect(convert("<%= javascript_tag nonce: true do %>\n  if (a < b) {\n    c('<%= j d %>');\n  }\n<% end %>\n")).to eq(<<~RUBY)
        plain javascript_tag(nonce: true) {
          component <<~JS
            if (a < b) {
              c('\#{h(j(d))}');
            }
          JS
        }
      RUBY
    end
  end

  describe 'forms' do
    # The builder of a collection returns its markup, also under the name of the form's.
    it 'prints what the builder of collection_check_boxes returns' do
      expect(convert(<<~ERB)).to eq(<<~RUBY)
        <%= form_with model: @post do |f| %>
          <%= f.collection_check_boxes(:a, x, :id, :to_s) { |b| b.label { b.check_box + b.text } } %>
          <%= f.collection_check_boxes :b, x, :id, :to_s do |b| %>
            <li><%= b.check_box %></li>
            <%= b.label { b.check_box + b.text } %>
          <% end %>
          <%= f.collection_radio_buttons :c, x, :id, :to_s do |f| %><%= f.radio_button %><% end %>
          <%= f.label :c %>
        <% end %>
      ERB
        form_with model: @post do |f|
          f.collection_check_boxes(:a, x, :id, :to_s) { |b| b.label { b.check_box + b.text } }
          plain ' '
          f.collection_check_boxes :b, x, :id, :to_s do |b|
            li b.check_box
            plain b.label { b.check_box + b.text }
          end
          plain ' '
          f.collection_radio_buttons :c, x, :id, :to_s do |f|
            plain f.radio_button
          end
          plain ' '
          f.label :c
        end
      RUBY
    end

    it 'calls the builder of form_with, which writes itself, and prints any other' do
      expect(convert(<<~ERB)).to eq(<<~RUBY)
        <%= form_with model: @post do |f| %>
          <div><%= f.label :title %></div>
          <div><%= f.text_field :title, class: "x" %></div>
          <p><%= f.object.title %> <%= f.field_id :title %></p>
          <%= f.fields_for :tags do |g| %>
            <div><%= g.text_field :name %></div>
          <% end %>
          <% @tags.each do |f| %><p><%= f.label :x %></p><% end %>
          <div><%= content_tag :p, f.label(:x) %></div>
          <%= f.label :a do %><i>b</i><% end %>
        <% end %>
        <%= form_for @post do |f| %><%= f.submit "Go" %><% end %>
        <p><%= form.text_field :title %></p>
      ERB
        form_with model: @post do |f|
          div do
            f.label :title
          end
          div do
            f.text_field :title, class: 'x'
          end
          p do
            plain f.object.title
            plain ' '
            plain f.field_id(:title)
          end
          f.fields_for :tags do |g|
            div do
              g.text_field :name
            end
          end
          @tags.each do |f|
            p f.label(:x)
          end
          div content_tag(:p, capture { f.label(:x) })
          f.label :a do
            i 'b'
          end
        end
        plain form_for(@post) { |f|
          plain f.submit('Go')
        }
        p do
          plain form.text_field(:title)
        end
      RUBY
    end

    # That of form_with writes itself in a partial too, any other returns: `plain` does for both.
    it 'takes a builder passed to the template for either kind' do
      expect(convert(<<~ERB)).to eq(<<~RUBY)
        <div><%= f.text_field :name %></div>
        <% label = f.label(:name) %>
        <%= f.fields_for :tags do |g| %><p><%= g.label :x %></p><% end %>
        <p title="<%= f.object_name %>"><%= f.object.name %></p>
        <p><%= item.label %></p><p><%= item.select(:a) %></p>
        <p><%= @address.text_field :city %></p>
      ERB
        div do
          plain f.text_field(:name)
        end
        label = capture { plain(f.label(:name)) }
        plain f.fields_for(:tags) { |g|
          p do
            plain g.label(:x)
          end
        }
        p f.object.name, title: f.object_name
        p item.label
        p item.select(:a)
        p do
          plain @address.text_field(:city)
        end
      RUBY
      expect(convert('<%# locals: (form:) %><p><%= form.submit %></p>')).to end_with("p do\n  plain form.submit\nend\n")
    end

    it 'prints what a method it does not know returns, if it returns' do
      expect(convert('<%= form_with model: @post do |f| %><p><%= f.rating :stars %></p><p><%= f.object_name %></p><% end %>')).to eq(<<~RUBY)
        form_with model: @post do |f|
          p do
            plain f.rating(:stars)
          end
          p f.object_name
        end
      RUBY
    end
  end

  describe 'control flow' do
    it 'becomes the same control flow' do
      expect(convert(<<~ERB)).to eq(<<~RUBY)
        <ul>
          <% @posts.each_with_index do |post, i| -%>
            <li><%= post.title %></li>
          <%- end -%>
        </ul>
        <% if a && can?(:b, c) %>
          <p>1</p>
        <% elsif d %>
          <p>2</p>
        <% else %>
          <p>3</p>
        <% end %>
        <% unless e %><p>4</p><% end %>
        <% case f %>
        <% when 1, 2 %>
          <p>5</p>
        <% else %>
          <p>6</p>
        <% end %>
        <% while g { |h| h } %><p>7</p><% end %>
        <% begin %><p>8</p><% rescue X => x %><p>9</p><% ensure %><% h %><% end %>
        <% i.each { |j| %><p>10</p><% } %>
        <% k; l = 1 %>
      ERB
        ul do
          @posts.each_with_index do |post, i|
            li post.title
          end
        end
        if a && can?(:b, c)
          p '1'
        elsif d
          p '2'
        else
          p '3'
        end
        unless e
          p '4'
        end
        case f
        when 1, 2
          p '5'
        else
          p '6'
        end
        while g { |h| h }
          p '7'
        end
        begin
          p '8'
        rescue X => x
          p '9'
        ensure
          h
        end
        i.each { |j|
          p '10'
        }
        k; l = 1
      RUBY
    end

    it 'closes optional end tags inside a branch' do
      expect(convert('<ul><% a.each do |b| %><li><%= b %><% end %></ul>')).to eq("ul do\n  a.each do |b|\n    li b\n  end\nend\n")
    end

    # ruby2html writes the end tag at the end of the branch. Without one a
    # browser ends the element there only if what follows ends it.
    {
      '<div><% if x %><p>a<% end %></div>' => "div do\n  if x\n    p 'a'\n  end\nend",
      '<div><% if x %><p>a<% end %> <% y %><!-- b --><ul></ul></div>' =>
        "div do\n  if x\n    p 'a'\n  end\n  y\n  html_comment 'b'\n  ul\nend",
      '<ul><% if x %><li>a<% else %><li>b<% end %><li>c</ul>' =>
        "ul do\n  if x\n    li 'a'\n  else\n    li 'b'\n  end\n  li 'c'\nend",
      '<ul><% if x %><li>a<% end %><% if y %><li>b<% end %></ul>' =>
        "ul do\n  if x\n    li 'a'\n  end\n  if y\n    li 'b'\n  end\nend",
      '<table><% x.each do |y| %><tr><td>a<td><%= y %><% end %></table>' =>
        "table do\n  x.each do |y|\n    tr do\n      td 'a'\n      td y\n    end\n  end\nend",
      '<div><% if x %><p>a<% end %><%= form_with(model: y) do |f| %><% end %></div>' =>
        "div do\n  if x\n    p 'a'\n  end\n  form_with(model: y) do |f|\n  end\nend",
      '<div><% content_for :x do %><p>a<% end %>b</div>' => "div do\n  content_for :x do\n    p 'a'\n  end\n  plain 'b'\nend",
      '<div><% cache x do %>a<p>b<% end %></div>' => "div do\n  cache x do\n    plain 'a'\n    p 'b'\n  end\nend"
    }.each do |source, code|
      it("ends the element with the branch in #{source.inspect}") { expect(convert(source)).to eq("#{code}\n") }
    end

    {
      "<div>\n<% if x %><p><% end %>text</div>" => 'p',
      "<div>\n<% if x %><p>a<% end %> <%= y %></div>" => 'p',
      "<div>\n<% if x %><p>a<% end %><b>b</b></div>" => 'p',
      "<div>\n<% if x %><p>a<% end %><br></div>" => 'p',
      "<div>\n<% if x %><p>a<% else %><p>b</p><% end %>c</div>" => 'p',
      "<div>\n<% if x %><p>a<% end %><% if y %>b<% end %></div>" => 'p',
      "<div>\n<% if x %><% if y %><p>a<% end %><% end %>b</div>" => 'p',
      "<div>\n<% if x %><p>a<% end %><%= link_to 'b', c do %><div></div><% end %></div>" => 'p',
      "<div>\n<% x.each do |y| %><%= y %><p>a<% end %></div>" => 'p',
      "<div>\n<% while x %><% if y %><b></b><% end %><p>a<% end %></div>" => 'p',
      "<div><a>\n<% if x %><p>a<% end %></a>b</div>" => 'p',
      "<ul>\n<% if x %><li>a<% end %><ul></ul></ul>" => 'li',
      "<table>\n<% if x %><tr><td>a<% end %><td>b</table>" => 'tr',
      "<select>\n<% if x %><optgroup label=a><option>a<% end %><option>b</select>" => 'optgroup'
    }.each do |source, name|
      it "reports the end tag missing in #{source.inspect}" do
        expect { convert(source) }
          .to raise_error(described_class::Error, "line 2: add the missing </#{name}>: what follows may still be inside the <#{name}>")
      end
    end

    it 'reports an element that a helper in it ends' do
      expect { convert("<div>\n<p>a <b><%= button_to 'b', c %></b></div>") }
        .to raise_error(described_class::Error, 'line 2: add the missing </p>: a <div> inside already ends the <p>')
      expect(convert('<div><p>a <i><% content_for :b do %><div></div><% end %></i></div>')).to include("content_for :b do\n        div\n")
    end

    it 'may open several blocks in one tag that one tag closes' do
      expect(convert('<% a.each do |b| b.each do |c| %><p></p><% end end %>'))
        .to eq("a.each do |b| b.each do |c|\n  p\nend end\n")
    end
  end

  # In ERB the whole template is one scope; `div do ... end` is one of its own.
  describe 'variables' do
    it_converts({
      '<div><% x = 1 %></div><%= x %>' => "x ||= nil\ndiv do\n  x = 1\n  nil\nend\nplain x",
      '<div><% x = 1 %><%= x %></div>' => "div do\n  x = 1\n  plain x\nend",
      '<% x = 1 %><div><% x = 2 %>a</div><%= x %>' => "x = 1\ndiv do\n  x = 2\n  plain 'a'\nend\nplain x",
      '<ul><li><% x = 1 %>a</li><li id="<%= x %>">b</li></ul>' =>
        "ul do\n  x ||= nil\n  li do\n    x = 1\n    plain 'a'\n  end\n  li 'b', id: x\nend",
      '<% if y %><p><% x, z = 1, 2 %></p><% end %><%= x + z %>' =>
        "x ||= nil\nz ||= nil\nif y\n  p do\n    x, z = 1, 2\n    nil\n  end\nend\nplain x + z",
      '<% y.each do |x| %><p><% z = x %></p><%= z %><% end %><% z = 3 %>' =>
        "y.each do |x|\n  z ||= nil\n  p do\n    z = x\n    nil\n  end\n  plain z\nend\nz = 3",
      '<% y.each do |x| %><p><% x = 2 %>a</p><%= x %><% end %>' =>
        "y.each do |x|\n  p do\n    x = 2\n    plain 'a'\n  end\n  plain x\nend",
      '<% x = 1; while x %><p><% x = nil %>a</p><% end %>' => "x = 1; while x\n  p do\n    x = nil\n    plain 'a'\n  end\nend",
      "<%# locals: (x:) %>\n<p><% x = 1 %>a</p><%= x %>" => "# locals: (x:)\np do\n  x = 1\n  plain 'a'\nend\nplain x"
    })

    it 'keeps next where it leaves the loop, and only there' do
      expect(convert('<% x.each do |y| %><% next if y %><p><% z.each { |w| next } %></p><% end %>'))
        .to eq("x.each do |y|\n  next if y\n  p do\n    z.each { |w| next }\n  end\nend\n")
      expect { convert("<% x.each do |y| %>\n<p><b><% next if y %></b></p><% end %>") }
        .to raise_error(described_class::Error, 'line 2: `next if y` inside a <b> of the loop would only leave that element: move it out')
    end
  end

  # `p { x = 1 }` is <p>1</p>.
  describe 'the value of a block' do
    it_converts({
      '<p><% x = 1 %></p>' => "p do\n  x = 1\n  nil\nend",
      '<p><%= x %><% 3.times do |y| %><%= z %><% end %></p>' =>
        "p do\n  plain x\n  3.times do |y|\n    plain z\n  end\n  nil\nend",
      '<p><% if x %><% y = 1 %><%# z %><% end %></p>' => "p do\n  if x\n    y = 1\n    # z\n  end\n  nil\nend",
      '<p>a<% x = 1 %></p>' => "p do\n  plain 'a'\n  x = 1\nend",
      '<p><% x.each do |y| %><%= y %><% end %></p>' => "p do\n  x.each do |y|\n    plain y\n  end\nend",
      '<p><% content_for :x, "y" %></p>' => "p do\n  content_for :x, 'y'\nend"
    })
  end

  describe 'whitespace around control flow' do
    it_converts({
      "a\n<% if b %>\n  c\n<% end %>\nd" => "plain 'a '\nif b\n  plain 'c '\nend\nplain 'd'",
      "<p>\n<% a.each do |b| %>\n  <i><%= b %></i>\n<% end %>\n</p>" =>
        "p do\n  a.each do |b|\n    i b\n    plain ' '\n  end\nend",
      "<div>\n<% if a %>\n  <p>b</p>\n<% end %>\n<p>c</p></div>" => "div do\n  if a\n    p 'b'\n  end\n  p 'c'\nend",
      "<%= render 'a' %>\n<%= render 'b' %>" => "render 'a'\nrender 'b'",
      "<ul><% x.each do |y| %>\n<%= tag.li do %>\n<b>1</b>\n<%= y %>\n<% end %>\n<% end %></ul>" =>
        "ul do\n  x.each do |y|\n    plain tag.li {\n      b '1'\n      plain ' '\n      plain y\n    }\n  end\nend",
      "<%= render x do |c| %>\n<% c.with_y do %>\n<b>1</b>\n<% end %>\n<% end %>" =>
        "render x do |c|\n  c.with_y do\n    b '1'\n  end\nend",
      '<p>a: <%= yield :b %></p>' => "p do\n  plain 'a: '\n  plain yield(:b)\nend",
      "<pre>\n<% a.each do |b| %>\n<%= b %>\n<% end %>\n</pre>" =>
        %(pre do\n  plain "\\n"\n  a.each do |b|\n    plain b\n    plain "\\n"\n  end\nend)
    })
  end

  describe 'attribute values' do
    it_converts({
      '<p id="<%= a %>"></p>' => 'p id: a',
      '<p id=<%= a %>></p>' => 'p id: a',
      '<p id="<%= x 1 %>"></p>' => 'p id: x(1)',
      '<p id="x_<%= a.id %>-<%= "b" %>"></p>' => %q(p id: "x_#{a.id}-#{'b'}"),
      '<p id="<%= a if b %>"></p>' => 'p id: (a if b)',
      '<p id="x<%= a if b %>"></p>' => 'p id: "x#{a if b}"',
      '<p id="<% if a %>b<% end %>"></p>' => "p id: ('b' if a)",
      '<p id="x-<% if a %>b<% else %><%= c %><% end %>"></p>' => %q(p id: "x-#{a ? 'b' : c}"),
      '<p id="<% if a > 1 %>b<% elsif c %>d<% end %>"></p>' => "p id: (if a > 1 then 'b' elsif c then 'd' end)",
      '<p id="<% if x? 1 %>b<% else %><%= y ? 1 : 2 %><% end %>"></p>' => "p id: (x?(1) ? 'b' : (y ? 1 : 2))",
      '<p class="<%= class_names(*x) %>"></p>' => 'p class: [*x]',
      '<p class="a <%= "b" if c %>"></p>' => "p class: ['a', ('b' if c)]",
      '<p class="a<%= "b" if c %>"></p>' => %q(p class: "a#{'b' if c}"),
      '<p class="a <% unless b %>c<% end %> d"></p>' => "p class: ['a', ('c' unless b), 'd']",
      '<p class="<%= class_names("a", "[&>p]:x" => b) %>"></p>' => "p class: ['a', { '[&>p]:x' => b }]",
      '<input value="<%= x? %>">' => 'input value: x?.to_s',
      '<input value="<%= x == 1 %>">' => 'input value: (x == 1).to_s',
      '<p data-a="<%= x? %>" aria-busy="<%= !y %>"></p>' => 'p data: { a: x? }, aria: { busy: !y }',
      '<p title="<%= h x %>"></p>' => 'p title: x',
      '<p title="<%= truncate x %>"></p>' => 'p title: truncate(x, escape: false)',
      '<p title="<%= truncate(x, length: 9) %>!"></p>' => 'p title: "#{truncate(x, length: 9, escape: false)}!"',
      '<p data-id="<%= a %>" data-b="<%= c.to_json %>"></p>' => 'p data: { id: a, b: c.to_json }',
      '<p data-<%= a %>-target="b"></p>' => %q(p "data-#{a}-target": 'b'),
      '<p id="#<%# x %>{y}<%= z %>"></p>' => "# x\n" + 'p id: "\#{y}#{z}"',
      '<p id="<%# x %>a"></p>' => "# x\np id: 'a'"
    })

    it 'converts raw output, which has to be escaped there, and says so' do
      converter = described_class.new("<p\n  data-a='<%= raw x.to_json %>'></p>")
      expect(converter.convert).to eq("p data: { a: x.to_json }\n")
      expect(converter.warnings).to contain_exactly(start_with('line 2: raw output in an attribute'))
    end
  end

  describe 'attributes' do
    it_converts({
      '<input <%= "checked" if a %>>' => 'input checked: (true if a)',
      '<option<%= " selected" if a == b %>>c</option>' => "option 'c', selected: (true if a == b)",
      '<table <%= :hidden if a %>></table>' => 'table hidden: (true if a)',
      '<input checked<%= " disabled" if a %>>' => 'input checked: true, disabled: (true if a)',
      '<input <%= a ? "disabled" : "" %>>' => 'input disabled: (true if a)',
      '<input <%= a ? nil : "disabled" %>>' => 'input disabled: (true unless a)',
      '<input <%= \'checked="checked"\'.html_safe if a %>>' => "input checked: ('checked' if a)",
      '<input <%= raw "a=1 b" %>>' => 'input a: 1, b: true',
      '<input <%= "a=\"1\"" %>>' => %q(input a: '"1"'), # ERB prints the quotes as &quot;
      '<p <% if a %>class="b"<% end %>></p>' => "p class: ('b' if a)",
      '<p<% if a %> class="b"<% else %> class="c"<% end %>></p>' => "p class: (a ? 'b' : 'c')",
      '<p id="x" <% if a %>class="b" title="<%= c %>"<% end %>></p>' => "p id: 'x', **(a ? { class: 'b', title: c } : {})",
      '<p <%= tag.attributes id: 1, data: { a: b } %>></p>' => 'p id: 1, data: { a: b }',
      '<p id="1" <%= tag.attributes(**c) if d %>></p>' => 'p(**(d ? { **c } : {}), id: 1)',
      '<p id="" class="a <%= b %>" <%= tag.attributes(**c) %>></p>' => %q(p(**c, id: '', class: "a #{b}")),
      "<p\n  <%# why %>\n  id=\"a\"></p>" => "# why\np id: 'a'",
      '<p <% a = 1 %> id="<%= a %>"></p>' => "a = 1\np id: a"
    })
  end

  # ERB runs the tags from left to right. Ruby does so with the arguments of a
  # call, but a hash of data-* is one argument, and the content is the first.
  describe 'the order of expressions' do
    it_converts({
      # Expressions that only read may trade places.
      '<i data-a="<%= x.id %>" title="<%= y(1) %>" data-b="<%= z %>"><%= w %></i>' => 'i w, data: { a: x.id, b: z }, title: y(1)',
      '<i data-a="1" title="<%= x.shift %>" data-b="2">c</i>' => "i 'c', data: { a: 1, b: 2 }, title: x.shift",
      '<i data-a="<%= x.shift %>" data-b="<%= x.shift %>" title="d"></i>' => "i data: { a: x.shift, b: x.shift }, title: 'd'",
      '<i data-a="<%= n += 1 %>" title="<%= n += 1 %>" data-b="<%= n += 1 %>"></i>' =>
        "i 'data-a': (n += 1), title: (n += 1), 'data-b': (n += 1)",
      '<i aria-label="a" data-a="<%= x.shift %>" aria-busy="<%= x.any? %>" data-b="1"></i>' =>
        "i 'aria-label': 'a', data: { a: x.shift, b: 1 }, 'aria-busy': x.any?",
      '<li id="<%= x.shift %>"><%= x.shift %></li>' => "li id: x.shift do\n  plain x.shift\nend",
      '<li class="<%= cycle(1, 2) %>"><%= x %></li>' => "li class: cycle(1, 2) do\n  plain x\nend",
      '<li class="<%= x if y! %>"><%= x %></li>' => "li class: (x if y!) do\n  plain x\nend",
      '<li id="a"><%= x.shift %></li>' => "li x.shift, id: 'a'",
      '<input id="<%= x.shift %>" <%= tag.attributes(title: x.shift) %>>' => 'input id: x.shift, title: x.shift',
      '<input <%= tag.attributes(title: z) %> id="<%= x.id %>">' => 'input title: z, id: x.id',
      # Of two attributes a browser takes the first, of two hashes a call the last.
      '<i data-a="<%= x.id %>" <%= tag.attributes(data: { a: y }) %>></i>' => "i 'data-a': x.id, data: { a: y }",
      '<i data-a="1" <%= tag.attributes(data: { b: x }) if y %>></i>' => "i 'data-a': 1, **(y ? { data: { b: x } } : {})",
      '<object data-a="1" <% if x %>data="b" id="c"<% end %>></object>' => "object 'data-a': 1, **(x ? { data: 'b', id: 'c' } : {})",
      # Of Ruby's own methods it is known which change something; any other is taken for one that reads.
      '<i id="<%= io.pos %>"><%= io.write("x") %></i>' => "i id: io.pos do\n  plain io.write('x')\nend",
      '<i id="<%= x.a(1) %>"><%= y(2) %></i>' => 'i y(2), id: x.a(1)',
      '<i id="<%= x.store %>"><%= y %></i>' => 'i y, id: x.store', # not Hash#store, which takes arguments
      '<i id="<%= x.store(1, 2) %>"><%= y %></i>' => "i id: x.store(1, 2) do\n  plain y\nend"
    })

    it 'gives each expression the value it has in ERB' do
      random = Random.new(RSpec.configuration.seed)
      values = ['1', '<%= n %>', '<%= n %>', '<%= n += 1 %>', '<%= n += 1 if n.odd? %>', '<% if n.odd? %><%= n += 1 %><% else %>e<% end %>']
      attributes = ->(html) { [html.scan(/ [\w-]+="[^"]*"/).sort, html[/>.*/]] }
      200.times do
        names = %w[id title data-a data-b data-c aria-a aria-b].shuffle(random:).first(random.rand(2..6))
        source = "<i #{names.map { |name| %(#{name}="#{values.sample(random:)}") }.join(' ')}>#{values.sample(random:)}</i>"
        code = convert(source)
        n = 0
        ruby = Ruby2html::Render.new { eval(code, binding, 'converted.html.rb') }.render
        erb = ERB.new(source).result_with_hash(n: 0).gsub(/ [\w-]+=""/, '') # nil leaves the attribute out
        expect(attributes.call(ruby)).to eq(attributes.call(erb)), -> { "#{source}\n#{code}\n#{ruby}\n#{erb}" }
      end
    end

    {
      '<i id="a<%= x.shift %>" <%= tag.attributes(**y(x)) %>></i>' =>
        'the attributes have to change places, which their values may notice: assign them to variables above the tag',
      # disabled: false leaves the attribute out, and the second one counts
      '<input <%= tag.attributes(disabled: false) %> disabled>' =>
        'the attribute disabled is in the tag twice, once from tag.attributes: a browser takes the first that is there, so leave one out',
      '<i <%= tag.attributes(data: x) %> <%= tag.attributes(data: y) if z %>></i>' =>
        'the attribute data is in the tag twice, once from tag.attributes: a browser takes the first that is there, so leave one out',
      '<i <%= tag.attributes(**x) %> id="a"></i>' =>
        'tag.attributes may set an attribute of the tag as well: give it all of them',
      # id: nil would leave the attribute out, and with it that of x
      '<i id="<%= y %>" <%= tag.attributes(**x) %>></i>' =>
        'tag.attributes may set an attribute of the tag as well: give it all of them',
      '<i class=" <%= y %> " <%= tag.attributes(**x) %>></i>' =>
        'tag.attributes may set an attribute of the tag as well: give it all of them',
      '<i data-a="1" <%= tag.attributes(**x) %>></i>' =>
        'tag.attributes may set an attribute of the tag as well: give it all of them',
      '<i <% if y %>id="a"<% end %> <%= tag.attributes(**x) %>></i>' =>
        'tag.attributes may set an attribute of the tag as well: give it all of them',
      # A browser ignores the second id, but ERB runs its code.
      '<i id="a" <% if (n += 1) %>id="b"<% end %>></i><%= n %>' =>
        'code that changes something is in attributes that are left out: move it above the tag',
      '<i id="a" id="<%= io.sysread(1) %>"></i><%= io.pos %>' =>
        'code that changes something is in attributes that are left out: move it above the tag',
      '<i id="a" id="<%= n += 1 %>"></i>' =>
        'code that changes something is in attributes that are left out: move it above the tag',
      '<i id="a" <% if x %>id="<%= n += 1 %>" title="b"<% end %>></i>' =>
        'code that changes something is in attributes that are left out: move it above the tag',
      '<i <% if (n += 1) %><% end %>></i>' =>
        'code that changes something is in attributes that are left out: move it above the tag',
      '<i id="<%= x %>" <% x = 2 %> title="<%= x %>"></i>' =>
        '<% x = 2 %> would run before the attributes in front of it: move it above the tag'
    }.each do |source, reason|
      it("refuses #{source.inspect}") { expect { convert(source) }.to raise_error(described_class::Error, "line 1: #{reason}") }
    end
  end

  # The parentheses, braces and the names of blocks that Ruby needs.
  describe 'expressions with other precedence' do
    it_converts({
      '<i title="<% if x or y %>a<% else %>b<% end %>"></i>' => "i title: ((x or y) ? 'a' : 'b')",
      '<i <% if x and y %>id="a"<% end %>></i>' => "i id: ('a' if (x and y))",
      "<%= (x ? link_to('A', y) : 'b') if z %>" => "if z\n  if x\n    link_to('A', y)\n  else\n    plain 'b'\n  end\nend",
      "<%= (x ? link_to('A', y) : 'b') unless z %>" => "unless z\n  if x\n    link_to('A', y)\n  else\n    plain 'b'\n  end\nend",
      "<%= nil || content_tag(:b) do 'A' end %>" => "plain nil || content_tag(:b) { 'A' }",
      "<%= x + content_tag(:b) do 'A' end %>" => "plain x + content_tag(:b) { 'A' }",
      "<%= x ? content_tag(:b) do 'A' end : 1 %>" => "plain x ? content_tag(:b) { 'A' } : 1",
      '<%= x(y do 1 end) || z %>' => 'plain x(y do 1 end) || z',
      '<% s = svg_builder = 1 %><svg><text><%= svg_builder %></text></svg>' =>
        "s = svg_builder = 1\nsvg do |svg_builder2|\n  svg_builder2.text svg_builder\nend",
      '<%= form_with(model: x) do |f| %><%== f.label :a %><%= raw f.label :a, f.hint(:b) %><% end %>' =>
        "form_with(model: x) do |f|\n  component capture { f.label(:a) }\n  plain raw(capture { f.label :a, f.hint(:b) })\nend"
    })
  end

  describe 'script, style and comments' do
    it 'interpolates what ERB would print, escaped unless it is raw' do
      expect(convert(<<~'ERB')).to eq(<<~'RUBY')
        <script>
          var a = <%= raw @a.to_json %>, b = "<%= @b %>", c = <%== @c %>;
          d("\n#{e}");
        </script>
      ERB
        script do
          component <<~JS
            var a = #{@a.to_json}, b = "#{h(@b)}", c = #{@c};
            d("\\n\#{e}");
          JS
        end
      RUBY
    end

    it 'runs control flow between pieces of the text' do
      expect(convert(<<~ERB)).to eq(<<~RUBY)
        <script>
          a();
          <% if b %>
          c("<%= d %>");
          <% end %>
          e(<% if f %>1<% end %>)
        </script>
      ERB
        script do
          component <<~JS
            a();
          JS
          if b
            component <<~JS
              c("\#{h(d)}");
            JS
          end
          component '  e('
          if f
            component '1'
          end
          component ')'
        end
      RUBY
    end

    it 'runs the ERB in an HTML comment, as ERB does' do
      expect(convert('<!-- <%= a %> --><!-- <% if b %><p>c</p><% end %> -->')).to eq(<<~RUBY)
        html_comment "\#{a}"
        component '<!-- '
        if b
          component '<p>c</p>'
        end
        component ' -->'
      RUBY
    end
  end

  describe 'ERB comments and literals' do
    it_converts({
      '<%# a %>' => '# a',
      "<p>b</p>\n<%#\n  a\n\n  b\n%>" => "p 'b'\n# a\n#\n# b",
      '<p><%# a %>b</p>' => "p do\n  # a\n  plain 'b'\nend",
      "<%# locals: (title:, a: 1) -%>\n<h1><%= title %></h1>" => "# locals: (title:, a: 1)\nh1 title",
      '<% # a %>' => '# a',
      '<p><%% a %></p>' => "p '<% a %>'"
    })
  end

  describe 'html(self) of Ruby2html::RailsHelper' do
    it 'is ruby2html code already' do
      expect(convert(<<~ERB)).to eq(<<~RUBY)
        <p>a</p>
        <%=
          html(self) do
            h1(id: 4) { "Inside" }
            div do
              link_to 'x', y
            end
          end
        %>
      ERB
        p 'a'
        h1(id: 4) { 'Inside' }
        div do
          link_to 'x', y
        end
      RUBY
    end
  end

  # In a template `label` is a tag unless it is a local variable.
  describe 'names that are tags' do
    it 'gives a helper of that name self as its receiver' do
      expect(convert('<%= label :a, :b %><%= select(:a, :b) { |x| x } %><% p 1 %>'))
        .to eq("plain self.label(:a, :b)\nplain self.select(:a, :b) { |x| x }\nself.p 1\n")
    end

    it 'takes a bare name for a local of the partial, with a warning' do
      converter = described_class.new("<h1><%= title %></h1>\n<%= title %><%= render 'a', header: %>")
      expect(converter.convert).to eq("h1 title\nplain title\nrender('a', header:)\n")
      expect(converter.warnings).to contain_exactly(
        start_with('line 1: `title` is taken for a local variable'), start_with('line 2: `header` is taken')
      )
    end

    it 'takes it for a method where there are no locals, or others' do
      source = "<h1><%= title %></h1><%= render 'a', header: %>"
      code = "h1 self.title\nrender('a', header: self.header)\n"
      expect(convert(source, partial: false)).to eq(code)
      expect(convert("<%# locals: (a:) %>#{source}")).to eq("# locals: (a:)\n#{code}")
    end

    it 'knows the variables a template assigns' do
      source = '<% title = 1 %><%= title %><% x.each do |label| %><%= label %><% end %>'
      expect(convert(source, partial: false)).to eq("title = 1\nplain title\nx.each do |label|\n  plain label\nend\n")
    end

    it 'calls a tag that has the name of a variable with parentheses' do
      expect(convert('<% a.each do |p, b| %><p></p><p>x</p><b><i>y</i></b><%= p %><% end %>')).to eq(<<~RUBY)
        a.each do |p, b|
          p()
          p('x')
          b() do
            i 'y'
          end
          plain p
        end
      RUBY
    end

    it 'does the same for a raw script' do
      expect(convert("<% component = 1 %><script>\na\nb\n</script><%== component %>"))
        .to eq("component = 1\nscript do\n  component(<<~JS)\n    a\n    b\n  JS\nend\ncomponent(component)\n")
    end

    it 'names the SVG builder something else than a variable' do
      expect(convert('<% s = 1 %><svg><g/></svg>')).to eq("s = 1\nsvg do |svg_builder|\n  svg_builder.g\nend\n")
    end
  end

  describe 'templates it does not convert' do
    {
      "a\n<<%= b %> class=\"c\">" => "line 2: ERB inside a tag name can't be converted",
      '<h<%= a %>>b</h1>' => "line 1: ERB inside a tag name (<h<%=) can't be converted",
      '<p></<%= a %>>' => "line 1: ERB inside a tag name can't be converted",
      "<% if a %><div class=\"b\">\n<% else %><div><% end %></div>" => 'line 1: <div> is still open at <% else %> on line 2',
      "<div>\n<% if a %></div><% end %>" =>
        'line 2: </div> closes the <div> of line 1 from inside a <% %> block: markup has to open and close in the same branch',
      '<ul><li>a<% if b %><li>c<% end %></ul>' => 'line 1: add the missing </li>: a <% %> block inside it starts the next one',
      '<b <%= a %>></b>' =>
        "line 1: <%= %> prints attributes the converter can't see: write them as name=\"<%= value %>\" or with tag.attributes",
      '<iframe seamless<%= " id=#{a}" if a %>></iframe>' => /\Aline 1: <%= %> prints attributes the converter can't see/,
      '<iframe seamless<%= a ? " id=#{a}" : "" %>></iframe>' => /\Aline 1: <%= %> prints attributes the converter can't see/,
      '<b <% a.each do |b| %>c="d"<% end %>></b>' =>
        'line 1: only if, unless, elsif and else can be converted inside the tag: build the value first',
      '<b <% if a %>id="b"<% end %> id="c"></b>' => 'line 1: the attribute id is set twice, the first time on a condition',
      "<p>\n<%= a do %>" => /\Aline 2: the ERB is not valid Ruby: /,
      "<p>\n<% end %></p>" => /\Aline 2: the ERB is not valid Ruby: /,
      "\n<%= a" => 'line 2: <% is never closed',
      '<%= a; b %>' => 'line 1: <%= %> with more than one statement: move all but the last into a <% %> before it',
      '<%= if a %>b<% end %>' => 'line 1: <%= %> around control flow: open the block with <% %>',
      '<% if a %>b<% end; if c %>d<% end %>' =>
        'line 1: this tag ends one block and starts another: split it into two tags',
      "<% case a %>\n<p>b</p><% when 1 %><% end %>" => 'line 1: markup between case and the first when',
      '<% def a %><p>b</p><% end %>' => "line 1: markup inside a def can't be converted: use a partial or a component",
      '<% output_buffer << a %>' => "line 1: output_buffer is ERB's own buffer, which a ruby2html template doesn't use"
    }.each do |source, message|
      it("reports #{source.inspect}") { expect { convert(source) }.to raise_error(described_class::Error, message) }
    end
  end

  it 'says what it needs when Prism is missing' do
    allow(described_class::RubyCode).to receive(:prism?).and_return(false)
    expect { convert("<p></p>\n<%= a %>") }.to raise_error(described_class::Error, /\Aline 2: ERB needs Prism .* gem install prism/)
    expect(convert('<p>a</p><%# b %>')).to eq("p 'a'\n# b\n")
  end
end
