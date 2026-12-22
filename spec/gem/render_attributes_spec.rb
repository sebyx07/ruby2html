# frozen_string_literal: true

require_relative 'render_spec_helper'

RenderSpecHelper.describe_each 'Ruby2html attributes' do
  def attrs(**attributes)
    render_html { span(**attributes) }.delete_prefix('<span').delete_suffix('></span>')
  end

  it 'renders String, Symbol and numeric values, escaped' do
    expect(attrs(title: %q(<"Tom" & 'Jerry'>), role: :button, tabindex: -1, step: 0.5))
      .to eq(' title="&lt;&quot;Tom&quot; &amp; &#39;Jerry&#39;&gt;" role="button" tabindex="-1" step="0.5"')
  end

  it 'renders other objects with to_s, escaped' do
    expect(attrs(value: Struct.new(:to_s).new('a"b'), big: 2**70)).to eq(%( value="a&quot;b" big="#{2**70}"))
  end

  it 'omits nil values' do
    expect(attrs(id: nil, class: 'x')).to eq(' class="x"')
  end

  it 'renders true as a bare attribute and omits false' do
    expect(attrs(disabled: true, hidden: false, required: true)).to eq(' disabled required')
  end

  it 'renders true/false as strings where the value matters' do
    expect(attrs('aria-hidden': true, 'aria-expanded': false, 'data-turbo': false))
      .to eq(' aria-hidden="true" aria-expanded="false" data-turbo="false"')
    expect(attrs(draggable: true, spellcheck: false, contenteditable: true))
      .to eq(' draggable="true" spellcheck="false" contenteditable="true"')
  end

  it 'expands nested hashes, dasherizing their keys' do
    expect(attrs(data: { user_id: 1, controller: 'menu', turbo: false, empty: nil }, aria: { label: 'Open' }))
      .to eq(' data-user-id="1" data-controller="menu" data-turbo="false" aria-label="Open"')
    expect(attrs(data: { a: { b_c: 'd' } })).to eq(' data-a-b-c="d"')
    expect(attrs(data: {})).to eq('')
  end

  it 'keeps underscores in top-level keys, as 1.x did' do
    expect(attrs(data_foo: 'x', 'accept-charset': 'utf-8')).to eq(' data_foo="x" accept-charset="utf-8"')
  end

  it 'joins arrays as space-separated tokens, skipping nil and false' do
    expect(attrs(class: ['btn', nil, :primary, false, ['nested', '<x>']])).to eq(' class="btn primary nested &lt;x&gt;"')
    expect(attrs(class: [])).to eq(' class=""')
  end

  describe 'conditional class tokens' do
    it 'adds the keys of a class Hash whose value is truthy' do
      expect(attrs(class: { active: true, 'btn-lg': 1, hidden: false, 'x y' => 'yes', old: nil })).to eq(' class="active btn-lg x y"')
      expect(attrs('class' => { active: true })).to eq(' class="active"')
    end

    it 'does the same for a Hash inside a token Array, for any attribute' do
      expect(attrs(class: ['btn', { active: true, off: false }, nil, [{ nested: 1 }], 'end'])).to eq(' class="btn active nested end"')
      expect(attrs(rel: ['noopener', { nofollow: true, ugc: nil }])).to eq(' rel="noopener nofollow"')
    end

    it 'keeps token names as written and escapes them' do
      expect(attrs(class: { 'md:w_1/2' => true, '"><b>': true, 5 => true })).to eq(' class="md:w_1/2 &quot;&gt;&lt;b&gt; 5"')
    end

    it 'treats a key like any other token: nil is skipped, an Array is flattened' do
      expect(attrs(class: { nil => true, false => true, ['a', nil, 'b'] => true })).to eq(' class="a b"')
    end

    it 'omits the attribute when a Hash selects nothing, as data: {} does; an Array always writes it' do
      expect(attrs(class: {}, id: 'x')).to eq(' id="x"')
      expect(attrs(class: { active: false, nil => true }, id: 'x')).to eq(' id="x"')
      expect(attrs(class: [{ active: false }])).to eq(' class=""')
      expect(attrs(class: { '' => true })).to eq(' class=""')
    end

    it 'leaves every other Hash attribute expanding' do
      expect(attrs(data: { class: { active: true }, style: { color: 'red' } }, aria: { a: false }))
        .to eq(' data-class-active="true" data-style-color="red" aria-a="false"')
      expect(attrs(rel: { a: 'x' }, class_name: { b: 1 }, CLASS: { c: 1 })).to eq(' rel-a="x" class_name-b="1" CLASS-c="1"')
    end
  end

  describe 'style Hash' do
    it 'writes CSS declarations, dasherizing property names' do
      expect(attrs(style: { color: 'red', font_size: '12px', 'line-height': 1.5, z_index: 3, display: :flex }))
        .to eq(' style="color: red; font-size: 12px; line-height: 1.5; z-index: 3; display: flex"')
      expect(attrs('style' => { 'margin_top' => 0, _webkit_line_clamp: 2 })).to eq(' style="margin-top: 0; -webkit-line-clamp: 2"')
    end

    it 'skips nil and false, and omits the attribute when nothing is left' do
      expect(attrs(style: { color: nil, margin: false, top: 0 })).to eq(' style="top: 0"')
      expect(attrs(style: { color: nil }, id: 'x')).to eq(' id="x"')
      expect(attrs(style: {}, id: 'x')).to eq(' id="x"')
    end

    it 'keeps custom property names as written' do
      expect(attrs(style: { '--gap': '4px', '--my_Var' => 'x', '--': 1 })).to eq(' style="--gap: 4px; --my_Var: x; --: 1"')
    end

    it 'escapes names and values, html_safe or not' do
      expect(attrs(style: { background: %q(url("a'b")), content: '"><script>'.html_safe, '<"' => '&' }))
        .to eq(' style="background: url(&quot;a&#39;b&quot;); content: &quot;&gt;&lt;script&gt;; &lt;&quot;: &amp;"')
    end

    it 'leaves String and Array values alone' do
      expect(attrs(style: 'color: red')).to eq(' style="color: red"')
      expect(attrs(style: ['color: red;', nil, 'top: 0'])).to eq(' style="color: red; top: 0"')
    end
  end

  it 'accepts String keys' do
    expect(attrs('data-remote' => 'true', 'class' => 'x')).to eq(' data-remote="true" class="x"')
  end

  it 'rejects names that could break out of the tag' do
    ['a b', 'a"b', "a'b", 'a>b', 'a<b', 'a/b', 'a=b', "a\nb", "a\tb", "a\0b", "a\x7Fb", ''].each do |name|
      expect { attrs(name => 'x') }.to raise_error(ArgumentError), name.inspect
      expect { attrs(data: { name => 'x' }) }.to raise_error(ArgumentError), name.inspect
    end
  end

  it 'refuses absurdly deep or self-referencing nesting instead of overflowing the stack' do
    recursive_hash = {}
    recursive_hash[:a] = recursive_hash
    recursive_array = []
    recursive_array << recursive_array
    recursive_tokens = {}
    recursive_tokens[[recursive_tokens]] = true
    expect { attrs(data: recursive_hash) }.to raise_error(ArgumentError, /nested/)
    expect { attrs(class: recursive_array) }.to raise_error(ArgumentError, /nested/)
    expect { attrs(class: recursive_tokens) }.to raise_error(ArgumentError, /nested/)
    expect(attrs(class: ['', 'a', [''], 'b'])).to eq(' class=" a  b"')
  end

  it 'allows non-ASCII names' do
    expect(attrs('dätä': 'x')).to eq(' dätä="x"')
  end

  it 'renders attributes on void elements' do
    expect(render_html { input type: 'checkbox', checked: true, disabled: false }).to eq('<input type="checkbox" checked />')
  end

  # 1.x cached attribute strings by `attributes.hash`: two different Hashes
  # with the same #hash got each other's attributes.
  it 'never mixes up attribute hashes with colliding #hash values' do
    colliding = Struct.new(:to_s) do
      def hash
        42
      end

      def eql?(_other)
        true
      end
    end
    first = colliding.new('first')
    second = colliding.new('second')
    expect({ id: first }.hash).to eq({ id: second }.hash)

    html = render_html do
      div(id: first)
      div(id: second)
      img(id: first)
      img(id: second)
    end
    expect(html).to eq('<div id="first"></div><div id="second"></div><img id="first" /><img id="second" />')
  end

  it 'does not retain anything per distinct attribute value' do
    skip 'ObjectSpace.count_objects is CRuby-only' unless ObjectSpace.respond_to?(:count_objects)

    GC.start
    before = ObjectSpace.count_objects[:T_STRING]
    5_000.times { |i| render_html { a href: "/items/#{i}", id: "item-#{i}" } }
    GC.start
    expect(ObjectSpace.count_objects[:T_STRING] - before).to be < 2_000
  end
end
