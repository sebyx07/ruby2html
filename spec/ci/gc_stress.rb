# frozen_string_literal: true

# render_spec_helper boots Rails when it is in the bundle. Not here: every collection goes over the
# whole heap, and Rails makes that ~10x larger.
Gem.loaded_specs.delete('rails')
require_relative '../gem/render_spec_helper'

# The C extension under GC stress: a garbage collection at every allocation, so a VALUE the
# extension reaches only through a raw pointer (a missing RB_GC_GUARD) is freed while it still reads
# it. Without stress that is a rare crash and never a red spec.
#
#   bundle exec rspec -I lib/gem -I lib spec/ci/gc_stress.rb spec/gem/render*_spec.rb
#
# Not named *_spec.rb: loading it changes every spec that runs with it. The `strict-ext` job of
# ci.yml runs it on the optimized gcc and clang builds, because the optimizer is what drops a VALUE
# early. On a `bin/build-ext --sanitize` build ASAN also names the line that read the freed bytes.
#
# The renderer specs run with their own inputs, whose strings are mostly short, frozen or still
# referenced from Ruby. The examples below add what a missing guard needs to show: values that
# exist only during the call, and a buffer that must grow, and so allocate, at every write.
module GcStress
  RENDERS_PER_EXAMPLE = 10
  # Minor collections only: enough to free what was allocated during the render, and several times
  # cheaper than GC.stress = true.
  NO_MAJOR_GC = 1

  def self.during
    GC.stress = NO_MAJOR_GC
    yield
  ensure
    GC.stress = false
  end

  # Covers #render, not the allocations of the specs, and only the first renders of an example:
  # some loop over thousands of seeds. The budget is per thread: none outside the main Ractor.
  def render(...)
    budget = Thread.current[:gc_stress_budget].to_i
    return super if budget.zero? || GC.stress || is_a?(Ruby2html::PureRuby)

    Thread.current[:gc_stress_budget] = budget - 1
    GcStress.during { super }
  end
end

RSpec.configure do |config|
  config.before(:suite) do
    abort 'GC stress needs the C extension: rake compile' unless Ruby2html.native?

    # Moves every object that can move, so a VALUE the extension kept at load without registering
    # it points at something else from here on.
    GC.verify_compaction_references(expand_heap: true, toward: :empty)
  end
  config.before { Thread.current[:gc_stress_budget] = GcStress::RENDERS_PER_EXAMPLE }
end

Ruby2html::Render.prepend(GcStress)

RSpec.describe 'Ruby2html::Native under GC stress' do
  # A new String for every call, referenced from nowhere else. Over 640 bytes, the most Ruby embeds
  # in the object: the bytes are malloc'ed, and freed with it.
  def self.object_with(&to_s) = Object.new.tap { |object| object.define_singleton_method(:to_s, &to_s) }

  text = object_with { 'Tom & "Jerry" <3 ' * 40 }
  name = object_with { 'long_name-' * 70 }
  bad_name = object_with { 'long name ' * 70 }
  utf16 = object_with { ('é & <' * 110).encode(Encoding::UTF_16LE) }
  binary = object_with { ('é & <' * 110).b }
  markup = ->(start, stop = '') { "#{start}#{'m' * 700}#{stop}".freeze }

  {
    'text content' => -> { div text },
    'text content next to attributes' => -> { div text, id: 1 },
    'a block result' => -> { div { text.to_s } },
    'transcoded text' => -> { div utf16.to_s },
    'binary text' => -> { div binary.to_s },
    'plain' => -> { plain text },
    'component' => -> { component text },
    'html_comment' => -> { html_comment text },
    'custom_element' => -> { custom_element(['x', 'el'].join('-'), text, title: text) },
    'custom_element with a block' => -> { custom_element(['x', 'el'].join('-'), title: text) { text.to_s } },
    'an invalid element name' => -> { custom_element(bad_name, text, title: text) },
    'compiled markup' => -> { __r2h_html(markup.('<p>')) },
    'a compiled tag' => -> { __r2h_tag(markup.('</p>'), text.to_s, markup.('<p>', ' id="'), :id, text.to_s, markup.('" ', ' title="'), :title, 1, markup.('">')) },
    'a compiled tag by the attribute rules' => -> { __r2h_tag(markup.('</p>'), text, markup.('<p>', ' id="'), :id, [text], markup.('" ', ' data="'), :data, { name => text }, markup.('">')) },
    'a compiled tag with a block' => -> { __r2h_tag(markup.('</p>'), nil, markup.('<p>', ' id="'), :id, utf16.to_s, markup.('">')) { text.to_s } },
    'svg' => -> { svg { |s| s.path(d: text) } },
    'an attribute value' => -> { div title: text },
    'a transcoded attribute value' => -> { div title: utf16.to_s },
    'an attribute name' => -> { div name => text },
    'a boolean attribute name' => -> { div name => true },
    'an invalid attribute name' => -> { div bad_name => text },
    'nested attribute names' => -> { div name => { name => { name => text } } },
    'an invalid nested attribute name' => -> { div name => { bad_name => text } },
    'tokens' => -> { div class: [text, [text, { text => true }]] },
    'conditional tokens' => -> { div class: { text => true, name => true } },
    'style declarations' => -> { div style: { name => text, text => name } }
  }.each do |description, tag|
    it "renders #{description} like the pure-Ruby twin" do
      native, pure = [Ruby2html::Render, RenderSpecHelper::PURE_RENDER].map do |renderer_class|
        renderer = renderer_class.new
        run = lambda do
          renderer.current_output = +'' # no spare capacity
          renderer.instance_exec(&tag)
          renderer.current_output
        rescue ArgumentError => e
          e.message
        end
        renderer_class == Ruby2html::Render ? GcStress.during(&run) : run.call
      end

      expect(native).to eq(pure)
      expect(native.bytesize).to be > 640
    end
  end

  it 'collects garbage during a render' do
    renderer = Ruby2html::Render.new { div 'x' }

    expect { renderer.render }.to(change { GC.count })
  end
end
