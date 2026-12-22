# frozen_string_literal: true

require_relative 'render_spec_helper'

# Inputs where the C extension and the pure-Ruby implementation used to
# diverge (output, encoding or raised error). Each runs on both.
RenderSpecHelper.describe_each 'Ruby2html::Render robustness' do
  # Kernel#to_s, which is what Ruby (rb_obj_as_string) falls back to when
  # #to_s does not return a String.
  def any_to_s(obj) = Kernel.instance_method(:to_s).bind_call(obj)
  def escaped(text) = text.gsub('<', '&lt;').gsub('>', '&gt;')

  describe 'an object whose #to_s does not return a String' do
    let(:odd) { Object.new.tap { |o| def o.to_s = 42 } }

    it 'renders Kernel#to_s as tag content' do
      odd = self.odd
      expect(render_html { div odd }).to eq("<div>#{escaped(any_to_s(odd))}</div>")
    end

    it 'renders Kernel#to_s through plain' do
      odd = self.odd
      expect(render_html { plain odd }).to eq(escaped(any_to_s(odd)))
    end

    it 'renders Kernel#to_s through component' do
      odd = self.odd
      expect(render_html { component odd }).to eq(any_to_s(odd))
    end

    it 'renders Kernel#to_s as an attribute value and token' do
      odd = self.odd
      text = escaped(any_to_s(odd))
      expect(render_html { div(title: odd, class: [odd]) }).to eq(%(<div title="#{text}" class="#{text}"></div>))
    end

    it 'validates Kernel#to_s as an attribute name' do
      odd = self.odd
      expect { render_html { div(odd => 'x') } }.to raise_error(ArgumentError, /invalid attribute name/)
    end
  end

  it 'calls a private #to_s like string interpolation does' do
    odd = Object.new
    class << odd
      private def to_s = '<private>'
    end

    expect(render_html { div(odd, title: odd) }).to eq('<div title="&lt;private&gt;">&lt;private&gt;</div>')
  end

  it 'ignores a BasicObject returned from a block' do
    expect(render_html { div { BasicObject.new } }).to eq('<div></div>')
  end

  it 'asks a proxy without Object as an ancestor whether it is html_safe' do
    proxy = Class.new(BasicObject) do
      def initialize(target) = @target = target
      def respond_to?(...) = @target.respond_to?(...)
      def method_missing(name, ...) = @target.public_send(name, ...)
    end
    markup = Struct.new(:to_s, :html_safe?)
    html = render_html do
      b proxy.new(markup.new('<i>', true))
      b proxy.new(markup.new('<i>', false))
      b proxy.new(Object.new.tap { |object| def object.to_s = '<i>' })
    end
    expect(html).to eq('<b><i></b><b>&lt;i&gt;</b><b>&lt;i&gt;</b>')
  end

  it 'reports an invalid nested attribute name with invalid UTF-8 bytes' do
    name = (+"\xFF_x y").force_encoding(Encoding::UTF_8)
    expect { render_html { div(data: { name => 1 }) } }
      .to raise_error(ArgumentError, "invalid attribute name: #{"data-\xFF-x y".dup.force_encoding(Encoding::UTF_8).inspect}")
  end

  it 'writes nothing for `li text` when the text cannot be transcoded' do
    broken = (+"\x81").force_encoding(Encoding::Shift_JIS)
    html = render_html do
      begin
        li broken
      rescue EncodingError
        nil
      end
      br
    end
    expect(html).to eq('<br />')
  end

  it 'renders boolean attributes whose names hold invalid UTF-8 bytes' do
    name = (+"x\xFF").force_encoding(Encoding::US_ASCII)
    expect(render_html { div(name => true, (+"data-\xFF").b => false) }.b).to eq(%(<div x\xFF data-\xFF="false"></div>).b)
  end

  # A #to_s that reads, writes or leaves through the output buffer.
  describe 'a #to_s that reaches into the render' do
    def acting(&block) = Object.new.tap { |o| o.define_singleton_method(:to_s) { block.call.to_s } }

    def render_with(&block)
      renderer = renderer_class.new
      block.call(renderer)
      renderer.current_output
    end

    # The half-written `<div a="1" b="` would swallow what is written next.
    it 'rolls the start tag back when it throws' do
      leaving = acting { throw :out }
      {
        div: -> { div(a: 1, b: leaving) { p 'x' } },
        void: -> { img(a: 1, b: leaving) },
        token: -> { div(class: ['a', leaving]) },
        class: -> { div(class: { a: true, leaving => true }) },
        style: -> { div(style: { color: 'red', top: leaving }) },
        custom_element: -> { custom_element('x-a', a: 1, b: leaving) },
        svg: -> { svg(a: 1, b: leaving) { |s| s.path } }
      }.each do |name, tag|
        html = render_html do
          plain 'before'
          catch(:out) { instance_exec(&tag) }
          p 1
        end
        expect(html).to eq('before<p>1</p>'), name.to_s
      end
    end

    it 'keeps the finished part when it throws from a builder method' do
      leaving = acting { throw :out }
      html = render_html { svg { |s| catch(:out) { s.path(a: 1, d: leaving) } } }
      expect(html).to eq('<svg></svg>')
    end

    it 'appends token by token, so a token that is the buffer is read as written so far' do
      html = render_with { |r| r.div a: [r.current_output, r.current_output] }
      expect(html).to eq('<div a="&lt;div a=&quot; &lt;div a=&quot;&amp;lt;div a=&amp;quot; "></div>')
    end

    it 'writes what #to_s writes where the value goes' do
      html = render_with do |r|
        writing = acting { r.current_output << 'w_'; 'x' }
        r.div class: ['a', writing], style: { writing => writing }
        r.div class: { 'a' => true, writing => true }
      end
      expect(html).to eq('<div class="a w_x" style="w_x: w_x"></div><div class="a w_x"></div>')
    end

    it 'reads the buffer before writing the tag when the content is the buffer' do
      { div: '<div>abc</div>', custom_element: '<x-a>abc</x-a>', html_comment: '<!-- abc -->' }.each do |name, html|
        arguments = name == :custom_element ? ['x-a'] : []
        expect(render_with { |r| r.plain 'abc'; r.public_send(name, *arguments, r.current_output) }).to eq("abc#{html}")
      end
    end

    it 'follows a token Array that changes while it is read' do
      tokens = []
      tokens << acting { tokens << 'late' if tokens.size == 1; 'x' }
      expect(render_html { div class: tokens }).to eq('<div class="x late"></div>')
    end

    it 'follows a token Hash that changes while it is read' do
      skip 'TruffleRuby still yields a key deleted during the iteration' if RUBY_ENGINE == 'truffleruby'

      conditions = {}
      conditions[acting { conditions.delete('gone'); 'x' }] = true
      conditions['gone'] = true
      expect(render_html { div class: conditions }).to eq('<div class="x"></div>')
    end
  end

  describe 'US-ASCII strings holding non-ASCII bytes (read with LANG=C)' do
    let(:bytes) { (+"caf\xC3\xA9 <").force_encoding(Encoding::US_ASCII) }

    it 'writes them as UTF-8 bytes, like binary strings' do
      bytes = self.bytes
      html = render_html do
        plain bytes
        p '日本'
        span(title: bytes) { bytes }
      end
      expect(html).to eq('café &lt;<p>日本</p><span title="café &lt;">café &lt;</span>')
      expect(html.encoding).to eq(Encoding::UTF_8)
    end

    it 'keeps the buffer UTF-8 when they are written first' do
      bytes = self.bytes
      html = render_html { li bytes }
      expect(html.encoding).to eq(Encoding::UTF_8)
      expect(html).to eq('<li>café &lt;</li>')
    end
  end

  describe 'a swapped-in output buffer' do
    def capture_into(buffer, &block)
      captured = nil
      render_html do
        previous = current_output
        self.current_output = buffer
        begin
          instance_exec(&block)
          captured = current_output
        ensure
          self.current_output = previous
        end
        nil
      end
      captured
    end

    it 'relabels an ASCII-only binary buffer as UTF-8' do
      captured = capture_into(+''.b) { span 'x' }
      expect(captured).to eq('<span>x</span>')
      expect(captured.encoding).to eq(Encoding::UTF_8)
    end

    it 'relabels a US-ASCII buffer written by plain as UTF-8' do
      captured = capture_into(String.new(encoding: Encoding::US_ASCII)) { plain :x }
      expect(captured.encoding).to eq(Encoding::UTF_8)
    end

    it 'appends to a binary buffer that already holds non-ASCII bytes' do
      captured = capture_into(+"\xC3\xA9".b) { br; span 'é' }
      expect(captured.b).to eq('é<br /><span>é</span>'.b)
      expect(captured.encoding).to eq(Encoding::UTF_8)
    end

    it 'refuses a buffer in another encoding' do
      expect { capture_into(String.new(encoding: Encoding::ISO_8859_1)) { div 'x' } }
        .to raise_error(Encoding::CompatibilityError, 'ruby2html: output buffer must be UTF-8, not ISO-8859-1')
    end

    it 'refuses a buffer that is not a String' do
      expect { capture_into([]) { component 'x' } }
        .to raise_error(TypeError, 'ruby2html: @current_output must be a String')
      expect { capture_into(nil) { br } }.to raise_error(TypeError, 'ruby2html: @current_output must be a String')
    end
  end

  # The pure-Ruby renderer escapes through stdlib ERB::Escape, which CRuby
  # only marks Ractor-safe from 4.0; the C extension is Ractor-safe on every
  # supported CRuby.
  ractor_ready = defined?(Ractor) && RUBY_ENGINE == 'ruby' &&
                 (!description.end_with?('(pure Ruby)') || RUBY_VERSION >= '4.0')

  it 'renders inside a non-main Ractor', if: ractor_ready do
    renderer_class = self.renderer_class
    Ruby2html::SVG # Ruby before 4.0 autoloads in the main Ractor only
    previous = Warning[:experimental]
    Warning[:experimental] = false
    ractor = Ractor.new(renderer_class) do |klass|
      html = klass.new { plain 'a<'; component '<b>'; div(data: { x_y: [1, :b] }, hidden: true) { 3 } }.render
      dsl = klass.new { doctype; html_comment 'c'; custom_element('BR'); svg { |s| s.clip_path(class: { a: true }) } }.render
      html.to_str + Ruby2html.escape_html('<') + dsl.to_str
    end
    Warning[:experimental] = previous

    result = ractor.respond_to?(:value) ? ractor.value : ractor.take
    expect(result).to eq('a&lt;<b><div data-x-y="1 b" hidden>3</div>&lt;' \
                         '<!DOCTYPE html><!-- c --><BR /><svg><clipPath class="a"></clipPath></svg>')
  end
end

# On Ruby 3.2 and 3.3 a compacting GC moves the bytes of a String into the object
# if they fit, a String that C code holds included, and any write can start one.
# Not with Rails loaded: every full GC takes a hundred times longer.
RSpec.describe 'Ruby2html::Native and GC compaction', if: Ruby2html.native? && GC.respond_to?(:auto_compact=) && !defined?(Rails) do
  # +text+ in memory of its own, though it would fit in the object.
  def outside(text)
    "#{text.chop}é".tap { |string| string.tr!('é', text[-1]) }
  end

  # What the block writes to a buffer without room for it, with a full GC at every malloc.
  def write_compacting(fill)
    renderer = Ruby2html::Render.new
    renderer.current_output = 'x' * fill
    GC.auto_compact = true
    GC.stress = 4
    yield renderer
    renderer.current_output.delete_prefix('x' * fill)
  ensure
    GC.stress = GC.auto_compact = false
  end

  it 'writes an attribute name whose bytes move meanwhile' do
    text = method(:outside)
    name = Object.new
    name.define_singleton_method(:to_s) { text.call('na_ü') }
    expect(write_compacting(11) { |renderer| renderer.div(name => true) }).to eq('<div na_ü></div>')
  end

  # String#freeze moves the bytes itself, so no compiled template has such markup.
  it 'writes compiled markup whose bytes move meanwhile' do
    markup = ->(text) { Kernel.instance_method(:freeze).bind_call(outside(text)) }
    escapes = '&' * 40
    {
      ['</p>', 't', '<p>'] => '<p>t</p>',
      ['</p>', escapes, '<p>'] => "<p>#{'&amp;' * 40}</p>",
      ['</p>', :t, '<p>'] => '<p>t</p>',
      ['</p>', nil, '<p id="', :id, escapes, '">'] => %(<p id="#{'&amp;' * 40}"></p>),
      [nil, nil, '<p id="', :id, 5, '">'] => '<p id="5">',
      ['</p>', nil, '<p id="', :id, %w[a b], '">'] => '<p id="a b"></p>'
    }.each do |arguments, html|
      [0, 9, 13].each do |fill|
        moving = arguments.map { |argument| argument.is_a?(String) && argument.include?('p') || argument == '">' ? markup.(argument) : argument }
        expect(write_compacting(fill) { |renderer| renderer.__r2h_tag(*moving) }).to eq(html)
      end
    end
  end
end

RSpec.describe 'Ruby2html escape_html robustness' do
  implementations = { 'native' => (Ruby2html::Native if Ruby2html.native?), 'pure Ruby' => Ruby2html::PureRuby }.compact

  implementations.each do |name, implementation|
    context "with #{name}" do
      it 'escapes Kernel#to_s when #to_s does not return a String' do
        odd = Object.new
        def odd.to_s = nil

        expect(implementation.escape_html(odd)).to eq(Kernel.instance_method(:to_s).bind_call(odd).gsub('<', '&lt;').gsub('>', '&gt;'))
      end

      it 'labels US-ASCII input holding non-ASCII bytes as UTF-8, like binary input' do
        input = (+"\xC3\xA9<").force_encoding(Encoding::US_ASCII)
        expect(implementation.escape_html(input)).to eq('é&lt;')
        expect(implementation.escape_html(input.byteslice(0, 2)).encoding).to eq(Encoding::UTF_8)
      end

      it 'keeps ASCII-only US-ASCII input US-ASCII' do
        expect(implementation.escape_html(+'a&'.encode(Encoding::US_ASCII)).encoding).to eq(Encoding::US_ASCII)
      end
    end
  end
end
