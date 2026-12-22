# frozen_string_literal: true

require 'rails_helper'
require 'minitest'

RSpec.describe Ruby2html::TestHelpers do
  include described_class

  let(:user_name) { 'Ann' }

  let(:nav) do
    Class.new(Ruby2html::Component) do
      def self.name = 'NavComponent'

      def view_template
        nav do
          link_to 'Home', helpers.root_path
          plain helpers.number_to_currency(5)
          content
        end
      end
    end
  end

  it 'renders tags with the helpers of a real view and the methods of the test' do
    html = render_html do
      link_to(root_path) { strong user_name }
      p number_to_currency(5)
    end
    expect(html).to eq('<a href="/"><strong>Ann</strong></a><p>$5.00</p>')
  end

  it 'gives components the view context of ApplicationController' do
    expect(view_context.controller).to be_a(ApplicationController)
    expect(render_component(nav.new)).to eq('<nav><a href="/">Home</a>$5.00</nav>')
    expect(render_component(nav.new) { link_to 'More', '/more' }).to eq('<nav><a href="/">Home</a>$5.00<a href="/more">More</a></nav>')
  end

  it "does not hand the test's methods to a component" do
    leaky = Class.new(Ruby2html::Component) { def view_template = p(helpers.user_name) }
    expect { render_component(leaky.new) { em 'x' } }.to raise_error(NoMethodError)
    expect { render_html { render leaky.new } }.to raise_error(NoMethodError)
  end

  it 'keeps one view context per test, so helpers can be stubbed and the request prepared' do
    view_context.request.path = '/here'
    view_context.define_singleton_method(:current_user) { 'Bob' }
    probe = Class.new(Ruby2html::Component) { def view_template = p("#{helpers.current_user} #{helpers.request.path}") }
    expect(render_component(probe.new)).to eq('<p>Bob /here</p>')
  end

  it 'reads the instance variables of the test and of the view' do
    @role = 'admin'
    view_context.assign('title' => 'T')
    expect(render_html { p "#{@role} #{@title}" }).to eq('<p>admin T</p>')
  end

  it 'has a session, flash and params to read' do
    view_context.session[:id] = 1
    view_context.params[:q] = 'x'
    html = render_html { p "#{session[:id]} #{flash[:notice].inspect} #{params[:q]}" }
    expect(html).to eq('<p>1 nil x</p>')
  end

  it 'renders forms, partials and ViewComponents' do
    html = render_html do
      form_with(url: '/search') { |f| f.text_field :q }
      render ThirdComponent.new
    end
    expect(html).to include('action="/search"', 'name="q"', '<h1>Third component</h1>')
    expect(render_component(ThirdComponent.new)).to start_with('<h1>Third component</h1>')
  end

  it 'renders tags inside any helper that takes a block, as a template does' do
    html = render_html do
      plain content_tag(:section) { em user_name }
      cache('key') { b 'cached' }
      plain capture { i 'captured' }
    end
    expect(html).to eq('<section><em>Ann</em></section><b>cached</b><i>captured</i>')
    expect(render_component(nav.new) { plain content_tag(:section) { em 'x' } }).to include('$5.00<section><em>x</em></section></nav>')
  end

  it "renders in a view test's own view, with the helpers of that test" do
    require 'action_view/test_case'
    test_case = Class.new(ActionView::TestCase) do
      def self.name = 'BoxHelperTest'
      helper Module.new { def box(&block) = content_tag(:section, &block) }
      include Ruby2html::TestHelpers
      def test_box = assert_equal('<section><b>x</b></section>', render_html { plain box { b 'x' } })
      def test_view = assert_same(view, view_context)
    end
    results = %i[test_box test_view].map { |name| Minitest::Test.instance_method(:run).bind_call(test_case.new(name)) }
    expect(results.flat_map(&:failures).map(&:message)).to eq([])
  ensure
    Minitest::Runnable.runnables.delete(test_case)
  end

  it 'parses the last render for Capybara and Nokogiri' do
    render_html { h1 'Old' }
    render_component(nav.new)
    expect(page).to have_link('Home', href: '/')
    expect(page).to have_no_css('h1')
    expect(rendered).to be_a(Nokogiri::XML::DocumentFragment)
    expect(rendered.at_css('nav a')['href']).to eq('/')
  end

  it "leaves the page and rendered of the test's own framework alone until it renders something" do
    framework = Module.new do
      def page = 'session'
      def rendered = 'view'
    end
    test = Class.new { [framework, Ruby2html::TestHelpers].each { |helpers| include helpers } }.new
    expect([test.page, test.rendered]).to eq(%w[session view])
    test.render_html { h1 'x' }
    expect(test.page).to have_css('h1', text: 'x')
    expect(test.rendered.to_html).to eq('<h1>x</h1>')
  end

  it 'works in Minitest' do
    component = nav
    test_case = Class.new(Minitest::Test) do
      def self.name = 'NavComponentTest'
      include Ruby2html::TestHelpers

      define_method(:test_render) do
        @label = 'Label'
        assert_includes render_component(component.new) { em @label }, '<em>Label</em>'
        page.assert_selector :link, 'Home'
        assert_equal 1, rendered.css('nav').size
      end
    end
    result = Minitest::Test.instance_method(:run).bind_call(test_case.new(:test_render))
    expect(result.failures.map(&:message)).to eq([])
    expect(result.assertions).to be >= 2
  ensure
    Minitest::Runnable.runnables.delete(test_case)
  end
end
