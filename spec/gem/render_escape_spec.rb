# frozen_string_literal: true

require_relative 'render_spec_helper'

RenderSpecHelper.describe_each 'Ruby2html escaping' do
  escapes = { '&' => '&amp;', '<' => '&lt;', '>' => '&gt;', '"' => '&quot;', "'" => '&#39;' }

  def reference_escape(str)
    str.gsub(/[&<>"']/, '&' => '&amp;', '<' => '&lt;', '>' => '&gt;', '"' => '&quot;', "'" => '&#39;')
  end

  it 'escapes each of & < > " \'' do
    escapes.each do |char, entity|
      expect(render_html { plain "a#{char}b" }).to eq("a#{entity}b")
    end
  end

  it 'leaves everything else alone' do
    others = (1..127).map(&:chr).join.delete(escapes.keys.join)
    expect(render_html { plain others }).to eq(others)
  end

  it 'handles empty strings and strings made only of escapable bytes' do
    expect(render_html { p '' }).to eq('<p></p>')
    expect(render_html { plain %q(&<>"') * 20 }).to eq(escapes.values.join * 20)
  end

  # The C escaper works on 16-byte chunks, with a separate load for each of
  # 1-3, 4-7 and 8-15 left-over bytes: check every position in every length.
  it 'finds an escapable byte at every position of every length up to 70' do
    wrong = (0..70).flat_map do |length|
      escapes.keys.product((0...length).to_a).reject do |char, offset|
        str = 'x' * length
        str[offset] = char
        render_html { p str } == "<p>#{reference_escape(str)}</p>"
      end.map { |char, offset| "length #{length}, #{char} at #{offset}" }
    end
    expect(wrong).to eq([])
  end

  it 'finds every pair of escapable bytes up to three chunks' do
    wrong = [7, 15, 16, 23, 32, 47].flat_map do |length|
      (0...length).to_a.combination(2).reject do |first, second|
        str = 'x' * length
        str[first] = '"'
        str[second] = '<'
        render_html { plain str } == reference_escape(str)
      end.map { |pair| "length #{length}, #{pair}" }
    end
    expect(wrong).to eq([])
  end

  it 'escapes strings of every length made only of escapable bytes' do
    (0..70).each do |length|
      str = (%q("&<>') * 14)[0, length]
      expect(render_html { p str, title: str }).to eq(%(<p title="#{reference_escape(str)}">#{reference_escape(str)}</p>))
    end
  end

  it 'ignores stale bytes after the end of a shortened string' do
    (0..40).each do |length|
      str = 'x' * length + '<' * 32
      str.slice!(length, 32)
      expect(render_html { plain str }).to eq('x' * length)
    end
  end

  # Bytes that differ from an escapable one only in the bits the vector
  # compare masks out, or only in the sign bit.
  it 'does not mistake neighbouring byte values for escapable ones' do
    escapes.each_key do |char|
      near = 8.times.map { |bit| (char.ord ^ (1 << bit)).chr(Encoding::BINARY) }.reject { |c| escapes.key?(c) }.join
      (0..16).each do |pad|
        str = ('x' * pad + near).b
        expect(render_html { plain str }.b).to eq(str)
      end
    end
  end

  it 'escapes many bytes spread over chunks' do
    str = Array.new(500) { |i| (i % 7).zero? ? %q(&<>"').chars.sample(random: Random.new(i)) : 'a' }.join
    expect(render_html { plain str }).to eq(reference_escape(str))
  end

  it 'escapes long strings' do
    clean = 'lorem ipsum ' * 1000
    dirty = 'Tom & Jerry <3 "quotes" ' * 1000
    expect(render_html { p clean }).to eq("<p>#{clean}</p>")
    expect(render_html { p dirty }).to eq("<p>#{reference_escape(dirty)}</p>")
  end

  it 'keeps multibyte UTF-8 intact, also across chunk boundaries' do
    [15, 16, 31, 32].each do |offset|
      str = "#{'a' * offset}é<ü>日本語&🎉"
      html = render_html { plain str }
      expect(html).to eq("#{'a' * offset}é&lt;ü&gt;日本語&amp;🎉")
      expect(html).to be_valid_encoding
    end
  end

  it 'keeps multibyte characters next to an escapable byte at every offset' do
    ['é', '日', "\u{1F389}"].product((0..34).to_a) do |char, offset|
      str = "#{'a' * offset}#{char}&#{char}"
      expect(render_html { plain str }).to eq("#{'a' * offset}#{char}&amp;#{char}")
    end
  end

  it 'transcodes strings in other encodings to UTF-8' do
    latin1 = 'café <b>'.encode(Encoding::ISO_8859_1)
    utf16 = 'naïve & co'.encode(Encoding::UTF_16LE)
    expect(render_html { plain latin1; plain utf16 }).to eq('café &lt;b&gt;naïve &amp; co')
  end

  it 'treats binary strings as UTF-8 bytes' do
    expect(render_html { plain 'é<'.b }).to eq('é&lt;')
  end

  it 'raises for strings that cannot be transcoded' do
    broken = (+"\xFF").force_encoding(Encoding::Shift_JIS)
    expect { render_html { plain broken } }.to raise_error(EncodingError)
  end
end

# The C extension writes to the buffer's memory itself when the String is in
# its usual state, and leaves every other state to Ruby.
RenderSpecHelper.describe_each 'Ruby2html output buffer' do
  def render_into(buffer, &block)
    renderer = renderer_class.new(nil, &block)
    renderer.current_output = buffer
    renderer.instance_exec(&block)
    renderer.current_output
  end

  it 'grows from any capacity, however much the escapes add' do
    texts = ['', 'clean', '"' * 15, '"' * 16, '"' * 33, "#{'x' * 40}#{'"' * 40}", '<b>' * 100]
    expected = texts.map { |text| "<p>#{text.gsub('"', '&quot;').gsub('<', '&lt;').gsub('>', '&gt;')}</p><br />" }.join
    [*0..130, 600, 700, 1024].each do |capacity|
      buffer = String.new(capacity: capacity, encoding: Encoding::UTF_8)
      expect(render_into(buffer) { texts.each { |text| p text; br } }).to eq(expected), "capacity #{capacity}"
    end
  end

  it 'leaves a copy of the buffer taken during the render alone' do
    copies = []
    html = render_into(String.new(capacity: 4096, encoding: Encoding::UTF_8)) do
      5.times do |i|
        p "text & #{i}"
        copies << current_output.dup << current_output.byteslice(0, 14)
        plain 'x' * 700
      end
    end
    expect(copies.first).to eq('<p>text &amp; 0</p>')
    expect(copies.each_slice(2).map(&:first)).to all(satisfy { |copy| html.start_with?(copy) })
    expect(copies.each_slice(2).map(&:last)).to all(eq('<p>text &amp; '))
  end

  it 'appends the buffer to itself' do
    buffer = String.new(capacity: 64, encoding: Encoding::UTF_8)
    expect(render_into(buffer) { plain 'a<b'; plain current_output; component current_output })
      .to eq('a&lt;ba&amp;lt;ba&lt;ba&amp;lt;b')
  end

  it 'raises for a frozen buffer and writes nothing' do
    [String.new('kept', capacity: 1024).freeze, 'kept'].each do |buffer|
      [-> { p 'text' }, -> { br }, -> { plain '<' }, -> { a 'x', href: '/' }].each do |write|
        expect { render_into(buffer, &write) }.to raise_error(FrozenError)
      end
      expect(buffer).to eq('kept')
    end
  end

  # Ruby caches what kind of characters a String holds; a raw write must
  # drop that.
  it 'keeps the encoding state of the buffer true' do
    states = []
    note = ->(buffer) { states << [buffer.ascii_only?, buffer.valid_encoding?, buffer.length] }
    render_into(String.new(capacity: 1024, encoding: Encoding::UTF_8)) do
      note.call(current_output)
      plain 'abc'
      note.call(current_output)
      plain 'é'
      note.call(current_output)
      plain "\xC3"
      note.call(current_output)
      plain "\xA9"
      note.call(current_output)
    end
    expect(states).to eq([[true, true, 0], [true, true, 3], [false, true, 4], [false, false, 5], [false, true, 5]])
  end
end

RSpec.describe 'Ruby2html.escape_html' do
  it 'escapes and converts to a String' do
    expect(Ruby2html.escape_html(%q(<a href="x">'&'</a>))).to eq('&lt;a href=&quot;x&quot;&gt;&#39;&amp;&#39;&lt;/a&gt;')
    expect(Ruby2html.escape_html(5)).to eq('5')
    expect(Ruby2html.escape_html(nil)).to eq('')
  end

  it 'never returns the caller\'s mutable string' do
    str = +'clean'
    result = Ruby2html.escape_html(str)
    expect(result).to eq(str)
    expect(result).not_to be(str)
  end

  it 'returns frozen clean strings as they are' do
    ['clean', 'clean' * 20, '', "\xFF"].each(&:freeze).each do |str|
      expect(Ruby2html.escape_html(str)).to be(str)
      expect(Ruby2html::PureRuby.escape_html(str)).to be(str)
    end
  end

  it 'matches the pure-Ruby implementation' do
    lengths = (0..70).flat_map { |n| ['x' * n, "#{'x' * n}&", "<#{'x' * n}", '"' * n, "é#{'x' * n}'é"] }
    [%q(&<>"'), "é<\u{1F389}>", 'x' * 5000 + '"' * 5000, *lengths].each do |str|
      expect(Ruby2html.escape_html(str)).to eq(Ruby2html::PureRuby.escape_html(str))
    end
  end

  it 'returns a string of its own that can be appended to' do
    ['a<b', '"' * 200, 'clean' * 200].each do |str|
      mutable = str.dup
      escaped = Ruby2html.escape_html(mutable)
      before = escaped.dup
      escaped << 'é' * 300
      expect(escaped).to eq(before + 'é' * 300)
      expect(mutable).to eq(str)
    end
  end
end

# What ERB does: `output_buffer << value` calls to_s and asks the result.
# ActionText::RichText is the everyday case: its to_s is a SafeBuffer, the
# object itself has no html_safe?.
RenderSpecHelper.describe_each 'Ruby2html objects whose to_s decides about escaping' do
  def object(string, **methods)
    Object.new.tap do |o|
      { to_s: string, **methods }.each { |name, value| o.define_singleton_method(name) { value } }
    end
  end

  def text(value)
    in_plain = render_html { plain value }
    { div: render_html { div value }, attributes: render_html { div value, id: 1 }, custom_element: render_html { custom_element('div', value) } }
      .each { |shape, html| expect(html[/>(.*)</m, 1]).to eq(in_plain), shape.to_s }
    in_plain
  end

  it 'inserts an html_safe result raw' do
    expect(text(object('<b>rich</b>'.html_safe))).to eq('<b>rich</b>')
  end

  it 'escapes a plain String result, even one with a singleton html_safe?' do
    spoofed = +'<b>'
    def spoofed.html_safe? = true

    expect(text(object('<b>'))).to eq('&lt;b&gt;')
    expect(text(object(spoofed))).to eq('&lt;b&gt;')
  end

  it 'inserts a plain String result raw when the object itself is html_safe' do
    expect(text(object('<b>', html_safe?: true))).to eq('<b>')
  end

  it 'asks the result even when the object says it is not html_safe' do
    expect(text(object('<b>'.html_safe, html_safe?: false))).to eq('<b>')
  end

  it 'escapes a SafeBuffer that is no longer safe' do
    expect(text(object('<b>'.html_safe.sub('b', 'i')))).to eq('&lt;i&gt;')
    mutated = '<b>'.html_safe
    mutated.sub!('b', 'i')
    expect(mutated).to be_a(ActiveSupport::SafeBuffer)
    expect(text(object(mutated))).to eq('&lt;i&gt;')
  end

  it 'escapes a String subclass that does not say it is html_safe' do
    subclass = Class.new(String) { undef_method :html_safe? }
    expect(text(object(subclass.new('<b>')))).to eq('&lt;b&gt;')
    expect(text(object(Class.new(String).new('<b>')))).to eq('&lt;b&gt;')
  end

  it 'escapes Kernel#to_s when to_s returns no String, html_safe or not' do
    result = Object.new
    def result.html_safe? = true

    expect(text(object(result))).to match(/\A#&lt;Object:0x\h+&gt;\z/)
  end

  it 'applies the rule to a Numeric returned by a block, and still ignores other objects' do
    number = Class.new(Numeric) { def to_s = '<b>1</b>'.html_safe }.new
    ignored = object('<b>'.html_safe)
    expect(render_html { div { number }; div { ignored } }).to eq('<div><b>1</b></div><div></div>')
  end

  it 'always escapes it in an attribute and in a comment' do
    rich = object('"><b>'.html_safe)
    escaped = '&quot;&gt;&lt;b&gt;'
    html = render_html do
      div title: rich, class: [rich], data: { x: rich }, style: { top: rich }
      div class: { rich => true }
      html_comment rich
    end
    expect(html).to eq(%(<div title="#{escaped}" class="#{escaped}" data-x="#{escaped}" style="top: #{escaped}"></div>) +
                       %(<div class="#{escaped}"></div><!-- #{escaped} -->))
  end
end
