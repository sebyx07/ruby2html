# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Ruby2html::HtmlBeautifierMiddleware do
  let(:html) { '<div><p>hi</p></div>' }
  let(:beautified) { HtmlBeautifier.beautify(html) }

  def call(status: 200, headers: { 'content-type' => 'text/html; charset=utf-8' }, body: [html], env: {})
    described_class.new(->(_env) { [status, headers, body] }).call(env)
  end

  it 'beautifies text/html responses and updates content-length' do
    status, headers, body = call(headers: { 'content-type' => 'text/html', 'content-length' => html.bytesize.to_s })
    expect(status).to eq(200)
    expect(body).to eq([beautified])
    expect(headers['content-length']).to eq(beautified.bytesize.to_s)
  end

  it 'beautifies the whole document, not each chunk' do
    _, _, body = call(body: ['<div><p>h', 'i</p></div>'])
    expect(body).to eq([beautified])
  end

  it 'works with Rack::Headers and legacy mixed-case hashes without duplicating keys' do
    rack_headers = Rack::Headers.new.merge!('Content-Type' => 'text/html')
    expect(call(headers: rack_headers)[2]).to eq([beautified])

    _, headers, = call(headers: { 'Content-Type' => 'text/html', 'Content-Length' => '1' })
    expect(headers).to eq('Content-Type' => 'text/html', 'Content-Length' => beautified.bytesize.to_s)
  end

  it 'closes the original body' do
    body = [html]
    body.define_singleton_method(:close) { @closed = true }
    call(body:)
    expect(body.instance_variable_get(:@closed)).to be(true)
  end

  it 'leaves non-HTML, compressed, streamed, bodiless and non-buffered responses untouched' do
    streaming = Object.new.tap { |b| b.define_singleton_method(:each) { |&blk| blk.call(html) } }
    cases = [
      { headers: { 'content-type' => 'application/json' } },
      { headers: { 'content-type' => 'text/html', 'content-encoding' => 'gzip' } },
      { headers: { 'content-type' => 'text/html', 'transfer-encoding' => 'chunked' } },
      { status: 204 },
      { status: 206 },
      { status: 304 },
      { body: streaming }
    ]
    cases.each do |options|
      body = options.fetch(:body) { [html] }
      expect(call(**options, body:)[2]).to be(body)
    end
  end

  it 'indents around pre, textarea, script and style but never changes what is inside them' do
    {
      'pre' => "\n a\n   b <b>x</b>\n\n\n c\n",
      'textarea' => "\n\n  line 1\n\n     line 2  \n",
      'script' => "\n  const text = `one\n    two`;\n\n\n  if (a < b && c > d) run('</p>');  \n",
      'style' => "\n  a::before { content: 'x\\\n    y' }\n"
    }.each do |tag, content|
      element = "<#{tag} class=\"x\">#{content}</#{tag}>"
      _, _, body = call(body: ["<div><p>hi</p>#{element}</div>"])
      expect(body.first).to include(element).and start_with("<div>\n  <p>hi</p>\n")
    end
  end

  it 'puts every script body back in its own element' do
    scripts = ['<script>a</script>', '<SCRIPT type="module">\\0 \\1</SCRIPT>', '<script src="x"></script>', "<style>\nb</style>"]
    page = "<div><!-- <script>commented\n out</script> -->#{scripts.join('<p>x</p>')}</div>"
    _, _, body = call(body: [page])
    expect(body.first.delete(" \n")).to eq(page.delete(" \n"))
    expect(body.first).to include(*scripts)
  end

  it 'keeps bytes that are not valid in the body encoding, and the encoding itself' do
    ["<div><p>\xff\u00e9</p></div>", '<div><p>é</p></div>'.b, '<div><p>é</p></div>'.encode('ISO-8859-1'),
     (+'<div><p>é</p></div>').force_encoding('US-ASCII')].each do |page|
      _, headers, body = call(body: [page])
      expect(body.first.b).to eq(page.b.sub('<p>', "\n  <p>").sub('</div>', "\n</div>"))
      expect(body.first.encoding).to eq(page.encoding)
      expect(headers['content-length']).to eq(body.first.bytesize.to_s)
    end
  end

  it 'joins chunks of different encodings' do
    _, _, body = call(body: ['<div><p>é', "\xC3\xA9</p></div>".b])
    expect(body).to eq(["<div>\n  <p>éé</p>\n</div>"])
  end

  it 'serves HTML the beautifier cannot parse unchanged and says so in rack.errors' do
    errors = StringIO.new
    headers = { 'content-type' => 'text/html', 'content-length' => '9' }
    expect(call(headers:, body: ['<p>1 ', '<'], env: { 'rack.errors' => errors })).to eq([200, headers, ['<p>1 ', '<']])
    expect(headers['content-length']).to eq('9')
    expect(errors.string).to match(/HtmlBeautifierMiddleware: response left as is \(Unmatched sequence/)
    expect(call(body: ['a <'])[2]).to eq(['a <'])
  end

  it 'does not modify frozen headers' do
    headers = { 'content-type' => 'text/html', 'content-length' => '1' }.freeze
    _, new_headers, body = call(headers:)
    expect(body).to eq([beautified])
    expect(new_headers).to eq('content-type' => 'text/html', 'content-length' => beautified.bytesize.to_s)
    expect(headers['content-length']).to eq('1')
  end

  it 'keeps the ETag: equal original bytes give equal beautified bytes' do
    _, headers, = call(headers: { 'content-type' => 'text/html', 'etag' => '"strong"' })
    expect(headers['etag']).to eq('"strong"')
  end

  describe 'HEAD requests' do
    let(:env) { { 'REQUEST_METHOD' => 'HEAD' } }

    it 'reports the length the GET would have when the app sends the body' do
      _, headers, = call(env:)
      expect(headers['content-length']).to eq(beautified.bytesize.to_s)
    end

    it 'drops a content-length that describes the original body when there is no body to measure' do
      status, headers, body = call(headers: { 'content-type' => 'text/html', 'Content-Length' => '21' }, body: [], env:)
      expect([status, headers, body]).to eq([200, { 'content-type' => 'text/html' }, []])
    end
  end

  it 'leaves an empty body alone' do
    headers = { 'content-type' => 'text/html' }
    expect(call(headers:, body: [])).to eq([200, { 'content-type' => 'text/html' }, []])
  end

  it 'follows the Rack specification between two Rack::Lint' do
    app = lambda do |env|
      [200, { 'content-type' => 'text/html', 'content-length' => html.bytesize.to_s }, env['REQUEST_METHOD'] == 'HEAD' ? [] : [html]]
    end
    request = Rack::MockRequest.new(Rack::Lint.new(described_class.new(Rack::Lint.new(app))))
    expect(request.get('/').body).to eq(beautified)
    expect(request.head('/').headers).to eq('content-type' => 'text/html')
  end

  it 'explains how to fix a missing htmlbeautifier gem' do
    allow(described_class).to receive(:require).with('htmlbeautifier').and_raise(LoadError, 'cannot load such file')
    expect { described_class.new(->(_env) { }) }.to raise_error(LoadError, /Add `gem 'htmlbeautifier'` to your Gemfile/)
  end
end
