# frozen_string_literal: true

require 'rails_helper'
require_relative '../render_spec_helper'
require_relative 'support/template_rendering'

# Runs a template's compiled source as ActionView does, as a method of the view,
# and reports all a caller can observe: the page (as far as it got), its
# encoding, the error with the template's backtrace lines, and the order the
# template's own code ran in.
module CompiledTemplate
  PATH = 'compiled_template.html.rb'
  LOCALS = %w[title url items flag].freeze

  # Leaves #to_s by raising or throwing.
  Unprintable = Struct.new(:exit) { def to_s = exit.call }
  RAISES = Unprintable.new(-> { raise IOError, 'to_s' }).tap { |object| def object.inspect = 'RAISES' }
  THROWS = Unprintable.new(-> { throw :out, 'thrown' }).tap { |object| def object.inspect = 'THROWS' }
  Text = Struct.new(:to_s)
  Safe = Struct.new(:to_s) { def html_safe? = true }

  class View
    attr_reader :log

    def initialize(renderer)
      @__r2h = renderer
      @log = []
      @user = { name: 'Ann <3', id: 7 }
    end

    # Notes that it was evaluated, and when.
    def v(value = nil)
      @log << [value.class, (value if value.is_a?(Integer)), @__r2h.current_output.bytesize]
      value
    end

    def call(value) = v(value)
    def href = v('/implicit?a&b')
    def boom(message = 'boom') = raise(IOError, message)
    def raises = RAISES
    def throws = THROWS
    def text(value) = Text.new(value)
    def safe(value) = Safe.new(value)
    def basic = BasicObject.new
    def __r2h_helpers = self
    def capture(&block) = v(block.call.class.name)
  end

  Outcome = Struct.new(:html, :encoding, :value, :error, :lines, :log)

  module_function

  def compile(source, optimize: true)
    Ruby2html::RailsComponents::TemplateCompiler.compile(source, LOCALS, optimize:).source
  end

  def run(source, renderer_class, optimize:)
    renderer = renderer_class.new
    view = View.new(renderer)
    view.singleton_class.class_eval(<<~RUBY, PATH, 0) # rubocop:disable Style/EvalWithLocation -- its lines are what is compared
      def template(title:, url:, items:, flag:)
        __r2h_renderer = @__r2h; #{compile(source, optimize:)}
      end
    RUBY
    begin
      value = view.template(title: 'T & t', url: '/u?a=1&b=2', items: [1, 'two', nil], flag: false) { |name| "<#{name}>" }
    rescue StandardError => e
      error = [e.class, e.message.gsub(/0x\h+/, '0x')]
      # JRuby reports an argument on a later line at the first line of the call, unless it is in parentheses.
      lines = e.backtrace_locations.filter_map { |location| location.lineno if location.path == PATH } unless RUBY_ENGINE == 'jruby'
    end
    html = renderer.current_output
    Outcome.new(html&.b&.gsub(/0x\h{8,}/, '0x'), html&.encoding, value.class, error, lines, view.log)
  end
end

# Random templates: every argument shape next to every other, over one or
# several lines, in blocks, conditions and rescues.
class RandomTemplate
  TAGS = %w[div span p a li h1 td turbo_frame title nav].freeze
  VOID_TAGS = %w[br img input].freeze
  NAMES = %w[class id href title hidden style data aria data_x draggable width].freeze
  QUOTED_NAMES = ["'data-id': ", "'aria-label' => ", "'é': ", ":'x-y' => ", "'class' => ", "'da' 'ta' => ", '"on#{1}": ', "v('dyn') => ", "'a b': "].freeze
  LITERALS = ["'x'", '"a & b"', "'é 🎉'", "''", '"\n\t"', "'it\\\'s'", "'\#{no}'", '1', '-2', '1.5', ':sym', 'true', 'false', 'nil', '%w[a b]',
              "['a', nil, ['b', :c]]", '{ a_b: 1, c: nil }', "{ active: true, 'b' => false }", '{}', '[]', "'a' 'b'", '"\xFF"', '"\u00e9"', '?q',
              '1r', '__LINE__', '"\0"', "{ font_size: '12px', color: nil }"].freeze
  VALUES = ['url', 'title', '@user[:name]', 'v(3)', "v('<')", 'v(nil)', 'v(true)', 'v(false)', "v(['a', nil, 'b&'])", 'v({ a_b: 1, "c" => true })',
            "v('&'.html_safe)", 'v(:sym)', 'v(2.5)', 'v(2**70)', "text('<t>')", "safe('<s>')", "v('é'.encode('ISO-8859-1'))", "v('é'.b)",
            "v('日'.encode('Shift_JIS'))", 'v("\xFF")', '"a#{v(1)}b"', '(v 1; v 2)', 'v { v }', 'items', 'flag', 'flag ? v(1) : v(2)', 'v(1) && nil',
            'v do v end', '__LINE__', 'basic', '-> { }.class', '[*items]', '{ **v({ a: 1 }) }', 'yield(:slot)'].freeze
  RAISING = ['raises', 'throws', 'boom', "v(\"\\xFF\".dup.force_encoding('Shift_JIS'))", 'v({ "a b" => 1 })', 'v([raises])', 'v({ a: raises })', 'v({ "" => 1 })'].freeze
  CONTENT = ['v 1', "v 'a', &nil", 'v v 2', "span('x', class: 'y')", "capture { span url, class: 'z' }"].freeze

  def initialize(seed)
    @random = Random.new(seed)
  end

  def source = statements(0)

  private
    def pick(list) = list.sample(random: @random)
    def chance?(percent) = @random.rand(100) < percent

    def statements(depth)
      Array.new(@random.rand(1..4)) { statement(depth) }.join(pick(["\n", "\n\n", '; ', "\n# comment 'x', class: 1\n"]))
    end

    def statement(depth)
      case @random.rand(20)
      when 0 then "begin\n#{statements(depth + 1)}\nrescue IOError, ArgumentError, EncodingError => e\n  plain e.class\nend"
      when 1 then "#{call(depth)} #{pick(['if', 'unless'])} flag"
      when 2 then "items.each do |x|\n#{call(depth, 'x')}\nend"
      when 3 then pick(["items.map { #{call(depth, '_1')} }", "v(catch(:out) { #{call(depth + 1)} })"])
      when 4 then "x = #{call(depth)}\nv(x)"
      when 5 then pick(["plain #{pick(VALUES)}", "plain 'a<'", "component '<i>'", "plain 'k' => 1", 'doctype', "html_comment '-->'", "plain \"\#{b 'x', class: 'y'}\""])
      when 6 then "p <<~X, class: #{pick(LITERALS + VALUES)}\n  a \#{v 1} b\nX"
      when 7 then "title = 'local'\nh2 title, class: title"
      when 8 then "flag ? #{parenthesized(depth)} : #{parenthesized(depth)}"
      when 9 then "svg(#{attributes('url').join(', ')}) { |s| s.g { #{call(depth + 1)} } }"
      else call(depth)
      end
    end

    def parenthesized(depth) = "(#{call(depth)})"

    def call(depth, local = 'url')
      void = chance?(15)
      name = pick(void ? VOID_TAGS : TAGS)
      name = 'custom_element' if (custom = chance?(8))
      arguments = attributes(local)
      block = depth < 4 && chance?(void ? 5 : 45)
      arguments.unshift(value(local)) if chance?(block || void ? 10 : 60)
      arguments.unshift(pick(["'my-x'", "'my-x'", "'BR'", 'url'])) if custom
      return "#{name} #{pick(CONTENT)}" if arguments.empty? && !block && !custom && chance?(30)

      list = arguments.join(pick([', ', ', ', ",\n   ", ", # it's, a\n\n  "]))
      if chance?(40) || arguments.empty?
        arguments.empty? && chance?(50) ? "#{name}#{block(depth) if block}" : "#{name}(#{pick(['', "\n"])}#{list}#{pick(['', ",\n", "\n"]) unless list.empty?})#{block(depth) if block}"
      else
        "#{name} #{list}#{block ? do_block(depth) : ''}"
      end
    end

    def block(depth) = pick([-> { do_block(depth) }, -> { " { #{pick([statements(depth + 1), value('url'), ''])} }" }]).call
    def do_block(depth) = " do#{pick(['', ' |y|', ' # c'])}\n#{pick([statements(depth + 1), statements(depth + 1), value('url')])}\nend"

    def value(local)
      return pick(RAISING) if chance?(4)

      pick([-> { pick(LITERALS) }, -> { pick(VALUES) }, -> { local }]).call
    end

    def attributes(local)
      names = NAMES.shuffle(random: @random).take(pick([0, 0, 1, 1, 2, 3])).map do |name|
        next pick(['url:', 'flag:']) if chance?(3)

        "#{chance?(6) ? pick(QUOTED_NAMES) : "#{name}: "}#{value(local)}"
      end
      names.push('**v({ lang: 1 })') if chance?(3)
      names.uniq { |attribute| attribute[/\A\S+/] } # Ruby warns about a name given twice
    end
end

RSpec.describe Ruby2html::RailsComponents::TemplateCompiler do
  # The receivers alone; the folding of literal markup is described below.
  def rewrite(source)
    described_class.compile(source, optimize: false).source
  end

  it 'prefixes receiverless tag calls with the renderer' do
    expect(rewrite("div class: 'a' do\n  h1 'x'\nend")).to eq("__r2h_renderer.div class: 'a' do\n  __r2h_renderer.h1 'x'\nend")
  end

  it 'maps dashed tags and plain/component' do
    expect(rewrite("turbo_frame id: 1\nplain 'x'")).to eq("__r2h_renderer.turbo_frame id: 1\n__r2h_renderer.plain 'x'")
  end

  it 'routes render through the helpers proxy' do
    expect(rewrite("render partial: 'x'")).to eq("__r2h_helpers.render partial: 'x'")
  end

  it 'routes Rails helpers through the helpers proxy and reports it' do
    compiled = described_class.compile("link_to 'a', '/'")
    expect(compiled.source).to eq("__r2h_helpers.link_to 'a', '/'")
    expect(compiled.uses_helpers).to be(true)
  end

  it 'leaves calls with receivers, locals, unknown methods and def bodies alone' do
    source = "f.label :x\nfoo = 1\nfoo\nroot_path\ntap { }\ndef bar = div"
    expect(described_class.compile(source).source).to eq(source)
  end

  it 'leaves the block of a renderer of its own alone, and only that' do
    allow_any_instance_of(Prism::ConstantPathNode).to receive(:name).and_raise(NoMethodError) # Ruby 3.3 ships such a Prism
    source = "Render.new { p 1 }\nRuby2html::Render.new { p 1 }\n::Ruby2html::\n  Render.new { p 1 }"
    expect(rewrite(source)).to eq(source)
    expect(rewrite('MyRender.new { p 1 }; Admin::Render::Card.new { p 1 }'))
      .to eq('MyRender.new { __r2h_renderer.p 1 }; Admin::Render::Card.new { __r2h_renderer.p 1 }')
  end

  it 'keeps line structure and multibyte text intact' do
    source = "h1 'café'\n\np 'ü'"
    expect(rewrite(source)).to eq("__r2h_renderer.h1 'café'\n\n__r2h_renderer.p 'ü'")
  end

  it 'spells out a shorthand Hash value that is a tag or a helper' do
    expect(rewrite('foo(title:, url:, render:)'))
      .to eq('foo(title: __r2h_renderer.title, url:, render: __r2h_helpers.render)')
  end

  it 'returns nil for invalid Ruby so the original error surfaces' do
    expect(described_class.compile('div do')).to be_nil
  end

  # ActionView evaluates a template as a method body: parse it as one.
  describe 'method body context' do
    include TemplateRendering

    it 'compiles a yield' do
      expect(rewrite("plain yield\nmain { plain yield(:head) }"))
        .to eq("__r2h_renderer.plain yield\n__r2h_renderer.main { __r2h_renderer.plain yield(:head) }")
    end

    it 'yields to the page from a .html.rb layout, with self = the view' do
      allow(described_class).to receive(:compile).and_wrap_original do |original, *args, **options|
        original.call(*args, **options) || raise('fell back to the closure strategy')
      end
      layout = <<~RUBY
        # frozen_string_literal: true
        html do
          head { plain yield(:head) }
          body(class: self.class.name.nil?.to_s) do
            main do
              plain yield
            end
          end
        end
        plain yield(:none)
        plain __LINE__
      RUBY
      html = render_template(
        { 'spec/show.html.rb' => "content_for(:head) { meta charset: 'utf-8' }\np 'a & b'", 'layouts/spec.html.rb' => layout },
        layout: 'spec'
      )

      expect(html).to eq('<html><head><meta charset="utf-8" /></head><body class="true"><main><p>a &amp; b</p></main></body></html>11')
    end

    it 'keeps line numbers after a yield' do
      templates = { 'spec/show.html.rb' => "p 'x'", 'layouts/spec.html.rb' => "# locals: ()\n\nplain yield\nraise 'boom'\n" }
      expect { render_template(templates, layout: 'spec') }.to raise_error(ActionView::Template::Error) { |error|
        expect(error.cause.backtrace_locations.first.lineno).to eq(4)
      }
    end

    it 'leaves a source a method body cannot hold to the closure strategy, where next ends the block' do
      expect(described_class.compile("p 'a'\nnext if true\np 'b'")).to be_nil
      expect(render_source("p 'a'\nnext if true\np 'b'")).to eq('<p>a</p>')
    end

    it 'compiles a top-level return' do
      expect(rewrite("p 'a'\nreturn if @done\np 'b'")).to eq("__r2h_renderer.p 'a'\nreturn if @done\n__r2h_renderer.p 'b'")
    end

    it 'knows locals whatever their names' do
      names = ['title', :title, :class, :if, :'data-x', :Upper, :'é']
      expect(described_class.compile("h2 title\np é", names).source).to eq("__r2h_renderer.h2 title\n__r2h_renderer.p é")
    end
  end

  # The handler puts code before and after the template, on its first and last line.
  describe 'what only counts at the start of a line' do
    include TemplateRendering

    it 'renders a template that starts with =begin, with its line numbers' do
      source = "=begin\nh1 'old'\n=end of it\np 'a'\n=begin\nh1 'old'\n=end\nplain __LINE__\nraise 'boom' if @boom"
      expect(render_source(source)).to eq('<p>a</p>8')
      expect { render_source(source, assigns: { boom: true }) }.to raise_error(ActionView::Template::Error) { |error|
        expect(error.cause.backtrace_locations.first.lineno).to eq(9)
      }
      expect(render_source("=begin\n=end")).to eq('')
    end

    it 'ignores everything from __END__ on' do
      expect(render_source("p 'a'\nplain __LINE__\n__END__\nh1 'b' do\n=begin\n__END__\n")).to eq('<p>a</p>2')
      expect(render_source("=begin\n__END__\n=end\np <<~X\n__END__\nX\n__END__")).to eq("<p>__END__\n</p>")
      expect(render_source("__END__\np 'a'")).to eq('')
    end

    it 'keeps what an early return gives: nothing, as in ERB, annotated or not' do
      source = "=begin\n=end\np 'a'\nreturn if true\np 'b'\n__END__\nx"
      previous = ActionView::Base.annotate_rendered_view_with_filenames
      [false, true].each do |annotate|
        ActionView::Base.annotate_rendered_view_with_filenames = annotate
        erb = render_template({ 'spec/show.html.erb' => '<p>a</p><% return if true %>' })
        expect(render_source(source)).to eq(erb).and be_blank
      end
      expect(render_source("=begin\n=end\np 'a'\n__END__\nx")).to match(%r{\A<!-- BEGIN .+ --><p>a</p><!-- END .+ -->\z})
    ensure
      ActionView::Base.annotate_rendered_view_with_filenames = previous
    end
  end

  describe 'folding literal markup' do
    def compile(source) = CompiledTemplate.compile(source)

    it 'renders a literal element at compile time' do
      expect(compile("h1 'Tom & Jerry', class: %w[a b], data: { id: 1 }, hidden: true"))
        .to eq('__r2h_renderer.__r2h_html("<h1 class=\"a b\" data-id=\"1\" hidden>Tom &amp; Jerry</h1>".freeze)')
      expect(compile('br')).to eq('__r2h_renderer.__r2h_html("<br />".freeze)')
      expect(compile("plain '<'\ndoctype\nhtml_comment 'x'\ncustom_element 'my-x', 'y'\nsvg width: 1").lines(chomp: true))
        .to eq(['&lt;', '<!DOCTYPE html>', '<!-- x -->', '<my-x>y</my-x>', '<svg width=\"1\"></svg>']
          .map { |html| "__r2h_renderer.__r2h_html(\"#{html}\".freeze)" })
    end

    it 'renders a block of literal elements with its parent' do
      expect(compile("footer class: 'f' do\n  # legal\n  p '©'\n  hr\nend"))
        .to eq("__r2h_renderer.__r2h_html(\"<footer class=\\\"f\\\"><p>\\u00A9</p><hr /></footer>\".freeze\n\n\n\n)")
    end

    it 'renders a literal start tag, and passes dynamic content or the block' do
      expect(compile("div class: 'card' do\n  span title, class: 'x'\nend")).to eq(<<~'RUBY'.chomp)
        __r2h_renderer.__r2h_tag("</div>".freeze, nil, "<div class=\"card\">".freeze) do
          __r2h_renderer.__r2h_tag("</span>".freeze, (title), "<span class=\"x\">".freeze)
        end
      RUBY
    end

    it 'passes dynamic attribute values between the literal ones, each on its line' do
      expect(compile("a 'Home', # why\n  class: 'n',\n  href: url,\n  id: t(:x), title:")).to eq(<<~'RUBY'.chomp)
        __r2h_renderer.__r2h_tag(nil, nil, "<a class=\"n\" href=\"".freeze, :"href",

        (url), "\" id=\"".freeze, :"id",
        (t(:x)), "\" title=\"".freeze, :"title", (title), "\">Home</a>".freeze)
      RUBY
    end

    {
      'a double splat' => "div class: 'x', **v({})", 'a splat' => "div(*v(['x']), class: 'x')", 'a block argument' => "div(class: 'x', &:to_s)",
      'a dynamic name' => "div \"a\#{1}\": 'x', v(:b) => 1", 'an attribute given twice' => "div class: 'a', 'class' => v(1)",
      'an invalid name' => "div 'a b': url, class: 'x'", 'an invalid literal name' => "div 'a>': 1", 'an empty name' => "div '': 1",
      'two arguments' => "div 'a', url, class: 'x'", 'an invalid element name' => "custom_element 'a b', class: 'x'",
      'a dynamic element name' => "custom_element url, class: 'x'", 'a void tag with a block' => "br(class: 'x') { v }",
      'a void tag with dynamic content' => "br v(1), class: 'x'", 'dynamic content next to a block' => "div(v(1), class: 'x') { v }",
      'invalid UTF-8' => 'p "\xFF"', 'an svg builder' => 'svg(width: 1) { |s| s.g }', 'text without attributes' => 'p url',
      'a block without attributes' => 'p { v }', 'an Array as content' => "p ['a']", 'a keyword the method has not' => "plain 'x', class: 'y'",
      'a Hash given to a method without attributes' => "plain 'a' => 1", 'a method that is no tag' => "div { __r2h_html '<b>' }",
      'a placeholder in a void tag that drops its content' => %q(br v(1), title: "\u{10FFFF}r2h\u{10FFFF}"),
      'defined?' => "v(defined?(div(class: 'x')))", 'several lines around a heredoc' => "p <<~X,\n  text\nX\n  class: 'x'"
    }.each do |what, source|
      it "leaves #{what} to the call itself" do
        expect(compile(source)).to eq(rewrite(source)).and include('__r2h_renderer.')
      end
    end

    # A CRuby bug (3.4 and 4.0) that a failed attempt to fold would wake up for the whole process.
    it 'does not disturb the arity check of later calls' do
      [Ruby2html::Render, RenderSpecHelper::PURE_RENDER].each do |renderer_class|
        ["plain { }\nplain 1", 'component { }', "component '<b>'", 'html_comment { }', "html_comment 'x'"].each { |source| described_class.compile(source) }
        %w[plain component html_comment].each do |name|
          expect(CompiledTemplate.run("#{name} { }", renderer_class, optimize: true).error).to eq([ArgumentError, 'wrong number of arguments (given 0, expected 1)'])
        end
      end
    end

    it 'leaves a tag the application has redefined to its method' do
      Ruby2html::Render.define_method(:mark) { |*, **attributes| super('mine', **attributes) }
      expect(compile("mark 'x', class: 'y'")).to eq("__r2h_renderer.mark 'x', class: 'y'")
    ensure
      Ruby2html::Render.remove_method(:mark)
    end

    it 'leaves a tag whose implementation the application has changed underneath' do
      extension = Module.new { def custom_element(name, content = nil, **attributes) = super(name, content, **attributes, nonce: 'n') }
      implementation = Ruby2html::IMPLEMENTATION.dup
      renderer = Class.new(Ruby2html::Render) { prepend extension }
      stub_const('Ruby2html::Render', renderer)
      expect(compile("svg width: 1\ndiv class: 'x'")).to eq("__r2h_renderer.svg width: 1\n__r2h_renderer.__r2h_html(\"<div class=\\\"x\\\"></div>\".freeze)")

      implementation.prepend(Module.new { def img(content = nil, **attributes) = super })
      stub_const('Ruby2html::IMPLEMENTATION', implementation)
      stub_const('Ruby2html::Render', Class.new { include implementation })
      expect(compile("img src: '/a'")).to eq("__r2h_renderer.img src: '/a'")
    end

    it 'takes the names a shorthand attribute can have' do
      expect(compile('a href:, title:, cite:, id: 1')).to include('(href)', '(title)', '(__r2h_renderer.cite)')
      %w[class for if self nil it __FILE__].each { |word| expect(compile("div(#{word}:, id: 1)")).to eq("__r2h_renderer.div(#{word}:, id: 1)") }
      expect(compile("label 'a' 'b', 'data-' 'id' => url")).to include('.freeze, :"data-id", (url)')
    end

    it 'leaves a source that is not UTF-8 alone' do
      source = "p 'Ã©', class: 'x'".encode(Encoding::ISO_8859_1) # whose bytes are also UTF-8, for é
      expect(described_class.compile(source).source).to eq("__r2h_renderer.p 'Ã©', class: 'x'".encode(Encoding::ISO_8859_1))

      # ASCII only, but "\xC3\xA9" is two characters in it.
      source = %q(p "\xC3\xA9", class: 'x').encode(Encoding::ISO_8859_1)
      expect(described_class.compile(source).source).to eq("__r2h_renderer.#{source}".encode(Encoding::ISO_8859_1))
      expect(described_class.compile(source.encode(Encoding::US_ASCII)).source).to include('__r2h_html')
    end
  end

  describe 'the spot of an error, for the error page' do
    # The highlighted text, on the template's line, for an error in the compiled source.
    def highlighted(source, highlight, lineno: 1)
      script_lines = ["def x\n", *"prologue; #{CompiledTemplate.compile(source)}".lines, "epilogue\n"]
      first_column = script_lines[lineno].b.index(highlight.b)
      spot = { first_lineno: lineno + 1, last_lineno: lineno + 1, script_lines:, snippet: script_lines[lineno],
               first_column:, last_column: first_column + highlight.bytesize }
      translated = described_class.translate_spot(spot, source, 1)
      expect(translated).to include(first_lineno: lineno, last_lineno: lineno, script_lines: source.lines, snippet: source.lines[lineno - 1])
      [translated[:first_column], translated[:last_column]]
    end

    it 'is where the value stands in the template' do
      source = "span url.nme, class: url.nme\np 'é', id: items.nope,\n  class: 'x'\nh1(title.no) if flag"
      expect(highlighted(source, '.nme')).to eq([8, 12])
      expect(highlighted(source, '.nope', lineno: 2)).to eq([17, 22])
      expect(highlighted(source, '.no', lineno: 4)).to eq([8, 11])
      expect(highlighted('p url.a, id: url.b, class: title.a', 'title.a')).to eq([27, 34])
    end

    it 'is the occurrence that failed, not the first one like it' do
      {
        "div id: x.shift.nme, title: x.shift.nme, 'x.shift.nme': 1 do x.shift.nme end" => ['x.shift.nme', [8, 28, 61]],
        "p 'x.shift.nme', id: x.shift.nme #x.shift.nme" => ['x.shift.nme', [21]],
        'v :"x.shift.nme", x.shift.nme' => ['x.shift.nme', [18]],
        'title title, id: 1' => ['title', [6]], # the first is the tag
        'p id: 1, title: title, class: title' => ['title', [16, 30]]
      }.each do |source, (text, columns)|
        compiled = CompiledTemplate.compile(source)
        spots = compiled.to_enum(:scan, /(?<=[( ])#{Regexp.escape(text)}(?=[) ,]|\z)/).map do
          { first_lineno: 2, last_lineno: 2, script_lines: ["def x\n", compiled], snippet: compiled,
            first_column: Regexp.last_match.begin(0), last_column: Regexp.last_match.end(0) }
        end
        expect(spots.map { |spot| described_class.translate_spot(spot, source, 1)[:first_column] }).to eq(columns), source
      end
    end

    it 'finds a shorthand value' do
      expect(highlighted('v(title:)', 'title')).to eq([2, 7])
    end

    it 'is no part of the line when the template has no such text, or it spans lines' do
      expect(highlighted("p 'x', id: url", '__r2h_tag')).to eq([0, 0])
      spot = { first_lineno: 2, last_lineno: 3, script_lines: ["def x\n", "v(\n", "1)\n"], snippet: "v(\n", first_column: 0, last_column: 2 }
      expect(described_class.translate_spot(spot, "v(\n1)", 1)).to include(first_lineno: 1, last_lineno: 2, first_column: 0, last_column: 0)
    end
  end

  # Same page, errors, backtrace lines and evaluation order as the calls themselves.
  describe 'equivalence of the folded template' do
    include TemplateRendering

    def expect_same(source, label = nil)
      outcomes = RenderSpecHelper.implementations.transform_values do |renderer_class|
        plain, folded = [false, true].map { |optimize| CompiledTemplate.run(source, renderer_class, optimize:) }
        expect(folded).to eq(plain), <<~TEXT
          #{label}
          #{source}
          ---
          #{CompiledTemplate.compile(source)}
          ---
          plain:  #{plain.to_h}
          folded: #{folded.to_h}
        TEXT
        # Only a tag method written in Ruby has backtrace lines of its own.
        folded.tap { |outcome| outcome.lines&.uniq! }
      end
      expect(outcomes.values.uniq.size).to eq(1), "implementations differ: #{outcomes}\n#{source}"
      outcomes.values.first
    end

    [
      "div class: 'a' do\n  v(1)\n  nil\nend", "div(class: 'a') { 'text' }", "div(class: 'a') { :sym }", "div(class: 'a') { 1.5 }",
      "div(class: 'a') { [1] }", "div(class: 'a') { }", "div(class: 'a') { nil }", "div(class: 'a') { plain '' }",
      "div(class: 'a') { plain ''; 'text' }", "div(class: v(1)) { 'text' }", 'div(class: v(nil)) { }',
      "div(class: v(nil), id: v(1), title: v(nil), lang: v('x'))", "div(class: v(false), 'data-a': v(false), hidden: v(true), 'aria-b': v(true))",
      "a 'Home', href: url, class: 'n'", "a title, href: url, class: 'n'", "a v(title), class: v('n'), id: 'i', href: v(url)", 'a title:, href:',
      "p v(1), class: (p v(2), class: 'in')", "p((plain 'x'; 'y'), class: 'z')", "p class: capture { b 'x' }",
      'p v 1', "p v('a'), class: 'b' and v(2)", "p(class: 'x', id: v do v end)", "x = div class: 'a'\nv(x)", "v div(class: 'a')",
      "begin\n  p 'a', class: raises\nrescue IOError\n  plain 'r'\nend", "begin\n  p raises, class: 'a'\nrescue IOError\n  plain 'r'\nend",
      "begin\n  p class: 'a', id: v(1), title: raises\nrescue IOError\n  plain 'r'\nend",
      "begin\n  p(class: v(1)) { boom }\nrescue IOError\n  plain 'r'\nend",
      "begin\n  p \"\\xFF\".dup.force_encoding('Shift_JIS'), class: 'a'\nrescue EncodingError\n  plain 'r'\nend",
      "catch(:out) { p class: 'a', id: v(1), title: throws }\nplain 'c'", "v(catch(:out) { p throws, class: 'a' })\nplain 'c'",
      "catch(:out) { p(class: v(1)) { throw :out } }\nplain 'c'", "catch(:out) { p class: 'a', data: v({ a: [1, throws] }) }\nplain 'c'",
      "p class: [1, 2].each { |i| break i if i == 2 }, id: 'i'",
      "div class: 'a',\n    id: v(1),\n\n    title: boom", "div(\n  class: 'a',\n  id: v(1)\n) do\n  boom\nend", "div class: 'a' do\n\n  p class: 'b' do\n    boom\n  end\nend",
      "div class: 'a',\n    id: raises,\n    title: 1", "div 'a b': 1, class: v(1)", "p 'x'\ndiv class: 'a', 'b>' => v(1)", "p 'x'\ndiv class: 'a', 'b>' => v(nil)",
      "div class: 'a',\n    id: __LINE__, title: \"\#{__LINE__}\" do\n  plain __LINE__\nend\nplain __LINE__",
      "items.each { li _1, class: 'x' }", "items.each { |i| li(class: 'x', id: i) { plain i } }", "items.each { li it, class: 'x', id: it }",
      "x = 1\ndiv(class: 'a') { x += 1; y = 2 }\nplain x\nplain binding.local_variables.include?(:y)", "p = 'local'\np p, class: p",
      "[1, 2].each do |i|\n  div class: 'a' do\n    next if i == 1\n    plain i\n  end\nend", "div(class: 'a') { break }\nplain 'after'",
      "div class: 'a' do\n  return v(1) if flag.nil? || true\nend", "return div class: 'a' do\n  plain 'x'\nend",
      "not div class: 'a'", "div class: 'a' unless flag", "[div(class: 'a'), (span 'x')].each { |z| v(z) }", "v [(p 'x', class: 'y')]",
      "p <<~X, class: v('y')\n  a \#{b 'x', class: 'y'}\nX\np 'z'", "v(<<~X, div(class: 'a',\n  heredoc\nX\n  id: 'b'))",
      "if flag then div class: 'a' else span class: v(1) end", "div class: 'a', id: v(1); span 'x', class: 'y'; br", "div(class: 'a').to_s\ndiv(class: 'a')&.foo",
      "main class: 'a' do\n  plain yield\n  p yield(:x), class: 'b'\nend", "v(<<~X)\n  \#{p 'in', class: v('h')}\nX", "div class: \"a\" \\\n  'b', id: 'c'",
      "p <<~'url' 'b', class: 'x'\n  v(title)\nurl\nplain 'end'", "p 'x', class: [<<~A 'b', 'c'], id: v(1)\n  v(title)\nA",
      "div { p <<~A 'b' }\n  v(title)\nA", "p 'x', data: { <<~A 'b' => 1 }\n  v(title)\nA", "div 'data-' 'id' => url, 'a' 'b' => 1",
      %q(br v('x" onclick="y'.html_safe), title: "\u{10FFFF}r2h\u{10FFFF}"), %q(br v('x'.html_safe), "\u{10FFFF}r2h\u{10FFFF}": 1),
      %q(custom_element 'br', v('x'.html_safe), title: "\u{10FFFF}r2h\u{10FFFF}"), "plain 'a' => 1", "component 'a' => 1", "html_comment 'a' => v(1)",
      "div { __r2h_html '<b>' }", 'items.each { |i| li(i:, id: 1) }', 'items.each { li(it:, id: 1) }', "=begin\nx\n=end\ndiv class: 'a', # x, y: 1\n  # z\n  id: v(1) # w\nplain __LINE__", "ul class: 'l' do items.each do |i| li i, id: i, class: 'x' end end",
      "div style: { color: 'red', top: v(1) }, class: { a: flag, b: 1 }", "div data: { a: { b: v(1) }, c: nil }, class: 'x', aria: v({ a_b: 2 })", "lambda { div class: 'a' }.call",
      "div((v 1), class: 'x')", "div(v { |a, b| a }, class: 'x')", "div -v(1), class: 'x'", "div !flag, class: 'x'", "div v(1)..v(2), class: 'x'",
      "div({ a: 1 }, class: 'x')", "div(class: 'x', id: { a: v(1) })", "div \"\\u{10FFFF}r2h\\u{10FFFF}\", class: v('x')", "video controls: true, src: url do\n  track src: url, kind: 'x'\nend"
    ].each do |source|
      it("holds for #{source.inspect}") { expect_same(source) }
    end

    it 'holds for a local named like a keyword' do
      source = "# locals: (class: 'btn')\ndiv(class:, id: 'i') { plain 'hi' }"
      expect(render_source(source, locals: { class: 'c<' })).to eq('<div class="c&lt;" id="i">hi</div>')
    end

    it 'holds when the output buffer is swapped, frozen, relabelled or its own attribute' do
      ["@__r2h.current_output = +''.b", "@__r2h.current_output = ''.freeze", '@__r2h.current_output = nil',
       "@__r2h.current_output = String.new(encoding: 'UTF-16LE')", "plain 'a'"].each do |setup|
        ["p 'é', class: 'x'", "p title, class: 'x'", 'p class: url', 'p class: raises', "p @__r2h.current_output, class: 'x'",
         "p class: 'a', id: @__r2h.current_output", "p(class: 'x') { @__r2h.current_output = +'new'; 'text' }"].each do |call|
          expect_same("previous = @__r2h.current_output\nbegin\n  #{setup}\n  #{call}\nrescue => e\n  v e.message\nend\n" \
                      "swapped = @__r2h.current_output\n@__r2h.current_output = previous\nplain [swapped&.encoding.to_s, swapped&.b]")
        end
      end
    end

    it 'holds for random templates' do
      seed = Integer(ENV.fetch('TEMPLATE_SEED', 0))
      results = Array.new(Integer(ENV.fetch('TEMPLATES', 400))) do |index|
        source = RandomTemplate.new(seed + index).source
        next :invalid unless described_class.compile(source, CompiledTemplate::LOCALS)

        outcome = expect_same(source, "TEMPLATE_SEED=#{seed + index} TEMPLATES=1")
        [outcome.error&.first, CompiledTemplate.compile(source).include?('__r2h_tag')]
      end

      # The generator still makes valid templates that fold, some of which raise.
      expect(results.count(:invalid)).to be < results.size / 5
      expect(results).to include([nil, true], [IOError, true], [ArgumentError, true]) if results.size >= 400
    end

    Rails.root.glob('app/views/**/*.html.rb').each do |path|
      name = path.relative_path_from(Rails.root.join('app/views')).to_s

      it "holds for app/views/#{name}" do
        template = name.delete_suffix('.html.rb').sub(%r{/_(?=[^/]+\z)}, '/')
        partial = name.match?(%r{/_[^/]+\z})
        folded, plain = [true, false].map do |optimize|
          allow(described_class).to receive(:compile).and_wrap_original do |compile, *arguments, **options|
            compile.call(*arguments, **options, optimize:)
          end
          controller = Class.new(TemplateRendering::SpecController)
          controller.view_paths = [ActionView::FileSystemResolver.new(Rails.root.join('app/views').to_s)]
          assigns = { value: '<value>', complex_data: BenchmarkController::COMPLEX_DATA }
          partial ? controller.render(partial: template, assigns:) : controller.render(template:, assigns:, layout: false)
        end
        expect(described_class).to have_received(:compile).at_least(:twice)
        expect(folded).to eq(plain).and be_present
      end
    end
  end
end
