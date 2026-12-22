# frozen_string_literal: true

# Typed examples: the public API used the way its documentation shows it, with
# every call checked against sig/ at run time. spec/gem/signatures_spec.rb runs
# this file as `ruby -rrbs/test/setup spec/sig/examples.rb`, where a call or a
# return value that contradicts its signature raises RBS::Test::Tester::TypeError.

require 'active_support'
require 'active_support/core_ext/string/output_safety' # html_safe, for ComponentHelper and RailsHelper
require 'ruby2html'

module Ruby2html
  # Signature-only at run time (the methods come from IMPLEMENTATION). Made real
  # here, so that calls of the tags and of the DSL pass through a checked method.
  module DSL
    (IMPLEMENTATION.public_instance_methods).each do |name|
      define_method(name) { |*args, **options, &block| super(*args, **options, &block) }
    end
  end

  [Render, Component].each { |base| base.include(DSL) }
end

def example(name, actual, expected)
  actual == expected || abort("#{name}: expected #{expected.inspect}, got #{actual.inspect}")
end

class BadgeComponent < Ruby2html::Component
  def initialize(label) = @label = label

  def view_template
    span(class: 'badge') { @label }
  end
end

class CardComponent < Ruby2html::Component
  def view_template
    div class: ['card', { active: true, old: false }], style: { font_size: '12px' }, data: { user_id: 1 }, hidden: nil do
      content
      render BadgeComponent.new(:new)
      render(CardComponent::Frame.new) { em 'framed' }
      buffer = current_output
      self.current_output = +''
      plain 'discarded'
      self.current_output = buffer
    end
  end

  class Frame < Ruby2html::Component
    def call = turbo_frame(id: 'f') { content }
  end
end

example 'component', CardComponent.new.render_in(Object.new),
        '<div class="card active" style="font-size: 12px" data-user-id="1"><span class="badge">new</span>' \
        '<turbo-frame id="f"><em>framed</em></turbo-frame></div>'

buffer = +''
BadgeComponent.new(7).render_into(buffer, nil)
example 'render_into', buffer, '<span class="badge">7</span>'

class ListComponent < Ruby2html::Component
  def initialize(items) = @items = items

  def render? = @items.any?

  def view_template
    heading = capture { h2 'Items' }
    cache(@items) { ul { @items.each { |item| li item } } }
    cache_if(false, 'x') { hr }
    cache_unless(true, 'x') { hr }
    plain heading
    plain capture { nil }
  end
end
example 'render_in without a view', ListComponent.new([1]).render_in, '<ul><li>1</li></ul><hr /><hr /><h2>Items</h2>'
example 'render?', ListComponent.new([]).render_in, ''

page = Ruby2html::Render.new('a context') do
  doctype
  html lang: 'en' do
    body do
      html_comment 'build 42'
      h1 'Tom & Jerry'
      p { plain 'a'; br; component '<b>c</b>' }
      input type: 'checkbox', checked: true
      td 42
      td
      custom_element 'sl-button', 'Save', variant: 'primary'
      custom_element(:'sl-card') { upcase }
      svg(viewBox: '0 0 1 1') do |s|
        s.linear_gradient(id: 'g') { s.stop offset: 0.5 }
        s.svg { |nested| nested.path d: 'M0 0' }
      end
    end
  end
end
example 'page', page.render,
        '<!DOCTYPE html><html lang="en"><body><!-- build 42 --><h1>Tom &amp; Jerry</h1><p>a<br /><b>c</b></p>' \
        '<input type="checkbox" checked /><td>42</td><td></td><sl-button variant="primary">Save</sl-button>' \
        '<sl-card>A CONTEXT</sl-card><svg viewBox="0 0 1 1"><linearGradient id="g"><stop offset="0.5"></stop>' \
        '</linearGradient><svg><path d="M0 0"></path></svg></svg></body></html>'

fallback = Ruby2html::Render.new do
  div('fallback') { span 'actual' }
  custom_element('sl-card', 'fallback', id: 1) { b 'actual' }
  svg('fallback') { |s| s.g('fallback') { s.path d: 'M0 0' } }
end
example 'content and a block: the block wins', fallback.render,
        '<div><span>actual</span></div><sl-card id="1"><b>actual</b></sl-card><svg><g><path d="M0 0"></path></g></svg>'

class Greeting
  include Ruby2html::ComponentHelper

  def call = html { b __ruby2html_renderer__.class.name }
end
example 'ComponentHelper', Greeting.new.call, '<b>Ruby2html::Render</b>'

example 'RailsHelper', Object.new.extend(Ruby2html::RailsHelper).html(nil) { i 'x' }, '<i>x</i>'

example 'escape_html', Ruby2html.escape_html(nil), ''
Ruby2html.native?

app = Ruby2html::HtmlBeautifierMiddleware.new(->(_env) { [200, { 'content-type' => 'text/html' }, ['<p>a</p><p>b</p>']] })
example 'middleware', app.call({}).last, ["<p>a</p>\n<p>b</p>"]

include Ruby2html::TestHelpers
example 'render_component', render_component(ListComponent.new([])), ''
example 'render_html', render_html { b 'x' }, '<b>x</b>'
example 'view_context', view_context, nil

example 'convert', Ruby2html::Converter.convert('<h1 class="big">Hi</h1>'), "h1 'Hi', class: 'big'\n"
converter = Ruby2html::Converter.new('<br>', erb: false)
example 'Converter#convert', [converter.convert, converter.warnings], ["br\n", []]

if Ruby2html::RailsComponents::TemplateCompiler.available? # Prism
  offenses = Ruby2html::Linter.lint("div 'a', 'b'\n", path: 'app/views/x.html.rb', except: ['img-alt'], output_helpers: %w[icon])
  example 'lint', offenses.map { |o| [o.path, o.line, o.column, o.severity] }, [['app/views/x.html.rb', 1, 10, :error]]
  offenses.each { |offense| [offense.rule, offense.message, offense.hint, offense.source_line] }
  example 'template?', Ruby2html::Linter.template?('a.rb'), false
end

out = StringIO.new
example 'cli', Ruby2html::CLI.run(%w[lint --list-rules], stdin: StringIO.new, stdout: out, stderr: out), 0
