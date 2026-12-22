# frozen_string_literal: true

require_relative 'url_rule'

module Ruby2html
  class Linter
    module Rules
      # a 'Menu', href: 'javascript:void(0)'
      class JavascriptUrl < UrlRule
        rule 'javascript-url', :warning, 'a literal javascript: URL, which a content security policy blocks'

        private
          def check_url(value, call)
            return unless call.scope.values.leading_text(value)&.match?(/\A[\x00-\x20]*javascript:/i)

            add(value, 'a javascript: URL: a content security policy blocks it', 'use a <button> with an event listener')
          end
      end
    end
  end
end
