# frozen_string_literal: true

require 'rails_helper'
require_relative 'support/template_rendering'

# Fragment caching around ruby2html tags: a hit renders what the miss did, and
# keys, options and nesting behave as in an ERB template doing the same.
RSpec.describe 'Fragment caching' do
  include TemplateRendering

  let(:store) { ActiveSupport::Cache::MemoryStore.new }
  let(:caching) { true }
  let(:keys) { [] } # of the fragments written

  around do |example|
    record = ->(*, payload) { keys << payload[:key] }
    ActiveSupport::Notifications.subscribed(record, 'cache_write.active_support') { example.run }
  end

  # One controller class per spec, so every render shares the store and the templates.
  def cached_controller(templates)
    template_controller(templates).tap do |controller|
      controller.cache_store = store
      controller.perform_caching = caching
    end
  end

  def render_twice(templates, **options)
    controller = cached_controller(templates)
    Array.new(2) { controller.render(template: 'spec/show', layout: false, **options) }
  end

  {
    'cache' => ["div { p 'a'; cache('k') { p 'x'; link_to('/') { b 'y' } }; p 'z' }",
                "<div><p>a</p><% cache('k') do %><p>x</p><%= link_to('/') do %><b>y</b><% end %><% end %><p>z</p></div>"],
    'cache_if' => ["div { cache_if(true, 'k') { p 'x' }; cache_if(false, 'l') { p 'y' } }",
                   "<div><% cache_if(true, 'k') do %><p>x</p><% end %><% cache_if(false, 'l') do %><p>y</p><% end %></div>"],
    'cache_unless' => ["div { cache_unless(true, 'k') { p 'x' }; cache_unless(false, 'l') { p 'y' } }",
                       "<div><% cache_unless(true, 'k') do %><p>x</p><% end %><% cache_unless(false, 'l') do %><p>y</p><% end %></div>"],
    'nested caches' => ["cache('o') { p 'a'; cache('i') { p 'x' }; p 'z' }",
                        "<% cache('o') do %><p>a</p><% cache('i') do %><p>x</p><% end %><p>z</p><% end %>"],
    'a cache inside a helper block' => ["plain content_tag(:i) { cache('k') { b 'x' }; b 'y' }",
                                        "<%= content_tag(:i) do %><% cache('k') do %><b>x</b><% end %><b>y</b><% end %>"]
  }.each do |name, (ruby, erb)|
    it "renders #{name} on a hit as on a miss, and as ERB does" do
      miss, hit = render_twice({ 'spec/show.html.rb' => ruby })
      written = keys.slice!(0..)
      store.clear # digests are memoized by template name, so ERB would read these fragments
      expect([miss, hit]).to eq(render_twice({ 'spec/show.html.erb' => erb }))
      expect(hit).to eq(miss)
      expect(written.map { |key| key[%r{[^/]+\z}] }).to eq(keys.map { |key| key[%r{[^/]+\z}] })
      expect(written).not_to be_empty
    end
  end

  it 'reads the stored fragment on a hit instead of running the block' do
    miss, hit = render_twice({ 'spec/show.html.rb' => "cache('k') { p @runs.push(1).size }\np @runs.size" }, assigns: { runs: [] })
    expect(miss).to eq('<p>1</p><p>1</p>')
    expect(hit).to eq('<p>1</p><p>1</p>')
    expect(keys.map { |key| store.read(key) }).to eq(['<p>1</p>'])
  end

  it 'puts the template digest in the key unless told not to' do
    render_twice({ 'spec/show.html.rb' => "cache('k') { p 'x' }\ncache('l', skip_digest: true) { p 'y' }" })
    expect(keys).to contain_exactly(match(%r{spec/show:\h+/k\z}), match(%r{\Aviews/l\z}))
  end

  it 'passes store options on' do
    allow(store).to receive(:write).and_call_original
    render_twice({ 'spec/show.html.rb' => "cache('k', expires_in: 5.minutes) { p 'x' }" })
    expect(store).to have_received(:write).with(anything, '<p>x</p>', hash_including(expires_in: 5.minutes))
  end

  it 'answers caching? and raises from uncacheable! inside a cache block only' do
    miss, = render_twice({ 'spec/show.html.rb' => "p caching?.to_s\ncache('k') { p caching?.to_s }\nuncacheable!" })
    expect(miss).to eq('<p>false</p><p>true</p>')
    expect { render_twice({ 'spec/show.html.rb' => "cache('m') { uncacheable! }" }) }
      .to raise_error(ActionView::Template::Error, /can't be fragment cached/)
  end

  it 'stores nothing when the block raises' do
    source = "begin\n  cache('k') { p 'lost'; raise 'boom' }\nrescue RuntimeError\n  p 'rescued'\nend"
    expect(render_twice({ 'spec/show.html.rb' => source })).to eq(['<p>rescued</p>', '<p>rescued</p>'])
    expect(keys).to be_empty
  end

  it 'caches an ERB partial and a component inside the block' do
    stub_const('BadgeComponent', Class.new(Ruby2html::Component) { def view_template = i('c') })
    results = render_twice({ 'spec/show.html.rb' => "cache('k') { render 'spec/part'; render BadgeComponent.new }", 'spec/_part.html.erb' => 'erb' })
    expect(results).to eq(['erb<i>c</i>', 'erb<i>c</i>'])
  end

  it 'works in a Ruby2html::Component, by method and through helpers' do
    stub_const('CachedComponent', Class.new(Ruby2html::Component) do
      def view_template
        div do
          cache('a') { p 'x' }
          cache_if(true, 'b') { p 'y' }
          cache_unless(true, 'c') { p 'z' }
          helpers.cache('d') { link_to('/') { b 'h' } }
        end
      end
    end)
    expected = '<div><p>x</p><p>y</p><p>z</p><a href="/"><b>h</b></a></div>'
    expect(render_twice({ 'spec/show.html.erb' => '<%= render CachedComponent.new %>' })).to eq([expected, expected])
    expect(render_twice({ 'spec/show.html.rb' => 'render CachedComponent.new' })).to eq([expected, expected])
    expect(keys).to include(match(/a\z/), match(/b\z/), match(/d\z/))
    expect(keys).not_to include(match(/c\z/))
  end

  it 'works in a ViewComponent html block' do
    stub_const('CachedViewComponent', Class.new(ApplicationComponent) do
      def call = html { div { cache('a') { p 'x' }; helpers.cache('b') { p 'y' } } }
    end)
    expect(render_twice({ 'spec/show.html.erb' => '<%= render CachedViewComponent.new %>' })).to eq(['<div><p>x</p><p>y</p></div>'] * 2)
  end

  context 'with perform_caching off' do
    let(:caching) { false }

    it 'renders the block and stores nothing' do
      expect(render_twice({ 'spec/show.html.rb' => "div { cache('k') { p 'x' } }" })).to eq(['<div><p>x</p></div>'] * 2)
      expect(keys).to be_empty
    end
  end
end
