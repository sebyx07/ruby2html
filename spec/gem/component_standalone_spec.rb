# frozen_string_literal: true

require 'open3'
require_relative 'render_spec_helper'

# Ruby2html::Component without a view context: no Rails, no ActionView.
RSpec.describe Ruby2html::Component do
  def component(name = 'SpecComponent', &block)
    stub_const(name, Class.new(described_class) { define_method(:view_template, &block) }).new
  end

  it 'renders without arguments and with a nil view context' do
    card = component { div(class: 'card') { p '<x>' } }
    expect(card.render_in).to eq('<div class="card"><p>&lt;x&gt;</p></div>')
    expect(card.render_in(nil)).to eq(card.render_in)
    expect(card.render_in(nil, locals: {})).to be_html_safe
  end

  it 'renders nested components, with and without a block' do
    component('InnerComponent') { b { content } }
    outer = component('OuterComponent') { div { render InnerComponent.new; render(InnerComponent.new) { i 'in' }; render(InnerComponent.new) { '<s>' } } }
    expect(outer.render_in).to eq('<div><b></b><b><i>in</i></b><b>&lt;s&gt;</b></div>')
  end

  it 'runs the block given to render_in where content is, with the component' do
    card = component { div { p 'a'; content; p 'z' } }
    expect(card.render_in { |c| c.b 'in' }).to eq('<div><p>a</p><b>in</b><p>z</p></div>')
    expect(card.render_in { '<i>' }).to eq('<div><p>a</p>&lt;i&gt;<p>z</p></div>')
    expect(card.render_in { nil }).to eq('<div><p>a</p><p>z</p></div>')
  end

  describe 'yield in the template' do
    it 'is content' do
      card = component { nil }
      SpecComponent.class_eval { def view_template = div { block_given? ? yield : i('none') } }
      expect(card.render_in { '<x>' }).to eq('<div>&lt;x&gt;</div>')
      expect(card.render_in { |c| c.b 'in' }).to eq('<div><b>in</b></div>')
      expect(card.render_in).to eq('<div><i>none</i></div>')
      outer = component('OuterComponent') { render(SpecComponent.new) { b 'in' }; render SpecComponent.new }
      expect(outer.render_in).to eq('<div><b>in</b></div><div><i>none</i></div>')
    end

    it 'passes arguments on to the block, which gets the component otherwise' do
      stub_const('ListComponent', Class.new(described_class) do
        def view_template = ul { [1, 2].each { |n| li { yield n } }; li { i 'c'; yield } }
      end)
      outer = component { render(ListComponent.new) { |arg| b arg.is_a?(Integer) ? arg : arg.class.name } }
      expect(outer.render_in).to eq('<ul><li><b>1</b></li><li><b>2</b></li><li><i>c</i><b>ListComponent</b></li></ul>')
    end

    it 'reaches a template behind render?, and can be handed on as a block' do
      stub_const('WrapComponent', Class.new(described_class) do
        def render? = true
        def view_template(&block) = section(&block)
      end)
      expect(component { render(WrapComponent.new) { b 'in' } }.render_in).to eq('<section><b>in</b></section>')
    end
  end

  describe 'the entry method' do
    def klass(parent = described_class, **methods)
      Class.new(parent) { methods.each { |name, text| define_method(name) { p text } } }
    end

    it 'is view_template before call, whichever class defines them' do
      expect(klass(view_template: 'view', call: 'call').new.render_in).to eq('<p>view</p>')
      expect(klass(klass(view_template: 'view'), call: 'call').new.render_in).to eq('<p>view</p>')
      expect(klass(klass(call: 'call'), view_template: 'view').new.render_in).to eq('<p>view</p>')
      expect(klass(klass(call: 'call')).new.render_in).to eq('<p>call</p>')
    end

    it 'keeps the wrapper of a base class whose view_template calls call' do
      base = Class.new(described_class) { def view_template = div(class: 'box') { call } }
      expect(klass(base, call: 'in').new.render_in).to eq('<div class="box"><p>in</p></div>')
    end

    it 'is template only when there is no other' do
      expect(klass(template: 'template').new.render_in).to eq('<p>template</p>')
      expect(klass(klass(view_template: 'view'), template: 'template').new.render_in).to eq('<p>view</p>')
    end
  end

  it 'takes any object with #call as the content of render_into' do
    page = +'<hr>'
    callable = Class.new { define_method(:call) { page << 'called' } }.new
    bare = Class.new(BasicObject) { define_method(:call) { page << 'bare' } }.new
    [callable, bare].each { |object| expect(component { div { content } }.render_into(page, nil, object)).to be_nil }
    expect(page).to eq('<hr><div>called</div><div>bare</div>')
  end

  it 'passes on the keywords the template yields' do
    page = +''
    callable = Class.new { define_method(:call) { |*args, item: nil| page << [args, item].inspect } }.new
    list = stub_const('ListComponent', Class.new(described_class) { def view_template = ul { yield 1, item: 2 } })
    list.new.render_into(page, nil, callable)
    expect(page).to eq('<ul>[[1], 2]</ul>')
    expect(list.new.render_in { |n, item:| "#{n}#{item}" }).to eq('<ul>12</ul>')
    expect(component { render(ListComponent.new) { |n, item:| b n; i item }; plain capture(3, item: 4) { |n, item:| u n + item } }.render_in).to eq('<ul><b>1</b><i>2</i></ul><u>7</u>')
    expect(component { render(ListComponent.new) { |_, options| b options.class } }.render_in).to eq('<ul><b>Hash</b></ul>')
  end

  # As components took their content as a String before there was #capture.
  describe 'a component that writes to another String while it emits its content' do
    before do
      stub_const('CountComponent', Class.new(described_class) do
        def view_template
          page, self.current_output = current_output, +''
          content
          text, self.current_output = current_output, page
          section { plain text.size; component text }
        ensure
          self.current_output = page
        end
      end)
    end

    it 'gets the tags of the block there, from any depth' do
      outer = component { b 1; render(CountComponent.new) { i 'x'; render(CountComponent.new) { u 'y' }; plain 'z' }; b 2 }
      expect(outer.render_in).to eq('<b>1</b><section>37<i>x</i><section>8<u>y</u></section>z</section><b>2</b>')
    end

    it 'gets its own tags and those of the code around in the order they are written' do
      outer = component { render(CountComponent.new) { |card| card.b 1; i 2; div { card.b 3; i 4 }; card.p { i 5; card.b 6 }; card.render(CountComponent.new) { card.u 7; i 8 }; card.b 9 } }
      expect(outer.render_in).to eq('<section>111<b>1</b><i>2</i><div><b>3</b><i>4</i></div><p><i>5</i><b>6</b></p><section>16<u>7</u><i>8</i></section><b>9</b></section>')
    end

    it 'leaves the code around writing to the page when the block raises' do
      outer = component do
        render(CountComponent.new) { i 'lost'; raise 'boom' }
      rescue RuntimeError
        b 'page'
      end
      expect(outer.render_in).to eq('<b>page</b>')
    end
  end

  describe '#capture' do
    it 'returns the markup of the block, which is not escaped again' do
      card = component { x = capture { b 'in' }; div { plain x }; p x; i(title: x) }
      expect(card.render_in).to eq('<div><b>in</b></div><p><b>in</b></p><i title="&lt;b&gt;in&lt;/b&gt;"></i>')
    end

    it 'escapes a String the block returns, passes arguments on, and returns nil for nothing' do
      card = component { plain capture { '<i>' }; plain capture(1, 2) { |a, b| (a + b).to_s }; p capture { nil }.inspect }
      expect(card.render_in).to eq('&lt;i&gt;3<p>nil</p>')
    end

    it 'covers the methods of a nested component and leaves nothing behind when it raises' do
      stub_const('CardComponent', Class.new(described_class) do
        def view_template = div { content }
        def title(text) = h2(text)
      end)
      outer = component do
        render(CardComponent.new) { |card| plain capture { card.title 'x' } }
        begin
          capture { b 'lost'; raise 'boom' }
        rescue RuntimeError
          p 'rescued'
        end
      end
      expect(outer.render_in).to eq('<div><h2>x</h2></div><p>rescued</p>')
    end
  end

  it 'runs cache blocks, as there is no cache store' do
    card = component { cache('k') { b 'a' }; cache_if(true, 'k') { b 'b' }; cache_if(false) { b 'c' }; cache_unless(true, 'k') { b 'd' } }
    expect(card.render_in).to eq('<b>a</b><b>b</b><b>c</b><b>d</b>')
  end

  it 'raises for what needs a view' do
    [->(*) { helpers }, ->(*) { content_for(:x) { b 'x' } }, ->(*) { provide(:x, 'y') }, ->(*) { render 'partial' }, ->(*) { link_to 'x', '/' }].each do |body|
      expect { component(&body).render_in }.to raise_error(Ruby2html::Error, /rendering in a view/)
    end
    expect { component { nil }.capture { 'x' } }.to raise_error(Ruby2html::Error, /rendering in a view/)
  end

  describe '#render?' do
    def conditional(visibility = :public)
      stub_const('ConditionalComponent', Class.new(described_class) do
        def initialize(show) = @show = show
        def view_template = b('x')
        define_method(:render?) { @show }
        send(visibility, :render?)
      end)
    end

    it 'renders nothing when false, nested or not' do
      [conditional, conditional(:private)].each do |klass|
        expect(klass.new(true).render_in).to eq('<b>x</b>')
        expect(klass.new(false).render_in).to eq('')
        expect(klass.new(nil).render_in).to be_html_safe
        outer = component { div { render klass.new(false); render klass.new(true) } }
        expect(outer.render_in).to eq('<div><b>x</b></div>')
      end
    end

    it 'may come from a superclass or a module, and call super' do
      parent = Class.new(conditional)
      expect(parent.new(false).render_in).to eq('')
      mixin = Module.new { def render? = super && false }
      mixed = Class.new(described_class) { include mixin; def view_template = b('x') }
      expect(mixed.new.render_in).to eq('')
    end

    it 'is not called when no class defines it' do
      card = component { b 'x' }
      expect(card).not_to receive(:render?)
      expect(card.render_in).to eq('<b>x</b>')
    end
  end

  # A process without ActiveSupport: no SafeBuffer, so capture needs its own html_safe String.
  it 'works with only the gem loaded' do
    script = <<~RUBY
      require 'ruby2html'
      class Inner < Ruby2html::Component
        def view_template = b { content }
      end
      class Outer < Ruby2html::Component
        def view_template
          captured = capture { i 'c' }
          div { render(Inner.new) { u 'in' }; plain captured; p captured }
          [captured + '<s>', captured.dup << '<s>', (+captured << '<s>').freeze, captured.clone(freeze: false) << '<s>', Marshal.load(Marshal.dump(captured)) << '<s>'].each { |copy| p copy }
          cache('k') { hr }
        end
      end
      html = Outer.new.render_in
      print html.class, ' ', html, ' ', defined?(ActiveSupport).inspect
    RUBY
    out, err, status = Open3.capture3(RbConfig.ruby, '-I', File.expand_path('../../lib/gem', __dir__), '-e', script)

    expect(status).to be_success, err
    expect(out).to eq("String <div><b><u>in</u></b><i>c</i><p><i>c</i></p></div>#{'<p>&lt;i&gt;c&lt;/i&gt;&lt;s&gt;</p>' * 5}<hr /> nil")
  end
end
