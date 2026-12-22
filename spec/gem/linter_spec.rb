# frozen_string_literal: true

require_relative 'linter_spec_helper'

LinterSpecHelper.describe Ruby2html::Linter do
  def rules(source, **options)
    lint(source, **options).map(&:rule)
  end

  it 'returns offenses with a place, a message and a fix' do
    offense = described_class.lint("div do\n\th1 'x'\n\t'é' 'y'\nend\n", path: 'a.html.rb').first
    expect(offense.to_h).to include(path: 'a.html.rb', line: 3, column: 2, rule: 'lost-text', severity: :error, source_line: "\t'é' 'y'",
                                    message: /nothing writes this string/, hint: "write it: `plain 'é' 'y'`")
  end

  it 'counts columns in characters' do
    expect(lint("div { b 'ééé'; 'x' }").first.column).to eq(16)
  end

  it 'reads invalid UTF-8' do
    expect(lint("div { b '\xff'; 'x' }").first.column).to eq(14)
  end

  it 'orders the offenses by place' do
    expect(lint("div { 'a'; b 'b'; 'c' }\nt('.x')").map { |offense| [offense.line, offense.column] }).to eq([[1, 7], [1, 19], [2, 1]])
  end

  it 'selects rules' do
    source = "t('.x')\ndiv 'a', 'b'"
    expect(rules(source, only: ['lost-output'])).to eq(['lost-output'])
    expect(rules(source, except: ['lost-output'])).to eq(['positional-arguments'])
    expect { rules(source, only: ['nope']) }.to raise_error(ArgumentError, 'unknown rule: nope')
  end

  it 'raises a clear error without Prism' do
    allow(Ruby2html::RailsComponents::TemplateCompiler).to receive(:available?).and_return(false)
    expect { lint('p 1') }.to raise_error(LoadError, /needs Prism.*gem "prism"/)
  end

  describe 'syntax errors' do
    it 'reports the first one, whatever rules are on' do
      offenses = lint("p 'x'\ndiv do\n", only: ['img-alt'])
      expect(offenses.map { |offense| [offense.rule, offense.severity] }).to eq([['syntax', :error]])
      expect(offenses.first.message).to end_with("the file can't be checked")
    end

    it 'takes a template as the body of a method' do
      expect_clean("div { plain yield }\nnext if @done\nreturn if @empty")
    end
  end

  describe 'what is checked' do
    it 'does not take a method in a template for its body' do
      skip 'this Prism does not check it' if Prism.parse('next').success?
      expect(rules("def helper\n  next\nend\np 'x'")).to eq(['syntax'])
      expect(rules("class A\n  yield\nend")).to eq(['syntax'])
      expect_clean("def helper = yield\ndiv { plain helper { 'x' } }\nnext if @done\nplain yield")
    end

    it 'checks a whole template, whatever its variant' do
      %w[show.html.rb show.html+phone.rb show.en.html.rb show.turbo_stream.rb].each { |name| expect(rules("t('.x')", path: name)).to eq(['lost-output']) }
    end

    it 'leaves other Ruby code alone' do
      expect_clean("t('.x')\ndiv 'a', 'b'\nclass A\n  def b = p('a', 'b')\n  html { t('.x') }\nend", path: 'a.rb')
    end

    it 'checks the blocks that run on a renderer' do
      expect_offenses('lost-output', "x = Ruby2html::Render.new(self) { »t('.x') }.render", path: 'a.rb')
      expect_offenses('lost-output', "x = ::Ruby2html::Render.new { »t('.x') }", path: 'a.rb')
      expect_offenses('lost-output', "html(self) { »t('.x') }", path: 'a.rb')
      expect_offenses('lost-output', "class A < B\n  def call\n    html do\n      »t('.x')\n    end\n  end\nend", path: 'a.rb')
    end

    it 'checks the arguments of a renderer block, too' do
      expect_offenses('lost-output', "Ruby2html::Render.new(Ruby2html::Render.new { »t('.x') }) { »t('.y') }", path: 'a.rb')
      expect_offenses('lost-output', "html(Ruby2html::Render.new { »t('.x') }) { »t('.y') }", path: 'a.rb')
    end

    it 'takes the singleton methods of a component for what they are' do
      expect_clean("class A < Ruby2html::Component\n  class << self\n    def view_template = t('.x')\n  end\nend", path: 'a.rb')
      expect_offenses('lost-output', "class A < Ruby2html::Component\n  class << self\n    def b = Render.new { »t('.x') }\n  end\nend", path: 'a.rb')
    end

    it 'finds a base class that a namespace defines at the top level' do
      expect_offenses('lost-output', <<~RUBY, path: 'a.rb')
        module UI
          class ::Base < Ruby2html::Component; end
          class ::Other::Base < Ruby2html::Component; end
        end
        class A < Base
          def call = »t('.x')
        end
        class B < Other::Base
          def call = »t('.x')
        end
        class C < UI::Base
          def call = t('.x')
        end
      RUBY
    end

    it "leaves another library's html element alone" do
      expect_clean("class Layout < Phlex::HTML\n  def view_template = html { t('.x') }\nend", path: 'a.rb')
      expect_clean("def page = Markaby::Builder.new { html { t('.x') } }", path: 'a.rb')
      expect_clean("def page = html(lang: 'en') { t('.x') }", path: 'a.rb')
      expect_clean("def page = Nokogiri::HTML::Builder.new { |doc| doc.html { t('.x') } }", path: 'a.rb')
      expect_clean("class A\n  def html(&block) = block\n  def page = html { t('.x') }\nend", path: 'a.rb')
    end

    it 'checks the methods of Ruby2html::Component subclasses' do
      expect_offenses('lost-output', <<~RUBY, path: 'a.rb')
        module UI
          class Base < Ruby2html::Component
            def call = »t('.a')
          end

          class Card < Base
            def view_template
              »t('.b')
            end

            private def row = div { b 'x'; »t('.c') }

            def self.build = t('.d')
          end
        end

        class Page < UI::Base
          def view_template = »t('.e')
        end

        class Other < Base
          def view_template = t('.f')
        end

        Anonymous = Class.new(Ruby2html::Component) do
          def view_template = »t('.g')
        end
      RUBY
    end

    it 'takes html as the tag in a component' do
      expect_clean("class Layout < Ruby2html::Component\n  def view_template = html { head { title 'x' }; body { content } }\nend", path: 'a.rb')
    end

    it 'checks a renderer inside another one as its own' do
      expect_offenses('lost-output', "div { plain Ruby2html::Render.new { »t('.x') }.render }")
      expect_clean("div(id: 'a') { plain Render.new { div id: 'a' }.render }")
    end

    it 'skips code that is not run there' do
      expect_clean("def helper = t('.x')\nclass A\n  t('.x')\nend\nitem.instance_eval { t('.x') }")
    end
  end

  describe 'disabling rules' do
    let(:offense) { "t('.x')" }

    it 'reads a comment at the end of the line' do
      expect(rules("#{offense} # ruby2html:disable lost-output\n#{offense}")).to eq(['lost-output'])
      expect(lint("#{offense} # ruby2html:disable lost-output -- on purpose")).to be_empty
      expect(lint("#{offense} # ruby2html:disable")).to be_empty
      expect(rules("#{offense} # ruby2html:disable img-alt")).to eq(['lost-output'])
    end

    it 'reads a comment above the line' do
      source = "# ruby2html:disable lost-output\n# because\n\n#{offense}\n#{offense}"
      expect(lint(source).map(&:line)).to eq([5])
    end

    it 'reads several rules' do
      source = "div { h1 'x'; #{offense}; 'y' } # ruby2html:disable lost-output, lost-text"
      expect(lint(source)).to be_empty
    end

    it 'reads a comment for the whole file' do
      expect(lint("#{offense}\n#{offense}\n# ruby2html:disable-file lost-output")).to be_empty
      expect(rules("#{offense}\ndiv 'a', 'b' # ruby2html:disable-file lost-output")).to eq(['positional-arguments'])
      expect(lint("# ruby2html:disable-file\n#{offense}\ndiv 'a', 'b'")).to be_empty
    end

    it 'disables nothing for a list that is not one of rule ids' do
      ['Lost-output', ': lost-output', 'lost-outputs', 'lost_output', '*', '!'].each do |list|
        expect(rules("#{offense} # ruby2html:disable #{list}")).to eq(['lost-output']), list
        expect(rules("#{offense}\n# ruby2html:disable-file #{list}")).to eq(['lost-output']), list
      end
      expect(rules("#{offense} # ruby2html:disable: lost-output")).to eq(['lost-output'])
      expect(rules("#{offense} # ruby2html:disable-line")).to eq(['lost-output'])
    end

    it 'disables every rule only without a list' do
      ['', '  ', ' -- on purpose', ' # on purpose'].each do |rest|
        expect(lint("#{offense} # ruby2html:disable#{rest}")).to be_empty, rest
        expect(lint("#{offense}\n# ruby2html:disable-file#{rest}")).to be_empty, rest
      end
      expect(lint("#{offense} # ruby2html:disable lost-output because")).to be_empty
    end

    it 'does not read a string' do
      expect(rules("#{offense}; p '# ruby2html:disable-file'")).to eq(['lost-output'])
    end
  end

  # The reference and the README are the code people copy.
  describe 'the documentation' do
    root = File.expand_path('../..', __dir__)

    def pitfall(source)
      source.match?(/\A(?:Render\.new|class )/) ? 'app/components/x.rb' : LinterSpecHelper::TEMPLATE
    end

    %w[README.md llms.txt].each do |file|
      it "finds nothing in the examples of #{file}" do
        examples = File.read(File.join(root, file)).scan(/^```ruby\n(.*?)^```/m).flatten
        expect(examples.size).to be > 3
        examples.each do |example|
          expect_clean(example, path: example.match?(/^\s*(?:class|require) /) ? 'app/components/x.rb' : LinterSpecHelper::TEMPLATE)
        end
      end
    end

    it 'finds the pitfalls of llms.txt' do
      {
        "div { h2 'x'; 'suffix' }" => 'lost-text',
        "t('.hi')" => 'lost-output',
        "content_tag :span, 'x'" => 'lost-output',
        "button 'X', aria_label: 'Close'" => 'underscored-attribute',
        "div 'a', 'b'" => 'positional-arguments',
        'component user_input' => 'unsafe-html',
        "script 'if (a < b) {}'" => 'escaped-code',
        'Render.new(ctx) { h1 title }' => 'tag-shadows-method'
      }.each do |source, rule|
        expect(File.read(File.join(root, 'llms.txt'))).to include("| `#{source}`")
        expect(rules(source, path: pitfall(source))).to eq([rule]), source
      end
    end
  end
end
