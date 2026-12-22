# frozen_string_literal: true

module Ruby2html
  class Linter
    module Rules
      # img src: 'chart.png'
      class ImgAlt < Rule
        rule 'img-alt', :info, 'an image without alt, which screen readers then announce by its file name'

        def on_tag(call)
          check(call) if call.name == :img
        end

        def on_call(call)
          check(call) if call.name == :image_tag && call.content.size == 1 && call.scope.writer?(call.node)
        end

        private
          def check(call)
            return if call.open? || call.attribute('alt')

            add(call.location, 'the image has no `alt`', "describe it, or write `alt: ''` when it is decoration")
          end
      end
    end
  end
end
