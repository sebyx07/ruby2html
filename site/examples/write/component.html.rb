# frozen_string_literal: true

# A component is a class with a view_template.
class Card < Ruby2html::Component
  def initialize(title:, tone: 'gray')
    @title = title
    @tone = tone
  end

  def view_template
    section style: { border: "2px solid #{@tone}", border_radius: '8px', padding: '0 16px', margin_bottom: '12px' } do
      h2 @title
      content # the block given to render
    end
  end
end

render Card.new(title: 'Plain')

render Card.new(title: 'With a block', tone: 'crimson') do
  p 'This paragraph was written by the caller.'
end
