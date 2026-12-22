# frozen_string_literal: true

# svg yields a builder with one method per SVG element.
values = [3, 7, 4, 9, 6]

svg viewBox: '0 0 120 60', width: 360, height: 180, role: 'img', aria: { label: 'A bar chart of five values' } do |s|
  s.defs do
    s.linear_gradient id: 'fade', x1: 0, y1: 0, x2: 0, y2: 1 do
      s.stop offset: '0%', 'stop-color': '#e0315c'
      s.stop offset: '100%', 'stop-color': '#7d1230'
    end
  end

  values.each_with_index do |value, index|
    height = value * 6
    s.rect x: index * 24, y: 60 - height, width: 18, height: height, rx: 2, fill: 'url(#fade)'
  end
end
