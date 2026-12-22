# frozen_string_literal: true

require 'json'
require 'nokogiri'
require 'open3'
require 'rbconfig'
require 'tmpdir'

# The playground (site/), as bin/build-site writes it: what the page may load
# and do, and the script for ruby.wasm run by this Ruby instead. No Node and no
# network; site/smoke.mjs runs the same build in ruby.wasm itself.
RSpec.describe 'playground site' do
  root = File.expand_path('../..', __dir__)

  before(:all) do
    @site = Dir.mktmpdir('ruby2html-site')
    # Without the bundle, as .github/workflows/pages.yml builds it.
    output, status = Bundler.with_unbundled_env { Open3.capture2e(RbConfig.ruby, File.join(root, 'bin/build-site'), @site) }
    raise output unless status.success? && output == "built #{@site}\n"

    @page = Nokogiri::HTML5(read('index.html'))
    @config = JSON.parse(@page.at('main')['data-config'])
  end

  after(:all) { FileUtils.remove_entry(@site) }

  def read(path)
    File.read(File.join(@site, path), encoding: 'UTF-8')
  end

  # Answers of Playground.call for [op, source] pairs, from the script the
  # worker evaluates, in a process of its own.
  def ask(*requests)
    script = <<~RUBY
      eval(File.read(ARGV.fetch(0)))
      abort 'not the pure-Ruby renderer' if Ruby2html.native?
      answers = JSON.parse($stdin.read).map { |op, source| JSON.parse(Playground.call(JSON.generate(op:, source:))) }
      puts JSON.generate(answers)
    RUBY
    Dir.mktmpdir do |dir|
      bundle = File.join(@site, @config['bundle'][/\A[^?]+/])
      output, errors, status = Bundler.with_unbundled_env do
        Open3.capture3(RbConfig.ruby, '-e', script, bundle, stdin_data: JSON.generate(requests), chdir: dir)
      end
      expect([status.success?, errors]).to eq([true, ''])
      JSON.parse(output)
    end
  end

  def policy
    meta = @page.at('meta[http-equiv="Content-Security-Policy"]')
    meta['content'].split('; ').to_h { |directive| directive.split(' ', 2) }
  end

  describe 'the page' do
    it 'has a Content-Security-Policy before anything it governs' do
      expect(@page.at('head').element_children.first(2).last['http-equiv']).to eq('Content-Security-Policy')
    end

    it 'allows its own scripts and WebAssembly, and nothing inline or evaluated' do
      expect(policy).to include('default-src' => "'none'", 'script-src' => "'self' 'wasm-unsafe-eval'", 'worker-src' => 'blob:',
                                'base-uri' => "'none'", 'form-action' => "'none'", 'require-trusted-types-for' => "'script'")
      expect(@page.css('script').map { |script| [script['src'], script.text] }).to match([[%r{\Aassets/app\.js\?v=\h+\z}, '']])
      expect(@page.css('*').flat_map(&:keys).grep(/\Aon/)).to be_empty
    end

    it 'connects to one exact version of ruby.wasm, with checksums' do
      base = policy['connect-src'].delete_prefix("'self' ")

      expect(base).to match(%r{\Ahttps://cdn\.jsdelivr\.net/npm/@ruby/[\d.]+-wasm-wasi@\d+\.\d+\.\d+/dist/\z})
      expect(@config.values_at('runtime', 'wasm')).to all(include('url' => start_with(base), 'integrity' => match(%r{\Asha384-[\w+/]{64}\z})))
    end

    it 'loads everything else from its own directory' do
      urls = @page.css('link[href], script[src], img[src]').map { |node| node['href'] || node['src'] } + @config.values_at('worker', 'bundle')

      expect(urls.map { |url| File.join(@site, url[/\A[^?]+/]) }).to all(satisfy { |path| File.file?(path) })
      expect(read('assets/app.js')).to match(%r{from './engine\.js\?v=\h+'})
    end

    it 'shows the HTML of user code in a frame without any permission' do
      expect(@page.css('iframe').map { |frame| frame['sandbox'] }).to eq([''])
    end

    it 'writes no HTML and stores nothing' do
      scripts = Dir.glob('assets/*.js', base: @site).map { |path| read(path).gsub(%r{^\s*//.*$}, '') }

      expect(scripts.join).not_to match(/innerHTML|outerHTML|insertAdjacentHTML|document\.write|(?<![.\w])eval\(|\bFunction\(|cookie|localStorage|sessionStorage|allow-/)
    end

    it 'has the first example and its output without JavaScript' do
      expect(@page.at('#write-source').text).to eq(@config['examples']['write'].values.first)
      expect(@page.at('#write-output').text).to start_with('<h1>Hello from Ruby</h1>')
      expect(@page.at('#preview')['srcdoc']).to include('<h1>Hello from Ruby</h1>')
    end

    it 'has nothing to open in Write before a conversion' do
      expect(@page.at('#convert-open')).to have_attribute('disabled')
      expect(%w[#write-bar #convert-bar].map { |id| @page.at(id) }).to all(have_attribute('hidden'))
    end

    it 'names every control' do
      controls = @page.css('button, textarea, select, input, iframe, [role=tabpanel], [role=region]')
      nameless = controls.reject do |control|
        ids = control['aria-labelledby'].to_s.split
        [control.text, control['title'], control['aria-label'], *ids.map { |id| @page.at("##{id}")&.text },
         @page.at("label[for='#{control['id']}']")&.text, control.ancestors('label').text].any? { |name| name.to_s.strip != '' }
      end

      expect(nameless.map(&:to_html)).to be_empty
    end
  end

  describe 'the Ruby in it' do
    it 'renders every example, with nothing for the linter to find' do
      examples = @config['examples']['write'].values
      answers = ask(*examples.flat_map { |source| [['render', source], ['lint', source]] })

      expect(examples.size).to be >= 6
      expect(answers.each_slice(2).map(&:first)).to all(include('html' => start_with('<'), 'pretty' => start_with('<'), 'printed' => ''))
      expect(answers.each_slice(2).map(&:last)).to all(eq('findings' => []))
    end

    it 'converts every example to code that parses' do
      answers = ask(*@config['examples']['convert'].values.map { |source| ['convert', source] })

      expect(answers).to all(include('code', 'warnings' => []))
      expect { answers.each { |answer| RubyVM::InstructionSequence.compile(answer['code']) } }.not_to raise_error
    end

    it 'answers mistakes with a line instead of an exception' do
      syntax, name, exited, conversion, finding = ask(
        ['render', "div do\n  h1 'x'"], ['render', "puts 'seen'\nh1 user.name"], ['render', 'exit'],
        ['convert', "<p>a</p>\n<h1>b"], ['lint', "h1 'a'\np 'b', 'c'"]
      )

      expect(syntax['error']).to include('type' => 'SyntaxError', 'line' => 2)
      expect(name).to include('printed' => "seen\n", 'error' => include('message' => "undefined local variable or method 'user'", 'line' => 2))
      expect(exited['error']).to include('type' => 'SystemExit')
      expect(conversion['error']).to include('line' => 2)
      expect(finding['findings']).to match([include('line' => 2, 'rule' => 'positional-arguments', 'severity' => 'error')])
    end

    it 'forgets the classes of the last run' do
      answers = ask(['render', "class Card < Ruby2html::Component\n  def view_template = p('1')\nend\nrender Card.new"],
                    ['render', "class Card < Struct.new(:name)\nend\np Card.new('2').name"], ['render', 'p Card.name'])

      expect(answers.map { |answer| answer['html'] || answer['error']['type'] }).to eq(['<p>1</p>', '<p>2</p>', 'NameError'])
    end

    it 'ends a render that fills the page, and shows its beginning' do
      long, endless = ask(['render', "p 'x' * 1_000_000"], ['render', "begin\n  loop { p 'x' }\nrescue Exception\n  h1 'caught'\nend"])

      expect(long).to include('bytes' => 300_000, 'truncated' => true, 'html' => start_with('<p>xxx'))
      expect(endless).to include('bytes' => 300_000, 'truncated' => true, 'html' => start_with('<p>x</p><p>x</p>'))
    end

    it 'keeps the beginning of what the code prints and of an error message' do
      printed, error = ask(['render', "3.times { puts 'x' * 1_000_000 }\nh1 'done'"], ['render', "raise 'x' * 1_000_000"])

      expect(printed).to include('html' => '<h1>done</h1>', 'printed' => 'x' * 10_000)
      expect(error['error']).to include('type' => 'RuntimeError', 'message' => 'x' * 10_000)
    end

    it 'names the classes of the code as the code does' do
      answers = ask(['render', "class Oops < StandardError; end\nraise Oops, 'mine'"], ['render', "class Card; end\nCard.new.title"])

      expect(answers.map { |answer| answer['error'].values_at('type', 'message') })
        .to eq([['Oops', 'mine'], ['NoMethodError', "undefined method 'title' for an instance of Card"]])
    end

    it 'stops indenting deeply nested HTML, which would need gigabytes of spaces' do
      answer, = ask(['render', "component '<div>' * 25_000 + '</div>' * 25_000"])

      expect(answer).to include('bytes' => 275_000, 'truncated' => false)
      expect(answer['pretty'].size).to be < 5_000_000
    end

    it 'indents HTML for reading, and leaves preformatted text alone' do
      answer, = ask(['render', "doctype\nul { li { plain 'a '; b 'c' }; li { p 'd'; p 'e' } }\npre \"  f\\n g\"\ncomponent '</p> <i>x'"])

      expect(answer['pretty']).to eq(<<~HTML.chomp)
        <!DOCTYPE html>
        <ul>
          <li>a <b>c</b></li>
          <li>
            <p>d</p>
            <p>e</p>
          </li>
        </ul>
        <pre>  f
         g</pre>
        </p> <i>x
      HTML
    end

    it 'keeps the doctype of a page first in the preview, and turns links off' do
      fragment, page = ask(['render', "h1 'x'"], ['render', "doctype\nhtml { body 'x' }"]).map { |answer| answer['preview'] }

      expect(fragment).to match(%r{\A<!DOCTYPE html><base target="_blank"><style>.*</style><h1>x</h1>\z})
      expect(page).to eq('<!DOCTYPE html><base target="_blank"><html><body>x</body></html>')
    end
  end
end
