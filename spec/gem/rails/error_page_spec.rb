# frozen_string_literal: true

require 'rails_helper'
require_relative 'support/template_rendering'

# Rails' development error page shows the lines around an error, found in the
# compiled source. They must be the template's own, with the right one marked.
RSpec.describe 'The error page of an .html.rb template' do
  include TemplateRendering

  # What the page shows for each frame in a template, innermost first: the
  # marked line's number, its highlighted part, and the lines around it.
  def extracts(templates)
    render_template(templates)
    raise 'the template must fail'
  rescue ActionView::Template::Error => e
    wrapper = ActionDispatch::ExceptionWrapper.new(nil, e.cause)
    wrapper.source_extracts.zip(e.cause.backtrace_locations).filter_map do |shown, frame|
      # A frame Rails can't locate in the compiled source is read from disk, where these templates aren't.
      next if shown[:code].blank? || !frame.path.start_with?('/spec/')

      marked = shown[:code][shown[:line_number]]
      { line: shown[:line_number], highlight: (marked[1] if marked.is_a?(Array)), code: shown[:code].values.join }
    end
  end

  # Which frames Rails locates depends on Ruby, error_highlight and Rails (before 8.1 none in a
  # block). Elsewhere it shows the file as it is, for ERB too.
  def skip_unless_rails_locates(erb)
    skip 'needs RubyVM' unless defined?(RubyVM::AbstractSyntaxTree)
    skip 'Rails locates no such error in ERB either' if extracts({ 'spec/show.html.erb' => erb }).none? { |shown| shown[:highlight] == '.nope' }
  end

  let(:in_method) { '<%= nil.nope %>' }
  let(:in_block) { '<%= content_tag(:p) do %><%= nil.nope %><% end %>' }
  let(:source) { "h1 'Title'\n\ndiv class: 'box' do\n  p 'fine'\n  p nil.nope\nend\n" }

  it 'shows an error inside a tag block' do
    skip_unless_rails_locates in_block
    expect(extracts({ 'spec/show.html.rb' => source }).first).to eq(line: 5, highlight: '.nope', code: source.lines.drop(2).join)
  end

  it 'shows an error inside a partial, and the line that renders it' do
    skip_unless_rails_locates in_method
    templates = { 'spec/show.html.rb' => "h1 'x'\n\nrender 'spec/part', name: 'n'\n",
                  'spec/_part.html.rb' => "\np name\nspan(name.nope)\n" }
    shown = extracts(templates)
    expect(shown.first).to eq(line: 3, highlight: '.nope', code: templates['spec/_part.html.rb'])
    expect(shown.drop(1)).to include(hash_including(line: 3, code: templates['spec/show.html.rb']))
  end

  it 'shows a line whose tag was folded into markup' do
    skip_unless_rails_locates in_method
    folded = "p 'a', class: 'b'\ndiv class: 'box', id: nil.nope, title: 'é' do\n  p 'static'\nend\n"
    expect(extracts({ 'spec/show.html.rb' => folded }).first).to eq(line: 2, highlight: '.nope', code: folded)
  end

  it 'shows the template in the closure fallback' do
    skip_unless_rails_locates in_block
    allow(Ruby2html::RailsComponents::TemplateCompiler).to receive(:compile).and_return(nil)
    # The last frame runs the closure, past the end of the template: the page shows the compiled source there.
    first, *, last = extracts({ 'spec/show.html.rb' => source })
    expect(first).to eq(line: 5, highlight: '.nope', code: source.lines.drop(2).join)
    expect(last[:code]).to include('__r2h_renderer)')
  end
end
