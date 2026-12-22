# frozen_string_literal: true

module Ruby2html
  class Linter
    module Rules
      # Base of the rules that look at URLs.
      class UrlRule < Rule
        ATTRIBUTES = %w[href src action formaction xlink:href].freeze

        def on_tag(call)
          check_attributes(call)
        end

        # On the builder of an svg tag, the attributes too (`s.a href: ...`).
        # The URL is the second argument of link_to and button_to, or the first
        # one when a block is the content.
        def on_call(call)
          return check_attributes(call) if call.scope.svg_builder?(call.node.receiver)
          return unless call.scope.writer?(call.node)

          case call.name
          when :link_to, :button_to
            url = call.content[call.node.block ? 0 : 1]
            check_url(url, call) if url
          when :form_with
            url = call.attribute('url')
            check_url(url.value, call) if url
          end
        end

        private
          def check_attributes(call)
            call.attributes.each { |attribute| check_url(attribute.value, call) if ATTRIBUTES.include?(attribute.name) }
          end
      end
    end
  end
end
