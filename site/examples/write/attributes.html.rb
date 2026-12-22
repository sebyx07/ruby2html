# frozen_string_literal: true

# Keyword arguments become attributes.
form action: '/search' do
  label 'Search', for: 'query'
  input type: 'search', id: 'query', name: 'query', required: true, disabled: false

  # A nested hash writes one attribute per key: data-turbo-frame, aria-label...
  button 'Go', type: 'submit', data: { turbo_frame: 'results' }, aria: { label: 'Search the site' }
end

# nil and false leave the attribute out, true writes it without a value.
details open: true do
  summary 'Is this open?'
  p 'Yes, because of open: true.', title: nil
end
