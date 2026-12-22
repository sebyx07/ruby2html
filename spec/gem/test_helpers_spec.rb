# frozen_string_literal: true

require_relative 'render_spec_helper'

# Without a view context, as in a project without Rails. In a Rails app: rails/test_helpers_spec.rb.
RSpec.describe Ruby2html::TestHelpers do
  include described_class

  def view_context = nil

  let(:card) do
    Class.new(Ruby2html::Component) do
      def self.name = 'CardComponent'
      def initialize(title:) = @title = title

      def view_template
        article do
          h2 @title
          content
        end
      end
    end
  end

  describe '#render_html' do
    it 'returns the HTML of a block of tags, escaped' do
      html = render_html { div('<x>', class: 'card') }
      expect(html).to be_a(String)
      expect(html).to eq('<div class="card">&lt;x&gt;</div>')
    end

    let(:user_name) { 'Ann' }

    it "reaches the test's locals, let definitions, methods and instance variables" do
      @role = 'admin'
      @root_category = 'Books' # not the renderer's @root
      total = 3
      expect(render_html { p user_name; p @role; p @root_category; p total; p shout('hi') })
        .to eq('<p>Ann</p><p>admin</p><p>Books</p><p>3</p><p>HI!</p>')
    end

    def shout(text) = "#{text.upcase}!"

    it 'raises NoMethodError for a name neither knows' do
      expect { render_html { nope(1) } }.to raise_error(NoMethodError, /nope/)
    end
  end

  describe '#render_component' do
    it 'returns the HTML of a component' do
      expect(render_component(card.new(title: 'a & b'))).to eq('<article><h2>a &amp; b</h2></article>')
    end

    it 'takes the content as a block of tags, which gets the component' do
      component = card.new(title: 'T')
      yielded = nil
      html = render_component(component) do |given|
        yielded = given
        em 'x'
        plain '<y>'
      end
      expect(html).to eq('<article><h2>T</h2><em>x</em>&lt;y&gt;</article>')
      expect(yielded).to equal(component)
    end

    it 'escapes a String the content block only returns' do
      expect(render_component(card.new(title: 'T')) { '<b>' }).to eq('<article><h2>T</h2>&lt;b&gt;</article>')
    end
  end

  it 'explains what is missing when nothing was rendered' do
    skip 'needs nokogiri' unless Gem.loaded_specs.key?('nokogiri')
    expect { rendered }.to raise_error(Ruby2html::Error, /render_html or render_component/)
  end
end
