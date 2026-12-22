# frozen_string_literal: true

require_relative 'render_spec_helper'

RSpec.describe Ruby2html::Converter do
  def convert(source, **options)
    described_class.convert(source, erb: false, **options)
  end

  # The HTML the converted code writes.
  def render(source)
    __code__ = convert(source)
    Ruby2html::Render.new { instance_eval(__code__) }.render.to_s
  end

  describe 'elements' do
    it 'writes one call per element, content as an argument and children in a block' do
      expect(convert(<<~HTML)).to eq(<<~RUBY)
        <!DOCTYPE html>
        <div class="card" id="c1">
          <h1>Title</h1>
          <p></p>
          <img src="a.png" alt="">
        </div>
      HTML
        doctype
        div class: 'card', id: 'c1' do
          h1 'Title'
          p
          img src: 'a.png', alt: ''
        end
      RUBY
    end

    it 'returns no code for no markup' do
      expect(convert('')).to eq('')
      expect(convert("\n  \n")).to eq('')
    end

    it 'reads tag and attribute names in any case' do
      expect(convert('<DIV CLASS="x">a</Div>')).to eq("div 'a', class: 'x'\n")
    end

    it 'takes void elements with and without a slash, and ignores their end tags' do
      expect(convert('<p>a<br>b<br/>c<BR />d<img src=x></img></p>')).to eq(<<~RUBY)
        p do
          plain 'a'
          br
          plain 'b'
          br
          plain 'c'
          br
          plain 'd'
          img src: 'x'
        end
      RUBY
    end

    it 'takes a self-closed element without an end tag as empty' do
      expect(convert('<p><i class="icon" /> Save</p>')).to eq(convert('<p><i class="icon"></i> Save</p>'))
      expect(render('<div><span/>a</div>')).to eq('<div><span></span>a</div>')
    end

    it 'warns about it: a browser takes what follows into the element' do
      converter = described_class.new("<p>\n<i class=\"icon\" /> Save <br /><svg><path /></svg><b/>a</b></p>", erb: false)
      converter.convert
      expect(converter.warnings).to eq(['line 2: <i /> is converted to an empty <i>; browsers ignore the slash and put what follows inside the <i>'])
    end

    it 'follows HTML where a self-closed element does have an end tag' do
      expect(render('<div><span/>a</span></div>')).to eq('<div><span>a</span></div>')
    end

    it 'has methods for turbo elements and custom_element for the others' do
      expect(convert('<turbo-frame id="a"></turbo-frame><sl-button size="s">Go</sl-button><center>x</center>')).to eq(<<~RUBY)
        turbo_frame id: 'a'
        custom_element 'sl-button', 'Go', size: 's'
        custom_element 'center', 'x'
      RUBY
    end

    it 'writes math children with custom_element' do
      expect(convert('<math><mrow><mi>x</mi><mspace/></mrow></math>')).to eq(<<~RUBY)
        math do
          custom_element 'mrow' do
            custom_element 'mi', 'x'
            custom_element 'mspace'
          end
        end
      RUBY
    end

    it 'reads HTML inside the MathML elements for text' do
      source = '<math><mtext>one<br>two <img src=a> <b>c</b></mtext><annotation-xml encoding="text/html"><p>a<p>b</annotation-xml></math>'
      expect(render(source)).to eq('<math><mtext>one<br />two <img src="a" /> <b>c</b></mtext>' \
                                   '<annotation-xml encoding="text/html"><p>a</p><p>b</p></annotation-xml></math>')
    end
  end

  describe 'optional end tags' do
    {
      '<ul><li>a<li>b <b>c</b><li>d</ul>' => '<ul><li>a</li><li>b <b>c</b></li><li>d</li></ul>',
      '<ul><li>a<ul><li>b</ul><li>c</ul>' => '<ul><li>a<ul><li>b</li></ul></li><li>c</li></ul>',
      '<p>a<p>b<div>c</div>' => '<p>a</p><p>b</p><div>c</div>',
      '<p>a<p>b</p>' => '<p>a</p><p>b</p>',
      '<table><tr><td>1<td>2<tr><th>3</table>' => '<table><tr><td>1</td><td>2</td></tr><tr><th>3</th></tr></table>',
      '<table><thead><tr><td>1<tbody><tr><td>2<tfoot><tr><td>3</table>' =>
        '<table><thead><tr><td>1</td></tr></thead><tbody><tr><td>2</td></tr></tbody><tfoot><tr><td>3</td></tr></tfoot></table>',
      '<table><caption>c<colgroup><col><tr><td>1</table>' =>
        '<table><caption>c</caption><colgroup><col /></colgroup><tr><td>1</td></tr></table>',
      '<select><option>a<option selected>b<optgroup label=x><option>c</select>' =>
        '<select><option>a</option><option selected>b</option><optgroup label="x"><option>c</option></optgroup></select>',
      '<dl><dt>a<dd>b<dt>c<dd>d</dl>' => '<dl><dt>a</dt><dd>b</dd><dt>c</dt><dd>d</dd></dl>',
      '<ul><li><p>a<li>b</ul>' => '<ul><li><p>a</p></li><li>b</li></ul>',
      '<dl><dt><p>a<dd><p>b</dl>' => '<dl><dt><p>a</p></dt><dd><p>b</p></dd></dl>',
      '<table><tr><td><p>a<td>b<tr><td>c</table>' => '<table><tr><td><p>a</p></td><td>b</td></tr><tr><td>c</td></tr></table>',
      # Nothing inside of these ends the element around them.
      '<div><p><button><div>a</div></button></div>' => '<div><p><button><div>a</div></button></p></div>',
      '<ul><li><section><li>a</li></section></ul>' => '<ul><li><section><li>a</li></section></li></ul>',
      '<table><td><table><td>a</table></table>' => '<table><td><table><td>a</td></table></td></table>',
      '<x-y><ruby>a<rt>b</ruby> c</x-y>' => '<x-y><ruby>a<rt>b</rt></ruby> c</x-y>',
      '<b><select><option>a</select></b>' => '<b><select><option>a</option></select></b>',
      '<div><x-y><p>a</x-y></div>b' => '<div><x-y><p>a</p></x-y></div>b',
      '<ruby>a<rp>(<rt>b<rp>)</ruby>' => '<ruby>a<rp>(</rp><rt>b</rt><rp>)</rp></ruby>',
      '<html><head><title>t</title><body><p>x' => '<html><head><title>t</title></head><body><p>x</p></body></html>'
    }.each do |source, html|
      it("completes #{source}") { expect(render(source)).to eq(html) }
    end

    # A browser ends the <p> itself, before and after the conversion.
    it 'leaves an element with an end tag as the source has it' do
      expect(render('<p>a<div>b</div></p>')).to eq('<p>a<div>b</div></p>')
    end
  end

  describe 'attributes' do
    {
      %q(a="1" b='2' c=3 d) => 'a: 1, b: 2, c: 3, d: true',
      %q(title='say "hi"') => %q(title: 'say "hi"'),
      %q(title="it's") => %q(title: "it's"),
      'title = "x"' => "title: 'x'",
      'title="a &amp; b &quot;c&quot; &#x41;&eacute;"' => %q(title: 'a & b "c" Aé'),
      'href="?a=1&copy=2&amp;b"' => "href: '?a=1&copy=2&b'",
      'href="?a=1&b"' => "href: '?a=1&b'",
      'class=""' => "class: ''",
      %q(style=" color:  red;
        font: 'A  B' ") => %q(style: "color: red; font: 'A  B'"),
      %q(style="font: 'A  B") => %q(style: "font: 'A  B"),
      %q(style="content: '\\'  '") => "style: 'content: \\'\\\\\\'  \\''",
      "class=\"\n  a\n  b \"" => "class: 'a b'",
      'data-id="1" id="x" data-user-name="n"' => "data: { id: 1, user_name: 'n' }, id: 'x'",
      'aria-label="Close" aria-hidden="true"' => "aria: { label: 'Close', hidden: true }",
      'data-turbo="false" data-on' => "data: { turbo: false, on: '' }",
      'data-a_b="1" data-2x="1"' => "'data-a_b': 1, data: { '2x': 1 }",
      'data="movie.swf" data-x="1"' => "data: 'movie.swf', 'data-x': 1",
      'http-equiv="refresh"' => "'http-equiv': 'refresh'",
      '@click.prevent="go()" :class="{ a: b }" x-on:keyup="k"' =>
        "'@click.prevent': 'go()', ':class': '{ a: b }', 'x-on:keyup': 'k'",
      'contenteditable spellcheck="false"' => "contenteditable: '', spellcheck: false",
      'hidden="false" disabled=""' => "hidden: 'false', disabled: ''",
      'maxlength="007" size="12" tabindex="-1"' => "maxlength: '007', size: 12, tabindex: '-1'",
      'id="a" id="b"' => "id: 'a'",
      'placeholder="#{x} \n"' => "placeholder: '\#{x} \\\\n'",
      "title=\"a\nb\"" => 'title: "a\nb"',
      'for="x" if="y" end="z"' => "for: 'x', if: 'y', end: 'z'"
    }.each do |source, arguments|
      it "converts #{source.inspect}" do
        expect(convert("<b #{source}></b>")).to eq("b #{arguments}\n")
      end
    end

    it 'escapes nothing twice' do
      html = '<a href="/?a=1&amp;b=2" title="&lt;b&gt; &quot;q&quot;">x &amp; y &lt;z&gt;</a>'
      expect(render(html)).to eq(html)
    end

    it 'refuses a name ruby2html would refuse to write' do
      expect { convert("<p>\n<b a\"b=1></b>") }.to raise_error(described_class::Error, /\Aline 2: "a\\"b" is not an attribute name/)
    end
  end

  describe 'whitespace' do
    {
      "<div>\n  <p>a</p>\n\n  <p>b</p>\n</div>" => '<div><p>a</p><p>b</p></div>',
      "<p>\n  a\n  b\n</p>" => '<p>a b</p>',
      "<p>a <b>b</b>\n<i>c</i>d</p>" => '<p>a <b>b</b> <i>c</i>d</p>',
      '<p>a<b> b </b>c</p>' => '<p>a<b> b </b>c</p>',
      "<a>\n a\n</a>\n<a>\n b\n</a>" => '<a>a</a> <a>b</a>',
      '<p>a <b> b</b></p>' => '<p>a <b>b</b></p>',
      "<p>a <br> b\n<br>\nc</p>" => '<p>a<br />b<br />c</p>',
      '<div>a <p>b</p> c</div>' => '<div>a<p>b</p>c</div>',
      '<p><i class="x"></i> a</p>' => '<p><i class="x"></i> a</p>',
      '<p>a <script src="x"></script> b</p>' => '<p>a <script src="x"></script>b</p>',
      '<p>a <!-- c --> b</p>' => '<p>a <!-- c -->b</p>',
      "<ul>\n <li>a</li>\n <li>b</li>\n</ul>" => '<ul><li>a</li><li>b</li></ul>',
      "<button>\n a\n</button> <input>\n<select>\n <option> a </option>\n</select>" =>
        '<button>a</button> <input /> <select><option>a</option></select>',
      "<pre>\n a\n  <b> b </b>\n</pre>" => "<pre>\n a\n  <b> b </b>\n</pre>",
      "<textarea>\n a\n</textarea>" => "<textarea>\n a\n</textarea>",
      'a&nbsp; b' => "a\u00A0 b",
      "a\u00A0\n<b>b</b>" => "a\u00A0 <b>b</b>"
    }.each do |source, html|
      it("renders #{source.inspect} as #{html.inspect}") { expect(render(source)).to eq(html) }
    end
  end

  describe 'text' do
    it 'decodes character references' do
      expect(convert('<p>&lt;b&gt; &amp;amp; &copy; &#8364; &#x1F600; &euro; &notit; &unknown; &hellip;</p>'))
        .to eq("p '<b> &amp; © € 😀 € ¬it; &unknown; …'\n")
    end

    it 'writes characters nobody can see as escapes' do
      expect(convert("<p>a&nbsp;b&shy;c\u200Dd</p>")).to eq(%(p "a\\u00A0b\\u00ADc\\u200Dd"\n))
    end

    it 'picks quotes that need no escapes' do
      expect(convert(%q(<p>it's</p><p>"q"</p><p>it's "q" \ #{x}</p>))).to eq(<<~'RUBY')
        p "it's"
        p '"q"'
        p 'it\'s "q" \\ #{x}'
      RUBY
    end

    it 'keeps < and & that are not markup' do
      expect(render('a < b && c <3')).to eq('a &lt; b &amp;&amp; c &lt;3')
    end

    it 'reads <% as text without erb' do
      expect(convert('<p><%= x %></p>')).to eq("p '<%= x %>'\n")
    end
  end

  describe 'script and style' do
    it 'writes the text raw, in a heredoc without the indentation of the page' do
      expect(convert(<<~HTML)).to eq(<<~RUBY)
        <div>
          <style>
            a > b { content: "<" }

            i { color: red }
          </style>
          <script>if (a < b && c) { d('&amp;') }</script>
          <script src="a.js" defer></script>
        </div>
      HTML
        div do
          style do
            component <<~CSS
              a > b { content: "<" }

              i { color: red }
            CSS
          end
          script do
            component "if (a < b && c) { d('&amp;') }"
          end
          script src: 'a.js', defer: true
        end
      RUBY
    end

    it 'changes no byte that is not indentation' do
      script = "\n  var a = '\\n\#{b}' + \"</div>\";\n  /* JS */\n  JS\n"
      expect(render("<script>#{script}</script>")).to eq("<script>var a = '\\n\#{b}' + \"</div>\";\n/* JS */\nJS\n</script>")
    end

    it 'keeps the lines of a template literal as they are' do
      script = "\n    let a = `\n      x`;\n    b()"
      expect(render("<div><script>#{script}</script></div>")).to eq("<div><script>#{script.delete_prefix("\n")}\n</script></div>")
    end

    it 'names the heredoc after the type' do
      json = "<script type=\"application/ld+json\">\n{\n  \"a\": 1\n}\n</script>"
      expect(convert(json)).to include('component <<~JSON')
      expect(convert("<script type=\"text/template\">\n<b>\n</b>\n</script>")).to include('component <<~HTML')
    end
  end

  describe 'comments and declarations' do
    it 'writes comments with html_comment where that writes the same' do
      expect(convert("<!-- a -->\n<!--b--><!---->")).to eq("html_comment 'a'\nhtml_comment 'b'\nhtml_comment ''\n")
    end

    it 'keeps comments that mean something as they are' do
      source = "<!--[if IE]><p>old</p><![endif]--><!-- ko text: 'x' -->"
      expect(render(source)).to eq(source)
    end

    it 'keeps other doctypes and processing instructions' do
      source = '<?xml version="1.0"?><!DOCTYPE html PUBLIC "-//W3C//DTD XHTML 1.0 Strict//EN" "x.dtd"><p></p>'
      expect(render(source)).to eq(source)
    end
  end

  describe 'svg' do
    it 'writes the children through the builder' do
      expect(convert(<<~HTML)).to eq(<<~RUBY)
        <svg viewBox="0 0 24 24" width="24">
          <defs><linearGradient id="g"><stop offset="5%" stop-color="gold"/></linearGradient></defs>
          <path d="M0
                   0" fill="url(#g)"/>
          <text x="1">a <tspan>b</tspan></text>
          <foreignObject><p>c</p></foreignObject>
        </svg>
      HTML
        svg viewBox: '0 0 24 24', width: 24 do |s|
          s.defs do
            s.linear_gradient id: 'g' do
              s.stop offset: '5%', 'stop-color': 'gold'
            end
          end
          s.path d: 'M0 0', fill: 'url(#g)'
          s.text x: 1 do
            plain 'a '
            s.tspan 'b'
          end
          s.foreign_object do
            p 'c'
          end
        end
      RUBY
    end

    it 'keeps the case of names, which HTML ignores and XML does not' do
      source = '<svg viewBox="0 0 1 1"><clipPath id="a"><use href="#b"></use></clipPath><font-face></font-face></svg>'
      expect(render(source)).to eq(source)
      expect(render('<svg><CLIPPATH></CLIPPATH></svg>')).to eq('<svg><clipPath></clipPath></svg>')
    end

    it 'has no block parameter without SVG children' do
      expect(convert('<svg class="i"></svg>')).to eq("svg class: 'i'\n")
    end

    it 'escapes the text of a style or script, which are ordinary elements in SVG' do
      expect(render('<svg><style>a > b {}</style></svg>')).to eq('<svg><style>a &gt; b {}</style></svg>')
    end
  end

  describe 'layout' do
    it 'wraps long calls, one argument a line' do
      expect(convert(<<~HTML)).to eq(<<~RUBY)
        <a class="btn btn-primary btn-large" href="/a/rather/long/path" data-controller="menu" data-action="click->menu#toggle">x<b>y</b></a>
      HTML
        a(
          class: 'btn btn-primary btn-large',
          href: '/a/rather/long/path',
          data: { controller: 'menu', action: 'click->menu#toggle' }
        ) do
          plain 'x'
          b 'y'
        end
      RUBY
    end

    it 'breaks long text after a space' do
      words = (['word'] * 40).join(' ')
      code = convert("<p>#{words}</p>")
      expect(code.lines.map(&:chomp)).to all(satisfy { |line| line.size <= 100 })
      expect(code).to start_with("p 'word word").and include("\\\n  'word")
      expect(render("<p>#{words}</p>")).to eq("<p>#{words}</p>")
    end

    it 'survives lines that cannot be broken' do
      source = "<a href=\"/#{'x' * 200}\">#{'y' * 200}</a>"
      expect(render(source)).to eq(source)
    end
  end

  describe 'markup it does not convert' do
    {
      "<div>\n<p>a</p>" => 'line 1: <div> is still open at the end of the file on line 2',
      "<div>\n</div></div>" => 'line 2: </div> has no start tag',
      '<b><i>a</b></i>' => 'line 1: <i> is still open at </b> on line 1',
      # </a> and other inline end tags don't end a <p>, nor an <li>.
      "<div>\n<a><p>a</a>b</div>" => 'line 2: add the missing </p>: what follows may still be inside the <p>',
      # The <div> would be in the <x-y>, whose end tag is ignored as well.
      "<div>\n<x-y><p>a</x-y><div>b</div></div>" => 'line 2: add the missing </p>: what follows may still be inside the <p>',
      # The <div> ended the first <p>, so </p> ends the second.
      "<p><div></div>\n<x-y><p>a</x-y></p>b" => 'line 2: add the missing </p>: what follows may still be inside the <p>',
      # The <dl> ends the <p> from inside the <x-y>.
      "<div>\n<p><x-y><dl></dl></x-y><x-y><p></x-y><div><br></div></div>" => 'line 2: add the missing </p>: a <dl> inside already ends the <p>',
      "<p><x-y><dl></dl></x-y>\n<x-y><p></x-y><div><br></div></p>" =>
        'line 2: add the missing </p>: what follows may still be inside the <p>',
      "<ul>\n<li><div><b><li>a</li></b></div></ul>" => 'line 2: add the missing </li>: a <li> inside already ends the <li>',
      "<table><tr>\n<td><div><td>a</td></div></table>" => 'line 2: add the missing </td>: a <td> inside already ends the <td>',
      "<ruby>a<rt>\n<p>b</ruby>c" => 'line 2: add the missing </p>: what follows may still be inside the <p>',
      # The second <button> ended the first, and </button> the second.
      "<button><button>a</button>\n<p>b</button>c" => 'line 2: add the missing </p>: what follows may still be inside the <p>',
      # What is between two of them ends as well.
      "<ul><li><div><li>a</li>\n<p>b</div>c</li></ul>" => 'line 2: add the missing </p>: what follows may still be inside the <p>',
      "<datalist>\n<p>a</datalist>b" => 'line 2: add the missing </p>: what follows may still be inside the <p>',
      # A browser moves the <p> out of the link.
      "<a>\n<p>a</a>" => 'line 2: add the missing </p>: what follows may still be inside the <p>',
      "<div>\n<x-y><li>a</x-y><i></i></div>" => 'line 2: add the missing </li>: what follows may still be inside the <li>',
      "a\n</p>" => 'line 2: </p> has no start tag',
      "\n<div class=\"a>" => 'line 2: the attribute value is never closed',
      '<div class="a"' => 'line 1: the <div> tag has no >',
      '<script>a' => 'line 1: <script> is never closed',
      '<!-- a' => 'line 1: the comment is never closed',
      'a</br>' => 'line 1: </br> is not an end tag: write <br>',
      '<o:p>x</o:p>' => 'line 1: <o:p> is not a tag name ruby2html can write'
    }.each do |source, message|
      it("reports #{source.inspect}") { expect { convert(source) }.to raise_error(described_class::Error, message) }
    end

    it 'has the line and the reason of an error' do
      expect { convert("\n</b>") }.to raise_error { |error|
        expect(error).to have_attributes(line: 2, reason: '</b> has no start tag')
        expect(error).to be_a(Ruby2html::Error)
      }
    end

    it 'reports markup that is nested too deeply' do
      allow(described_class::Parser).to receive(:new).and_raise(SystemStackError)
      expect { convert('<p></p>') }.to raise_error(described_class::Error, 'line 1: the markup is nested too deeply')
    end

    # NUL marks lines in the code while it is put together. Taken out of these
    # it would leave an interpolation, and the end of the heredoc.
    {
      'an interpolation' => "<script>\nvar a = 1\n// #\0{throw :ran}\n</script>",
      'the end of a heredoc' => "<style>\na {}\nC\0SS\nthrow :ran\n<<~CSS\n</style>"
    }.each do |name, source|
      it "reports a NUL byte that would hide #{name}" do
        [true, false].each do |erb|
          expect { convert(source, erb:) }.to raise_error(described_class::Error, 'line 3: the file has a NUL byte')
        end
      end
    end

    it 'reads a NUL written as a reference like a browser' do
      expect(convert('<p>a&#0;b</p>')).to eq("p 'a\uFFFDb'\n")
    end

    it 'reports a file that is not UTF-8' do
      expect { convert("caf\xE9".b) }.to raise_error(described_class::Error, 'line 1: the file is not valid UTF-8')
    end
  end

  describe 'the source' do
    it 'may have a byte order mark, any line ends and any encoding that is UTF-8 in the end' do
      expect(convert("\uFEFF<p>a</p>\r\n<p>b</p>\r")).to eq("p 'a'\np 'b'\n")
      expect(convert('<p>é</p>'.b)).to eq("p 'é'\n")
      expect(convert('<p>é</p>'.encode(Encoding::ISO_8859_1))).to eq("p 'é'\n")
    end

    it 'is not changed' do
      source = "<p>a</p>\r\n".dup.force_encoding(Encoding::BINARY).freeze
      expect { convert(source) }.not_to raise_error
      expect(source.encoding).to eq(Encoding::BINARY)
    end

    it 'can be long, and nested deeply' do
      depth = RUBY_ENGINE == 'ruby' ? 300 : 100 # the stack of a JVM thread is smaller
      source = '<div>' * depth + '<p>x</p>' * 3000 + '</div>' * depth
      expect(render(source)).to eq(source)
    end
  end

  it 'loads without Rails, Prism or optparse' do
    files = IO.popen([RbConfig.ruby, "-I#{File.expand_path('../../lib/gem', __dir__)}", '-rruby2html', '-e',
                      "Ruby2html::Converter.convert('<p>x</p>'); puts $LOADED_FEATURES"], &:read)
    expect(files).to include('converter.rb')
    expect(files.lines.grep(%r{/(?:prism|optparse|active_support)\.rb})).to be_empty
  end
end
