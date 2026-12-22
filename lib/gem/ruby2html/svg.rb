# frozen_string_literal: true

module Ruby2html
  # The builder yielded by the svg tag, with one method per SVG 2 element:
  #
  #   svg viewBox: '0 0 24 24', class: 'icon' do |s|
  #     s.linear_gradient(id: 'fade') { s.stop offset: '5%', 'stop-color': 'gold' }
  #     s.path d: 'M4 12h16', fill: 'url(#fade)'
  #     s.foreign_object(width: 9, height: 9) { div 'HTML' }
  #   end
  #
  # Names are snake_case for SVG's camelCase: clip_path writes <clipPath>.
  # They live here, not among the tags, because a dozen of them (text, image,
  # filter, set, use, ...) are everyday method names in a view.
  #
  # Each method is the renderer's custom_element, so it has the content,
  # attribute and block rules of a tag and writes wherever the renderer
  # currently writes (into a capture, say).
  class SVG
    # https://www.w3.org/TR/SVG2/eltindex.html, minus svg (below).
    ELEMENTS = %w[
      a animate animateMotion animateTransform circle clipPath defs desc ellipse feBlend feColorMatrix
      feComponentTransfer feComposite feConvolveMatrix feDiffuseLighting feDisplacementMap feDistantLight
      feDropShadow feFlood feFuncA feFuncB feFuncG feFuncR feGaussianBlur feImage feMerge feMergeNode
      feMorphology feOffset fePointLight feSpecularLighting feSpotLight feTile feTurbulence filter
      foreignObject g image line linearGradient marker mask metadata mpath path pattern polygon polyline
      radialGradient rect script set stop style switch symbol text textPath title tspan use view
    ].freeze

    TAG_METHODS = ELEMENTS.map { |element| element.gsub(/[A-Z]/) { |letter| "_#{letter.downcase}" }.to_sym }
                          .zip(ELEMENTS).to_h.freeze # clip_path: 'clipPath'

    def initialize(renderer)
      @renderer = renderer
    end

    TAG_METHODS.each do |name, element|
      class_eval(<<~RUBY, __FILE__, __LINE__ + 1)
        # frozen_string_literal: true
        def #{name}(...)
          @renderer.custom_element('#{element}', ...)
        end
      RUBY
    end

    # A nested <svg>, with a builder of its own if its block asks for one.
    def svg(...)
      @renderer.svg(...)
    end
  end
end
