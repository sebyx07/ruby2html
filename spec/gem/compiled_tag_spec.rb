# frozen_string_literal: true

require_relative 'render_spec_helper'

# The methods compiled .html.rb templates call instead of a tag. What the
# compiler makes of a template is specified in rails/template_compiler_spec.rb;
# here each call is compared with the tag call it stands for.
RenderSpecHelper.describe_each('Compiled tags') do
  placeholder = "\u{10FFFF}"
  mutable = Struct.new(:text) { def to_s = text }
  leaves = Struct.new(:exit) { def to_s = exit.call }

  # What `name(content, **attributes)` becomes with every value dynamic.
  define_method(:compiled_arguments) do |name, content, attributes, **options|
    html = renderer_class.new.tap { |r| r.public_send(name, placeholder, **attributes.transform_values { placeholder }) }.current_output
    *fragments, last, close = html.split(placeholder, -1).map(&:freeze)
    [close, content, *fragments.zip(attributes.keys, attributes.values).flatten(1), last, *options.values]
  end

  # The output (as far as it got), what was raised or thrown, and what a next tag looks like.
  def observe
    renderer = renderer_class.new
    renderer.plain 'before '
    left = catch(:out) do
      yield renderer
      nil
    rescue StandardError => e
      [e.class, e.message]
    end
    renderer.br
    [renderer.current_output, renderer.current_output.encoding, left]
  end

  def expect_same(name, content, attributes, &block)
    arguments = compiled_arguments(name, content, attributes)
    compiled = observe { |renderer| expect(renderer.__r2h_tag(*arguments, &block)).to be_nil }
    expect(compiled).to eq(observe { |renderer| renderer.public_send(name, content, **attributes, &block) })
    compiled
  end

  it 'appends markup as it is' do
    expect(render_html { __r2h_html('<p>&amp; é</p>') }).to eq('<p>&amp; é</p>')
    expect(renderer_class.new.__r2h_html('x')).to be_nil
  end

  it 'writes attribute values by the rules of the tag methods' do
    values = [
      nil, true, false, '', 'a & "b"', 'é', 'é'.b, 'é'.encode(Encoding::ISO_8859_1), "\xFF", '<'.html_safe, :sym, :"a'b", 1, -5, 2**70, 1.5, 3r,
      %w[a b&], ['a', nil, ['b', :c]], [], {}, { a_b: 1, 'c' => true, d: nil }, { a: { b: 'x' } }, { on: true, off: false }, mutable.new('<t>'),
      BasicObject.new
    ]
    %i[class style title data draggable aria-label é].each do |name|
      values.each do |value|
        next if BasicObject === value && !(Kernel === value) # only its address differs

        expect_same(:div, 'text', { name => value })
        expect_same(:div, 'text', { id: 'i', name => value, lang: value })
        expect_same(:div, 'text', { name => value, id: nil, title: 't' }) unless name == :title
      end
    end
  end

  it 'writes content by the rules of the tag methods' do
    [nil, 'a & b', 'é'.b, 'é'.encode(Encoding::ISO_8859_1), '<b>'.html_safe, :sym, 1, 1.5, true, false, mutable.new('<t>'), [1]].each do |content|
      expect_same(:div, content, { class: 'x' })
      expect_same(:div, content, { class: nil })
      expect_same(:div, content, { class: 1 })
    end
  end

  it 'yields to a block without arguments and appends what it returns, unless it wrote' do
    ['text & more', :sym, 1.5, nil, [1], ''].each do |result|
      html, = expect_same(:div, 'ignored', { class: 'x' }) { |*arguments| arguments.empty? ? result : raise('given arguments') }
      expect(html).not_to include('ignored')
    end
    html = render_html { __r2h_tag('</div>', nil, '<div class="', :class, 'x', '">') { b 'y'; 'z' } }
    expect(html).to eq('<div class="x"><b>y</b></div>')
  end

  it 'renders a tag without content or close' do
    html = render_html { __r2h_tag(nil, nil, '<img src="', :src, 'a&b', '" alt="', :alt, nil, '" />') }
    expect(html).to eq('<img src="a&amp;b" />')
  end

  it 'rolls the start tag back when a value raises or throws' do
    exits = [-> { raise IOError, 'no' }, -> { throw :out, 'thrown' }]
    exits.each do |exit|
      [leaves.new(exit), ['a', leaves.new(exit)], { a: 1, b: leaves.new(exit) }].each do |value|
        html, = expect_same(:div, 'text', { id: 'i', data: value, title: 't' })
        expect(html).to eq('before <br />')
      end
    end
    html, _, left = expect_same(:div, 'text', { id: 'i', title: "\xFF".dup.force_encoding(Encoding::Shift_JIS) })
    expect([html, left.first]).to eq(['before <br />', Encoding::InvalidByteSequenceError])
  end

  it 'keeps the start tag when the content or the block raises or throws' do
    [-> { raise IOError, 'no' }, -> { throw :out, 'thrown' }].each do |exit|
      html, = expect_same(:div, leaves.new(exit), { id: 'i' })
      expect(html).to eq('before <div id="i"><br />')
      html, = expect_same(:div, nil, { id: 'i' }, &exit)
      expect(html).to eq('before <div id="i"><br />')
    end
  end

  it 'closes the tag in the buffer it opened it in' do
    renderer = renderer_class.new
    first = renderer.current_output
    renderer.__r2h_tag('</div>', nil, '<div id="', :id, 1, '">') do
      renderer.current_output = +''
      renderer.__r2h_tag('</b>', 'x', '<b>')
      nil
    end
    expect([first, renderer.current_output]).to eq(['<div id="1"></div>', '<b>x</b>'])
  end

  it 'refuses a buffer that is not a UTF-8 String' do
    [nil, [], String.new(encoding: Encoding::UTF_16LE), ''.dup.freeze].each do |buffer|
      calls = [->(r) { r.div('é', class: 'x') }, ->(r) { r.__r2h_tag('</div>', 'é', '<div class="x">') }, ->(r) { r.__r2h_html('<div class="x">é</div>') }]
      errors = calls.map do |call|
        renderer = renderer_class.new
        renderer.current_output = buffer
        call.call(renderer)
      rescue StandardError => e
        [e.class, e.message]
      end
      expect(errors.uniq.size).to eq(1), errors.inspect
      expect(errors.first).to be_an(Array)
    end
  end

  # The buffer itself as markup was a use after free: growing it frees what is being copied.
  it 'refuses markup that a write or a #to_s could change' do
    buffer = +'<p>'
    ending = +'">'
    emptied = mutable.new('x').tap { |value| value.define_singleton_method(:to_s) { ending.clear && 'x' } }
    [['</p>', nil, buffer], [buffer, 'x', '<p>'], [nil, nil, buffer, :id, 1, '">'], [nil, nil, '<p id="', :id, 'x', buffer],
     ['</p>', 'x', '<p id="', :id, emptied, ending]].each do |arguments|
      renderer = renderer_class.new
      renderer.current_output = buffer
      expect { renderer.__r2h_tag(*arguments) }.to raise_error(ArgumentError, 'ruby2html: the markup of a compiled tag must be frozen')
      expect(buffer).to eq('<p>')
    end
    renderer = renderer_class.new
    renderer.current_output = buffer
    renderer.__r2h_html(buffer)
    expect(buffer).to eq('<p><p>')
  end

  it 'survives a GC at every allocation' do
    skip 'no GC.stress' unless GC.respond_to?(:stress=)

    markup = ['</div>', '<div id="', '" class="', '" title="', '">'].map { |literal| literal.dup.freeze } # referenced from nowhere else
    arguments = [markup.shift, 'c' * 50, markup.shift, :id, mutable.new('v' * 100), markup.shift, :class, ['a' * 30], markup.shift, :title, 't' * 40, markup.shift]
    renderer = renderer_class.new
    renderer.current_output = +''
    begin
      GC.stress = 1 # minor collections: a major one takes 50 ms with Rails loaded
      renderer.__r2h_tag(*arguments)
    ensure
      GC.stress = false
    end
    expect(renderer.current_output).to eq(%(<div id="#{'v' * 100}" class="#{'a' * 30}" title="#{'t' * 40}">#{'c' * 50}</div>))
  end
end

RSpec.describe 'Ruby2html::Native compiled tags', if: Ruby2html.native? do
  it 'raises instead of reading what is not there' do
    [[], [nil], [nil, nil], [nil, nil, 1], [nil, nil, '<a', :href], [nil, nil, '<a', :href, 1], [nil, nil, '<a', :href, 1, '>'],
     [nil, nil, '<a href="', 'href', 1, '">'], [nil, nil, '<a href="', :href, 1, ''], [1, nil, '<a>'],
     [nil, nil, '<a href="', :href, 1, nil]].each do |arguments|
      expect { Ruby2html::Render.new.__r2h_tag(*arguments) }.to raise_error(StandardError)
    end
    expect { Ruby2html::Render.new.__r2h_html(1) }.to raise_error(TypeError)
  end
end
