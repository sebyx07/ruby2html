# frozen_string_literal: true

require_relative 'render_spec_helper'

# Random pages: written as HTML in every spelling HTML has for them, converted,
# and rendered. The result has to be the page, spelled as ruby2html does.
RSpec.describe Ruby2html::Converter, 'round trip' do
  # Generates a page as [source, expected HTML] pairs.
  class RandomPage
    BLOCKS = %w[div section article blockquote main nav fieldset].freeze
    INLINE = %w[b i em span a code small sl-badge].freeze
    VOID = %w[img input].freeze # inline ones: <br> and <hr> swallow the space around them
    NAMES = %w[id title href data-id data-user-name aria-label viewBox @click x-on:key.enter hidden disabled].freeze
    CHARACTERS = [*'a'..'e', 'é', '✓', '😀', '&', '<', '>', '"', "'", '\\', '#{x}', '#', "\u00A0", "\1", "\u{F0000}", '&amp;', '%>', '='].freeze
    ESCAPES = { '&' => '&amp;', '<' => '&lt;', '>' => '&gt;', '"' => '&quot;', "'" => '&#39;' }.freeze
    REFERENCES = { '&' => %w[&amp; &#38;], '<' => %w[&lt; &#x3C;], '>' => %w[&gt; >], '"' => %w[&quot; &#34;],
                   "'" => %w[&#39; &apos;], 'é' => %w[é &eacute; &#233;], "\u00A0" => ["\u00A0", '&nbsp;'] }.freeze

    def initialize(random)
      @random = random
    end

    def page
      blocks(3)
    end

    private
      def pick(array) = array[@random.rand(array.size)]
      def chance?(percent) = @random.rand(100) < percent
      def times(range, &) = Array.new(@random.rand(range), &)

      def join(pairs, separator = '')
        [pairs.map(&:first).join(separator), pairs.map(&:last).join]
      end

      # Whitespace a browser doesn't show
      def gap
        pick(['', ' ', "\n", "\n    ", "\t\n "])
      end

      # Whitespace it does show
      def space
        [pick([' ', "\n  ", "  \t"]), ' ']
      end

      def blocks(depth)
        pairs = times(1..3) { block(depth) }.map { |source, html| [gap + source + gap, html] }
        join(pairs)
      end

      def block(depth)
        case @random.rand(10)
        when 0 then list(depth)
        when 1 then table
        when 2 then raw
        when 3 then preformatted('pre')
        when 4 then ['<!-- note -->', '<!-- note -->']
        when 5 then svg
        else
          source, html = depth.zero? || chance?(50) ? inline(2) : blocks(depth - 1)
          element(pick(BLOCKS), [gap + source + gap, html])
        end
      end

      # Words and inline elements, sometimes with a space between them
      def inline(depth)
        pairs = times(1..4) do
          if depth.zero? || chance?(50) then text
          elsif chance?(20) then void(pick(VOID))
          elsif chance?(10) then preformatted('textarea')
          else element(pick(INLINE), inline(depth - 1))
          end
        end
        join(pairs.flat_map { |pair| chance?(60) ? [space, pair] : [pair] }.drop_while { |pair| pair.last == ' ' })
      end

      def element(name, (source, html), end_tag: true)
        attribute_source, attributes = attributes()
        name_source = chance?(10) ? name.upcase : name
        ["<#{name_source}#{attribute_source}#{gap}>#{source}#{"</#{name_source}>" if end_tag}", "<#{name}#{attributes}>#{html}</#{name}>"]
      end

      def void(name)
        source, attributes = attributes()
        ["<#{name}#{source}#{pick([' /', ' ', ' / '])}>", "<#{name}#{attributes} />"]
      end

      # End tags are optional here.
      def list(depth)
        name = pick(%w[ul ol])
        items = times(1..3) do
          source, html = depth.zero? || chance?(70) ? inline(1) : blocks(depth - 1)
          element('li', [source + gap, html], end_tag: chance?(50))
        end
        element(name, join(items.map { |source, html| [gap + source, html] }))
      end

      def table
        rows = times(1..3) do
          cells = times(1..3) { element(pick(%w[td th]), inline(1), end_tag: chance?(50)) }
          element('tr', join(cells), end_tag: chance?(50))
        end
        element('table', join([[gap, ''], element('tbody', join(rows), end_tag: chance?(50))]))
      end

      def raw
        name = pick(%w[script style])
        text = pick(["a < b && 'c'", 'x = "</div>\\n"', '#{x} #x \\', "a\nb\n\nJS\nCSS"])
        ["<#{name}>#{text}</#{name}>", text.include?("\n") ? "<#{name}>#{text}\n</#{name}>" : "<#{name}>#{text}</#{name}>"]
      end

      def preformatted(name)
        pairs = times(1..3) { text }.flat_map { |pair| [pair, [pick([' ', "\n", "  \n\t"])] * 2] }
        source, html = join(pairs)
        ["<#{name}>#{source}</#{name}>", "<#{name}>#{html}</#{name}>"]
      end

      def svg
        ['<p><svg viewBox="0 0 1 1"><linearGradient id="g"/> <text>a <tspan>b</tspan></text></svg></p>',
         '<p><svg viewBox="0 0 1 1"><linearGradient id="g"></linearGradient><text>a <tspan>b</tspan></text></svg></p>']
      end

      def text
        characters = times(1..5) { pick(CHARACTERS) }.join.chars
        join(characters.each_with_index.map { |char, index| [reference(char, characters[index + 1]), ESCAPES.fetch(char, char)] })
      end

      # `<` and `&` may stand for themselves in front of what can't continue them.
      def reference(char, following)
        return char if %w[& <].include?(char) && following == '"' && chance?(50)

        pick(REFERENCES.fetch(char, [char]))
      end

      def attributes
        pairs = NAMES.shuffle(random: @random).take(@random.rand(4)).map do |name|
          next [pick([' ', "\n  "]) + name, " #{name}"] if %w[hidden disabled].include?(name)

          source, value = chance?(80) ? text : times(1..1) { @random.rand(200).to_s }.then { |number| number * 2 }
          [" #{name}#{gap}=#{gap}#{quoted(source)}", %( #{name}="#{value}")]
        end
        join(pairs)
      end

      def quoted(source)
        return source if !source.match?(/[\s"'=<>`]/) && !source.empty? && chance?(50)

        chance?(50) ? "\"#{source.gsub('"', '&quot;')}\"" : "'#{source.gsub("'", '&#39;')}'"
      end
  end

  # Attribute names in lower case, as HTML reads them, in alphabetical order:
  # ruby2html groups data-* and aria-*.
  def normalize(html)
    html.gsub(/<[a-zA-Z][^>]*>/) do |tag|
      attributes = tag.scan(%r{ [^\s=">/]+(?:="[^"]*")?})
      name = tag[/\A<[^\s>]+/]
      attributes = attributes.map { |attribute| attribute.sub(/\A[^=]+/, &:downcase) }.sort unless name == '<svg'
      "#{name}#{attributes.join}#{' /' if tag.end_with?(' />')}>"
    end
  end

  def render(__code__)
    Ruby2html::Render.new { instance_eval(__code__) }.render.to_s
  end

  it 'renders converted pages to the same HTML' do
    random = Random.new(RSpec.configuration.seed)
    250.times do
      source, expected = RandomPage.new(random).page
      code = described_class.convert(source, erb: false)
      expect(normalize(render(code))).to eq(normalize(expected)), -> { "#{source}\n\n#{code}\n#{render(code)}\n\n#{expected}" }
    end
  end

  # Text made to get out of a string or heredoc, in all places that hold some.
  # As code it would throw.
  it 'never makes code of the text of a page' do
    attacks = ['#{throw :ran}', "\nJS\nthrow :ran\n<<~JS", "\nCSS\nthrow :ran\n<<~CSS", "\nJSON\nthrow :ran\n<<~JSON", "\nHTML\nthrow :ran\n<<~HTML",
               "'\nthrow :ran\n'", "\"\nthrow :ran\n\"", "'; throw :ran; '", '"; throw :ran; "', "\n=end\nthrow :ran\n=begin\n", "\nthrow :ran\n__END__\n"]
    # The converter's own markers, what it escapes, and what ends up as nothing.
    pieces = ["\0", "\0", "\1", '\\', "\n", "\r", "\u2028", "\u{F0000}", '#', '`', "'", '"', ' ', '_', '&#0;', '&#10;', '&#35;', '<%%', '%%>', '<%# a %>', '<%#']
    places = ['<p>', '</p>'], ['<a title="', '">b</a>'], ["<a title='", "'>b</a>"], ['<a ', '>b</a>'], ['<x-', '></x->'], ['<pre>', '</pre>'],
             ['<title>', '</title>'], ['<script>', '</script>'], ["<script>\n", "\n</script>"], ["<style>\n", "\n</style>"],
             ["<script type=\"application/json\">\n", "\n</script>"], ["<script type=\"text/html\">\n", "\n</script>"], ['<!--', '-->'], ['<!', '>']
    random = Random.new(RSpec.configuration.seed)
    sources = Array.new(4000) do
      text = "a\n#{attacks.sample(random:)}#{attacks.sample(random:)}".chars
      random.rand(0..3).times { text.insert(random.rand(0..text.size), pieces.sample(random:)) }
      places.sample(random:).join(text.join)
    end
    converted = sources.count do |source|
      code = described_class.convert(source, erb: random.rand(2).zero?)
      expect { render(code) }.not_to raise_error, -> { "#{source.inspect}\n#{code}" }
      true
    rescue described_class::Error
      false
    end
    expect(converted).to be > 1000
  end

  it 'converts what ruby2html writes to code that writes the same' do
    random = Random.new(RSpec.configuration.seed)
    50.times do
      _, html = RandomPage.new(random).page
      code = described_class.convert(html, erb: false)
      again = described_class.convert(render(code), erb: false)
      expect(again).to eq(code), -> { "#{html}\n\n#{code}\n#{again}" }
    end
  end
end
