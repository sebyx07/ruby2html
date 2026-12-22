# frozen_string_literal: true

require_relative 'url_rule'

module Ruby2html
  class Linter
    module Rules
      # a 'Back', href: params[:return_to]   # ?return_to=javascript:...
      #
      # A hint and no proof: a variable that a condition vouches for is trusted
      # (`href: url if local?(url)`), whatever that condition really checks.
      class UserControlledUrl < UrlRule
        rule 'user-controlled-url', :warning, 'a URL that starts with request data: javascript: URLs and open redirects'

        private
          def check_url(value, call)
            return unless call.scope.values.user_controlled?(value)

            add(value, "the user chooses this URL: #{quoted(value, 'it')} may be a javascript: URL or point to another site",
                'check the scheme and host first, or build the URL with a route helper')
          end
      end
    end
  end
end
