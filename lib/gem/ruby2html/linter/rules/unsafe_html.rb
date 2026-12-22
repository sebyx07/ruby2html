# frozen_string_literal: true

module Ruby2html
  class Linter
    module Rules
      # component @comment.body
      # plain raw(params[:bio])
      # div "<b>#{user.name}</b>".html_safe
      class UnsafeHtml < Rule
        rule 'unsafe-html', :warning, 'component, raw or html_safe on a value that may hold user input: possible XSS'

        def on_call(call)
          value = unescaped_value(call)
          return if value.nil? || call.scope.values.safe_html?(value)

          add(call.location, "`#{call.name}` inserts `#{source(value, 'this value')}` without escaping: XSS if a user can influence it",
              "escape it with `plain`, allow some HTML with `plain sanitize(#{source(value)})`, or disable the rule on this line once checked")
        end

        private
          def unescaped_value(call)
            node = call.node
            return (call.content.first if call.scope.dsl?(node)) if call.name == :component
            # An attribute value is escaped all the same, and a dropped one is not written.
            return if call.position == :attribute || Walker::DROPPED.include?(call.position)

            case call.name
            when :html_safe then node.receiver if node.arguments.nil?
            when :raw then call.content.first if (call.scope.own?(node) && !call.scope.declared.include?(:raw)) || call.scope.view_call?(node)
            end
          end
      end
    end
  end
end
