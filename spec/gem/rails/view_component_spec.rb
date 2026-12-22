# frozen_string_literal: true

require 'rails_helper'

# Ruby2html::ComponentHelper inside ViewComponent (3.x and 4.x).
RSpec.describe 'ViewComponent integration' do
  let(:view) { ApplicationController.new.tap { |c| c.request = ActionDispatch::TestRequest.create }.view_context }

  before do
    stub_const('PanelComponent', Class.new(ApplicationComponent) do
      renders_one :heading # not `header`: tag names win inside html blocks
      renders_many :items

      def call
        html do
          section class: 'panel' do
            div(class: 'header') { plain heading } if heading?
            ul { items.each { |item| li { plain item } } }
            div(class: 'body') { plain content }
            a 'Home', href: helpers.root_path
          end
        end
      end
    end)
  end

  it 'renders slots, content and helpers from an html block' do
    html = view.render(PanelComponent.new) do |panel|
      panel.with_heading { '<b>Head</b>'.html_safe }
      panel.with_item { 'one' }
      panel.with_item { '<two>' }
      'body text'
    end
    expect(html).to eq(
      '<section class="panel"><div class="header"><b>Head</b></div>' \
      '<ul><li>one</li><li>&lt;two&gt;</li></ul><div class="body">body text</div><a href="/">Home</a></section>'
    )
  end

  it 'renders a sidecar .html.rb template with component ivars and methods' do
    expect(view.render(FirstComponent.new)).to include('<div>Item value: Hello, World!</div><div class="another">')
  end

  it 'nests ViewComponents inside an html block' do
    stub_const('OuterComponent', Class.new(ApplicationComponent) do
      def call
        html { div { render ThirdComponent.new } }
      end
    end)
    expect(view.render(OuterComponent.new)).to eq('<div><h1>Third component</h1><div>Item value: Hello, World!</div></div>')
  end

  # ViewComponent 3 gives every component a buffer of its own, 4 none.
  { 'ActionView::Context' => -> { include ActionView::Context }, 'an accessor' => -> { attr_accessor :output_buffer } }.each do |name, setup|
    it "keeps tags in a helper's block for a component that brings its own output buffer (#{name})" do
      stub_const('OwnBufferComponent', Class.new(ViewComponent::Base) do
        class_exec(&setup)
        include Ruby2html::ComponentHelper
        def call = html { div { plain content_tag(:i) { b 'x' }; plain content } }
      end)
      expect(view.render(inline: '<%= render(OwnBufferComponent.new) { "c" } %>|<%= content_tag(:u) do %>e<% end %>')).to eq('<div><i><b>x</b></i>c</div>|<u>e</u>')
    end
  end

  it 'gives a Ruby2html::Component the view as its helpers in a view that threads share, too' do
    stub_const('LeafComponent', Class.new(Ruby2html::Component) { def view_template = b(helpers.app_helper) })
    stub_const('OuterComponent', Class.new(ViewComponent::Base) { def call = LeafComponent.new.render_in(self) })
    shared = Class.new(ApplicationController) { helper { def app_helper = 'app' } }.helpers
    expect(OuterComponent.new.render_in(shared)).to eq('<b>app</b>')
  end

  # A ViewComponent has Rails' helpers, but not those of the app.
  it 'gives a Ruby2html::Component inside one the view as its helpers, with or without a block' do
    view.define_singleton_method(:app_helper) { 'app' }
    stub_const('LeafComponent', Class.new(Ruby2html::Component) do
      def view_template = b { plain helpers.app_helper; content }
    end)
    stub_const('InnerComponent', Class.new(Ruby2html::Component) do
      def view_template = div { plain helpers.app_helper; plain helpers.content_tag(:p) { render(LeafComponent.new) { content } }; form_with(url: '/') { |f| f.label :q } }
    end)
    body = "render InnerComponent.new\nrender(InnerComponent.new) { i 'x' }"
    stub_const('HtmlOuterComponent', Class.new(ApplicationComponent) { class_eval("def call = html { #{body} }", __FILE__, __LINE__) })
    stub_const('SidecarOuterComponent', Class.new(ApplicationComponent) { rb_template body })
    stub_const('DirectOuterComponent', Class.new(ViewComponent::Base) do
      def call = InnerComponent.new.render_in(self) + InnerComponent.new.render_in(self) { '<i>x</i>'.html_safe }
    end)
    form = '<form action="/" accept-charset="UTF-8" method="post"><label for="q">Q</label></form>'
    expected = ['', '<i>x</i>'].map { |content| "<div>app<p><b>app#{content}</b></p>#{form}</div>" }.join
    [HtmlOuterComponent, SidecarOuterComponent, DirectOuterComponent].each { |outer| expect(view.render(outer.new)).to eq(expected), outer.name }
  end
end
