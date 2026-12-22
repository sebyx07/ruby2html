# frozen_string_literal: true

# Every HTML tag is a method. Text goes in as an argument,
# and what belongs inside the tag goes in a block.
h1 'Hello from Ruby'

p class: 'intro', id: 'intro' do
  plain 'Mix text with '
  em 'inline tags'
  plain ', in the order you write them.'
end

# It is just Ruby, so loops, conditions and methods work as usual.
languages = { 'Ruby' => 1995, 'HTML' => 1993 }

ul do
  languages.sort_by(&:last).each do |name, year|
    li { strong name; plain " appeared in #{year}" }
  end
end
