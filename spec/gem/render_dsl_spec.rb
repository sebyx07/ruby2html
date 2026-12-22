# frozen_string_literal: true

require_relative 'render_spec_helper'

RenderSpecHelper.describe_each 'Ruby2html DSL beyond the tag list' do
  it 'lists its public methods in Render::DSL_METHODS' do
    names = %i[doctype html_comment custom_element]
    expect(Ruby2html::Render::DSL_METHODS).to include(:plain, :component, *names)
    Ruby2html::Render::DSL_METHODS.each { |name| expect(renderer_class).to be_public_method_defined(name) }
  end

  it 'has every element of the HTML standard' do
    html = render_html do
      hgroup { h1 'T' }
      menu { li 'a' }
      search { input type: 'search' }
      slot name: 'x'
      selectedcontent
      math { custom_element 'mi', 'x' }
    end
    expect(html).to eq('<hgroup><h1>T</h1></hgroup><menu><li>a</li></menu><search><input type="search" /></search>' \
                       '<slot name="x"></slot><selectedcontent></selectedcontent><math><mi>x</mi></math>')
  end

  describe '#doctype' do
    it 'writes the HTML doctype' do
      expect(render_html { doctype; html { body } }).to eq('<!DOCTYPE html><html><body></body></html>')
    end

    it 'returns nil and takes no argument' do
      result = :unset
      render_html { result = doctype }
      expect(result).to be_nil
      expect { render_html { doctype 'xml' } }.to raise_error(ArgumentError)
    end
  end

  describe '#html_comment' do
    it 'writes a comment' do
      expect(render_html { html_comment 'build 42' }).to eq('<!-- build 42 -->')
      expect(render_html { html_comment 42 }).to eq('<!-- 42 -->')
      expect(render_html { html_comment nil }).to eq('<!--  -->')
    end

    # What the HTML standard forbids in comment text, plus what its tokenizer
    # tolerates but closes the comment on.
    it 'keeps the text from closing the comment or starting markup' do
      {
        '--><script>' => '<!-- --&gt;&lt;script&gt; -->',
        '--!><b>' => '<!-- --!&gt;&lt;b&gt; -->',
        '>x' => '<!-- &gt;x -->',
        '->x' => '<!-- -&gt;x -->',
        'x-' => '<!-- x- -->',
        'x--' => '<!-- x-- -->',
        'x--!' => '<!-- x--! -->',
        'x<!-' => '<!-- x&lt;!- -->',
        '<!--' => '<!-- &lt;!-- -->'
      }.each { |text, html| expect(render_html { html_comment text }).to eq(html), text }
    end

    it 'escapes html_safe text too: safe markup can still hold -->' do
      expect(render_html { html_comment '<i>--></i>'.html_safe }).to eq('<!-- &lt;i&gt;--&gt;&lt;/i&gt; -->')
    end

    it 'writes nothing when the text cannot be converted' do
      text = "\xFF\xFF".dup.force_encoding(Encoding::Shift_JIS)
      html = render_html do
        html_comment text
      rescue EncodingError
        plain 'rescued'
      end
      expect(html).to eq('rescued')
    end
  end

  describe '#custom_element' do
    it 'renders any element with the content, attribute and block rules of a tag' do
      html = render_html do
        custom_element('sl-button', 'Save & go', variant: 'primary', disabled: true, data: { user_id: 1 })
        custom_element(:'sl-card') { custom_element('sl-icon', name: 'x') }
        custom_element('sl-a') { 'text <' }
        custom_element('sl-b', 'ignored') { b 'block' }
        custom_element('sl-c', '<i></i>'.html_safe)
        custom_element('sl-d', &-> { 1.5 })
        custom_element('sl-e', 'x', **{})
      end
      expect(html).to eq(
        '<sl-button variant="primary" disabled data-user-id="1">Save &amp; go</sl-button>' \
        '<sl-card><sl-icon name="x"></sl-icon></sl-card><sl-a>text &lt;</sl-a><sl-b><b>block</b></sl-b>' \
        '<sl-c><i></i></sl-c><sl-d>1.5</sl-d><sl-e>x</sl-e>'
      )
    end

    it 'returns nil' do
      result = :unset
      render_html { result = custom_element('x-a') }
      expect(result).to be_nil
    end

    it 'keeps the case of the name' do
      expect(render_html { custom_element('linearGradient') }).to eq('<linearGradient></linearGradient>')
    end

    it 'renders void HTML elements like their tag method, in any case' do
      Ruby2html::Render::VOID_ELEMENTS.each do |tag|
        expect(render_html { custom_element(tag, 'x', id: 'y') { b 'z' } }).to eq(%(<#{tag} id="y" />)), tag
        expect(render_html { custom_element(tag) }).to eq("<#{tag} />"), tag
      end
      expect(render_html { custom_element('BR') }).to eq('<BR />')
      expect(render_html { custom_element('br-x') }).to eq('<br-x></br-x>')
      expect(render_html { custom_element('b') }).to eq('<b></b>')
    end

    it 'accepts names of up to 64 characters' do
      name = 'y' * 64
      expect(render_html { custom_element(name, 'text') }).to eq("<#{name}>text</#{name}>")
      expect { render_html { custom_element("#{name}y") } }.to raise_error(ArgumentError, /invalid tag name/)
    end

    ['', '-a', '1a', 'a b', 'a>b', 'a/', '<a', 'a"', "a\0", "a\n", 'a_b', 'a.b', 'a:b', 'é', 'aé', "a\xFF",
     'a='].each do |name|
      it "rejects #{name.inspect} before writing anything" do
        html = render_html do
          plain 'before'
          custom_element(name, 'x', id: 'y') { plain 'block' }
        rescue ArgumentError => e
          plain "|#{e.message}"
        end
        expect(html).to eq("before|#{ERB::Util.html_escape("invalid tag name: #{name.inspect}")}")
      end
    end

    it 'rejects nil and other objects by their to_s' do
      expect { render_html { custom_element(nil) } }.to raise_error(ArgumentError, 'invalid tag name: ""')
      expect { render_html { custom_element(12) } }.to raise_error(ArgumentError, 'invalid tag name: "12"')
    end

    it 'takes a name and at most one content argument' do
      expect { render_html { custom_element } }.to raise_error(ArgumentError, 'wrong number of arguments (given 0, expected 1..2)')
      expect { render_html { custom_element(id: 1) } }.to raise_error(ArgumentError, 'wrong number of arguments (given 0, expected 1..2)')
      expect { render_html { custom_element('a', 'b', 'c') } }
        .to raise_error(ArgumentError, 'wrong number of arguments (given 3, expected 1..2)')
    end

    it 'rolls a half-written start tag back when an attribute raises' do
      html = render_html do
        plain 'before'
        begin
          custom_element('x-a', id: 'ok', 'on click': 'x')
        rescue ArgumentError
          nil
        end
        plain 'after'
      end
      expect(html).to eq('beforeafter')
    end

    it 'closes the element it opened when the block changes the name' do
      name = +'x-a'
      expect(render_html { custom_element(name) { name.replace('b><script>') && nil } }).to eq('<x-a></x-a>')
    end

    it 'is not confused by a to_s that calls another custom_element' do
      renderer = nil
      value = Object.new
      value.define_singleton_method(:to_s) { renderer.instance_exec { capture_inner } }
      klass = Class.new(renderer_class) do
        def capture_inner
          previous, self.current_output = current_output, +''
          custom_element('in-ner', 'x')
          current_output
        ensure
          self.current_output = previous
        end
      end
      renderer = klass.new { custom_element('out-er', value, id: value) }
      expect(renderer.render)
        .to eq('<out-er id="&lt;in-ner&gt;x&lt;/in-ner&gt;">&lt;in-ner&gt;x&lt;/in-ner&gt;</out-er>')
    end
  end

  describe '#svg' do
    it 'yields a builder with the SVG elements under snake_case names' do
      html = render_html do
        svg(viewBox: '0 0 24 24', class: 'icon') do |s|
          s.defs { s.linear_gradient(id: 'g', gradientTransform: 'rotate(90)') { s.stop offset: '5%' } }
          s.g(fill: 'none') { s.path d: 'M0 0L1 1' }
          s.text('a < b', x: 1)
          s.filter { s.fe_gaussian_blur stdDeviation: 2 }
          s.clip_path { s.rect }
          s.fe_func_r
          s.text_path
        end
      end
      expect(html).to eq(
        '<svg viewBox="0 0 24 24" class="icon">' \
        '<defs><linearGradient id="g" gradientTransform="rotate(90)"><stop offset="5%"></stop></linearGradient></defs>' \
        '<g fill="none"><path d="M0 0L1 1"></path></g><text x="1">a &lt; b</text>' \
        '<filter><feGaussianBlur stdDeviation="2"></feGaussianBlur></filter><clipPath><rect></rect></clipPath>' \
        '<feFuncR></feFuncR><textPath></textPath></svg>'
      )
    end

    it 'renders every SVG element' do
      Ruby2html::SVG::ELEMENTS.each do |element|
        method_name = element.gsub(/[A-Z]/) { |letter| "_#{letter.downcase}" }
        html = render_html { svg { |s| s.public_send(method_name, 'y', id: 'x') } }
        expect(html).to eq("<svg><#{element} id=\"x\">y</#{element}></svg>"), element
      end
    end

    it 'keeps HTML tags working inside foreign_object' do
      html = render_html { svg { |s| s.foreign_object(width: 9) { div { span 'x' } } } }
      expect(html).to eq('<svg><foreignObject width="9"><div><span>x</span></div></foreignObject></svg>')
    end

    it 'yields a new builder to a nested svg' do
      expect(render_html { svg { |s| s.svg(x: 1) { |inner| inner.path } } })
        .to eq('<svg><svg x="1"><path></path></svg></svg>')
    end

    it 'behaves like any tag when the block takes no argument' do
      expect(render_html { svg }).to eq('<svg></svg>')
      expect(render_html { svg('a & b', width: 1) }).to eq('<svg width="1">a &amp; b</svg>')
      expect(render_html { svg('ignored') { b 'x' } }).to eq('<svg><b>x</b></svg>')
      expect(render_html { svg { 'text <' } }).to eq('<svg>text &lt;</svg>')
      expect(render_html { svg { |_s| 'text <' } }).to eq('<svg>text &lt;</svg>')
      expect(render_html { svg(&-> { 'x' }) }).to eq('<svg>x</svg>')
      expect(render_html { svg(&->(s) { s.path }) }).to eq('<svg><path></path></svg>')
      expect(render_html { svg(&:path) }).to eq('<svg><path></path></svg>')
      expect { render_html { svg('a', 'b') } }.to raise_error(ArgumentError)
    end

    it 'writes into the buffer that is current when a builder method runs' do
      captured = nil
      html = render_html do
        svg do |s|
          previous, self.current_output = current_output, +''
          s.path
          captured, self.current_output = current_output, previous
          s.circle
        end
      end
      expect(captured).to eq('<path></path>')
      expect(html).to eq('<svg><circle></circle></svg>')
    end

    it 'rolls back and validates like a tag' do
      html = render_html do
        svg do |s|
          s.path 'a b': 1
        rescue ArgumentError
          s.path
        end
      end
      expect(html).to eq('<svg><path></path></svg>')
    end
  end

  it 'gives Ruby2html::Component the same DSL' do
    implementation = renderer_class
    component = Class.new do
      include(implementation == Ruby2html::Render ? Ruby2html::IMPLEMENTATION : Ruby2html::PureRuby)
      attr_reader :current_output

      def initialize = @current_output = +''

      def view_template
        doctype
        html_comment 'x'
        custom_element('x-a') { svg { |s| s.path } }
        current_output
      end
    end
    expect(component.new.view_template).to eq('<!DOCTYPE html><!-- x --><x-a><svg><path></path></svg></x-a>')
  end
end
