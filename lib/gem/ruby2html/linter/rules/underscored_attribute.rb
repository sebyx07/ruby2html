# frozen_string_literal: true

module Ruby2html
  class Linter
    module Rules
      # button 'X', aria_label: 'Close'   # aria_label="Close"
      class UnderscoredAttribute < Rule
        rule 'underscored-attribute', :error, 'aria_label:, data_id: and the like, which are rendered with the underscore'

        GROUPED = /\A(data|aria)_(.+)/
        OTHERS = /\A(?:hx_.+|http_equiv|accept_charset)\z/

        def on_tag(call)
          check(call)
        end

        def on_call(call)
          check(call) if call.html_options?
        end

        private
          def check(call)
            call.attributes.each do |attribute|
              name = attribute.name
              next unless GROUPED.match?(name) || OTHERS.match?(name)

              add(attribute.key, "`#{name}:` is rendered as #{name}, with the underscore", "write `#{replacement(name)}`")
            end
          end

          def replacement(name)
            return "#{$1}: { #{$2}: ... }" if GROUPED =~ name

            "'#{name.tr('_', '-')}': ..."
          end
      end
    end
  end
end
