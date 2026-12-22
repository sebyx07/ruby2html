# frozen_string_literal: true

require 'open3'
require 'rails_helper'
require_relative 'support/template_rendering'

RSpec.describe 'Ruby2html.register_output_helper' do
  include TemplateRendering

  let(:helper) do
    Module.new do
      def r2h_spec_frame(id, title: nil, &block) = content_tag('turbo-frame', id: id, title: title, &block)
      def r2h_spec_text = '<unsafe>'
    end
  end

  # Registration is for good (it defines methods); other specs must not see these names.
  around do |example|
    registry = Ruby2html::RailsComponents::OutputHelpers
    names = registry.instance_variable_get(:@names)
    example.run
  ensure
    (registry.instance_variable_get(:@names) - names).each do |name|
      [Ruby2html::RailsComponents::TemplateHelpers, Ruby2html::Component, Ruby2html::Render].each { |klass| klass.send(:remove_method, name) }
    end
    registry.instance_variable_set(:@names, names)
  end

  before { Ruby2html.register_output_helper(:r2h_spec_frame, 'r2h_spec_text') }

  def render_with_helper(source, template: 'spec/show')
    controller = template_controller('spec/show.html.rb' => source)
    controller.helper(helper)
    controller.render(template:)
  end

  it 'makes a helper write its markup in a template, block included' do
    html = render_with_helper("div { b 'a'; r2h_spec_frame(1, title: '<') { i 'x' }; b 'z' }")
    expect(html).to eq('<div><b>a</b><turbo-frame id="1" title="&lt;"><i>x</i></turbo-frame><b>z</b></div>')
  end

  it 'escapes a result that is not html_safe' do
    expect(render_with_helper('r2h_spec_text')).to eq('&lt;unsafe&gt;')
  end

  it 'works in the closure fallback, in components and in html blocks' do
    allow(Ruby2html::RailsComponents::TemplateCompiler).to receive(:compile).and_return(nil)
    expect(render_with_helper("div { r2h_spec_frame(1) { i 'x' } }")).to eq('<div><turbo-frame id="1"><i>x</i></turbo-frame></div>')

    stub_const('FrameComponent', Class.new(Ruby2html::Component) { def view_template = div { r2h_spec_frame(1) { i 'x' } } })
    expect(render_with_helper('render FrameComponent.new')).to eq('<div><turbo-frame id="1"><i>x</i></turbo-frame></div>')

    helpers = helper
    stub_const('FrameViewComponent', Class.new(ApplicationComponent) do
      include helpers
      def call = html { div { r2h_spec_frame(1) { i 'x' } } }
    end)
    expect(render_with_helper('render FrameViewComponent.new')).to eq('<div><turbo-frame id="1"><i>x</i></turbo-frame></div>')
  end

  it 'accepts a name twice, and the helpers that write themselves already' do
    expect { Ruby2html.register_output_helper(:r2h_spec_frame, :r2h_spec_frame, :link_to) }.not_to raise_error
    expect(render_source("link_to('/') { b 'x' }")).to eq('<a href="/"><b>x</b></a>')
  end

  it 'refuses tags, methods of the renderer and names no helper can have, registering nothing' do
    [:div, 'turbo_frame', :svg, :plain, :render, :capture, :helpers, :content, :concat, :format, :class, 'a-b', 'Upper', 'x y', 'ask?', '', nil, 1].each do |name|
      expect { Ruby2html.register_output_helper(:r2h_spec_never, name) }.to raise_error(ArgumentError, /#{Regexp.escape(name.inspect)}/)
    end
    expect(Ruby2html::RailsComponents::TemplateHelpers.method_defined?(:r2h_spec_never)).to be(false)
  end

  # An initializer may run before ActionView or any lazy class is loaded, or after.
  it 'works in a fresh process, before and after the lazy classes load' do
    script = <<~RUBY
      require 'uri' # Rails 7.2 uses it without requiring it
      require 'action_view'
      require 'ruby2html'
      Ruby2html.register_output_helper(:early)
      Ruby2html::RailsComponents::TemplateCompiler.compile("p 'x'")
      Ruby2html::Component
      Ruby2html.register_output_helper(:late)
      module Helper
        def early = tag.i('early')
        def late(&block) = tag.b(&block)
      end
      ActionView::Base.include(Helper)
      view = ActionView::Base.with_empty_template_cache.empty
      print view.render(inline: "early\\nlate { u 'x' }", type: :rb)
    RUBY
    out, err, status = Open3.capture3(RbConfig.ruby, '-I', File.expand_path('../../../lib/gem', __dir__), '-e', script)

    expect(status).to be_success, err
    expect(out).to eq('<i>early</i><b><u>x</u></b>')
  end
end
