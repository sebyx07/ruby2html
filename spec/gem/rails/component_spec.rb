# frozen_string_literal: true

require 'rails_helper'
require_relative 'support/template_rendering'

RSpec.describe Ruby2html::Component do
  include TemplateRendering

  let(:card) do
    Class.new(described_class) do
      def initialize(title:)
        @title = title
      end

      def view_template
        div class: 'card' do
          h2 @title
          content
          link_to 'More', helpers.url_for('/more')
        end
      end
    end
  end

  let(:view) { ApplicationController.new.tap { |c| c.request = ActionDispatch::TestRequest.create }.view_context }

  before { stub_const('CardComponent', card) }

  it 'renders via render_in with escaping and helpers' do
    html = view.render(CardComponent.new(title: '<x>'))
    expect(html).to eq('<div class="card"><h2>&lt;x&gt;</h2><a href="/more">More</a></div>')
    expect(html).to be_html_safe
  end

  it 'captures a block given from ERB as content' do
    html = ApplicationController.render(inline: '<%= render(CardComponent.new(title: "T")) do %><b>hi</b><% end %>')
    expect(html).to eq('<div class="card"><h2>T</h2><b>hi</b><a href="/more">More</a></div>')
  end

  it 'claims the public renderer methods, not the implementation singletons' do
    component = CardComponent.new(title: 'x')
    expect(component.respond_to?(:div)).to be(true)
    expect(component.respond_to?(:plain)).to be(true)
    # escape_html is a singleton on the implementation module, not an
    # instance method, so a component does not answer to it.
    expect(component.respond_to?(:escape_html)).to be(false)
    expect { component.escape_html('<b>') }.to raise_error(NoMethodError)
  end

  it 'renders nested components into the parent buffer without intermediate strings' do
    stub_const('ListComponent', Class.new(described_class) do
      def view_template
        ul { 3.times { |i| render(CardComponent.new(title: i.to_s)) { span 'c' } } }
      end
    end)
    html = view.render(ListComponent.new)
    expect(html).to eq("<ul>#{(0..2).map { |i| %(<div class="card"><h2>#{i}</h2><span>c</span><a href="/more">More</a></div>) }.join}</ul>")
  end

  it 'never builds a String for nested components' do
    child = CardComponent.new(title: 'x')
    expect(child).not_to receive(:render_in)
    parent = stub_const('ParentComponent', Class.new(described_class) do
      define_method(:view_template) { render child }
    end)
    view.render(parent.new)
  end

  it 'is written straight into .html.rb template buffers' do
    html = render_source("div do\n  render CardComponent.new(title: 'T') do\n    em 'inner'\n  end\nend")
    expect(html).to eq('<div><div class="card"><h2>T</h2><em>inner</em><a href="/more">More</a></div></div>')
  end

  it 'renders ViewComponents and partials through the view context' do
    stub_const('WrapperComponent', Class.new(described_class) do
      def view_template
        section { render ThirdComponent.new }
      end
    end)
    expect(view.render(WrapperComponent.new)).to eq('<section><h1>Third component</h1><div>Item value: Hello, World!</div></section>')
  end

  it 'supports #call and an overridden #template as the entry point' do
    via_call = stub_const('ViaCallComponent', Class.new(described_class) { def call = p('call') })
    via_template = stub_const('ViaTemplateComponent', Class.new(described_class) { def template = p('template') })
    expect(view.render(via_call.new)).to eq('<p>call</p>')
    expect(view.render(via_template.new)).to eq('<p>template</p>')
  end

  it 'raises a clear error without an entry point, and helpers outside a render' do
    stub_const('EmptyComponent', Class.new(described_class))
    expect { view.render(EmptyComponent.new) }.to raise_error(NotImplementedError, /view_template/)
    expect { CardComponent.new(title: 'x').helpers }.to raise_error(Ruby2html::Error)
  end

  it 'restores its state when the template raises, so it can be rendered again' do
    flaky = stub_const('FlakyComponent', Class.new(described_class) do
      attr_accessor :fail

      def view_template
        h1 'ok'
        raise 'boom' if fail
      end
    end).new
    flaky.fail = true
    expect { view.render(flaky) }.to raise_error('boom')
    expect(flaky.current_output).to be_nil
    flaky.fail = false
    expect(view.render(flaky)).to eq('<h1>ok</h1>')
  end

  it 'renders two components interleaved in fibers without crosstalk' do
    yielding = stub_const('YieldingComponent', Class.new(described_class) do
      def initialize(name) = @name = name

      def view_template
        h1 @name
        Fiber.yield
        p @name
      end
    end)
    fibers = %w[a b].map { |name| Fiber.new { view.render(yielding.new(name)) } }
    fibers.each(&:resume)
    expect(fibers.reverse.map(&:resume)).to eq(['<h1>b</h1><p>b</p>', '<h1>a</h1><p>a</p>'])
  end

  it 'has capture, content_for and provide as methods' do
    stub_const('PageComponent', Class.new(described_class) do
      def view_template
        content_for(:side) { b 'side' }
        provide :title, '<T>'
        captured = capture { i 'x' }
        div { plain captured }
        p content_for(:title)
      end
    end)
    expect(view.render(PageComponent.new)).to eq('<div><i>x</i></div><p>&lt;T&gt;</p>')
    expect(view.content_for(:side)).to eq('<b>side</b>')
  end

  it 'yields to the block given from ERB, with arguments too' do
    stub_const('ListComponent', Class.new(described_class) do
      def view_template = ul { block_given? ? %w[a b].each { |item| li { yield item } } : li('none') }
    end)
    erb = '<%= render(ListComponent.new) do |item| %><b><%= item %></b><% end %><%= render ListComponent.new %>'
    expect(ApplicationController.render(inline: erb)).to eq('<ul><li><b>a</b></li><li><b>b</b></li></ul><ul><li>none</li></ul>')
  end

  it 'gets what helpers with a block, concat and forms write in its content into the String it writes to' do
    stub_const('BoxComponent', Class.new(described_class) do
      def view_template
        page, self.current_output = current_output, +''
        content
        text, self.current_output = current_output, page
        section { component text }
      end
    end)
    stub_const('OuterComponent', Class.new(described_class) do
      def view_template = render(BoxComponent.new) { plain helpers.content_tag(:p) { b 1 }; helpers.concat 'c'; form_with(url: '/') { |f| p { f.label :q } } }
    end)
    box = %r{<section><p><b>1</b></p>c<form[^>]*><p><label for="q">Q</label></p></form></section>}
    expect(view.render(OuterComponent.new)).to match(/\A#{box}\z/)
    expect(render_source('i 0; render(OuterComponent.new); i 9')).to match(%r{\A<i>0</i>#{box}<i>9</i>\z})
    block = "{ plain content_tag(:p) { b 1 }; concat 'c'; form_with(url: '/') { |f| p { f.label :q } } }"
    expect(render_source("i 0; render(BoxComponent.new) #{block}; plain content_tag(:i) { u 9 }")).to match(%r{\A<i>0</i>#{box}<i><u>9</u></i>\z})
    # With its own tags in between, also from ERB.
    mixed = '<section><b>1</b><p><i>2</i><b>3</b></p><b>4</b></section>'
    expect(render_source('render(BoxComponent.new) { |box| box.b 1; plain content_tag(:p) { i 2; box.b 3 }; box.b 4 }')).to eq(mixed)
    expect(view.render(inline: '<%= render(BoxComponent.new) do |box| %><% box.b 1 %><p><i>2</i><% box.b 3 %></p><% box.b 4 %><% end %>')).to eq(mixed)
    # Code of three templates: the block is the page's, the content the partial's.
    tags = { 'spec/show.html.rb' => "render 'spec/part', body: -> { u 'x' }", 'spec/_part.html.erb' => '<%= render(BoxComponent.new) do %>[<%= capture(&body) %><%= content_tag(:i, &body) %>]<% end %>' }
    expect(render_template(tags)).to eq('<section>[<u>x</u><i><u>x</u></i>]</section>')
    page = { 'spec/show.html.rb' => "i 0; render(layout: 'spec/part') #{block}; i 9", 'spec/_part.html.rb' => 'render(BoxComponent.new) { plain yield }' }
    expect(render_template(page)).to match(%r{\A<i>0</i>#{box}<i>9</i>\z})
  end

  it 'yields keywords to its block' do
    stub_const('ItemComponent', Class.new(described_class) { def view_template = ul { yield 1, item: 2 } })
    expect(render_source('render(ItemComponent.new) { |n, item:| b n; i item }')).to eq('<ul><b>1</b><i>2</i></ul>')
    # ERB gets them through ActionView's capture, which forwards none before Rails 8.1.
    if view.method(:capture).parameters.any? { |type, _name| type == :keyrest }
      expect(view.render(inline: '<%= render(ItemComponent.new) do |n, item:| %><b><%= n %></b><i><%= item %></i><% end %>')).to eq('<ul><b>1</b><i>2</i></ul>')
    end
  end

  it 'asks render? with the helpers at hand' do
    stub_const('GuardedComponent', Class.new(described_class) do
      def render? = helpers.content_for?(:guard)
      def view_template = b('x')
    end)
    expect(view.render(GuardedComponent.new)).to eq('')
    view.content_for(:guard, 'y')
    expect(view.render(GuardedComponent.new)).to eq('<b>x</b>')
    expect(render_source('div { render GuardedComponent.new }')).to eq('<div></div>')
  end
end
