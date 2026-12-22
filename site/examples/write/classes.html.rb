# frozen_string_literal: true

# In a hash, a class is written when its condition is true.
tasks = [
  { title: 'Write the template', done: true },
  { title: 'Delete the ERB', done: false }
]

ul do
  tasks.each do |task|
    li task[:title], class: ['task', { done: task[:done], open: !task[:done] }],
                     style: { color: task[:done] ? 'seagreen' : 'firebrick', font_weight: 'bold' }
  end
end

# Style keys are CSS properties: font_size is written as font-size.
p 'A style hash, without string building.', style: { font_size: '20px', border_left: '4px solid', padding_left: '12px' }
