# frozen_string_literal: true

module Ruby2html
  class Linter
    module Rules
      # self.div 'x'               # the view's method, if it has one; not the tag
      # plain self.label(:a, :b)   # fine: that is how to call the view's label
      class SelfTag < Rule
        rule 'self-tag', :error, 'self.div as a statement in a template: self is the view there, not the renderer'

        # A name alone stays unreported: `self.menu` as a statement is also how a
        # component's template calls a method of its own that writes tags.
        def on_call(call)
          node = call.node
          return unless call.scope.kind == :template && node.receiver.is_a?(Prism::SelfNode) && Scope::TAGS.include?(call.name)
          return if !Walker::DROPPED.include?(call.position) || (node.arguments.nil? && node.block.nil?)

          add(node, "`self` is the view in a template, not the renderer: `self.#{call.name}` is not the <#{call.element}> tag, and nothing writes its value",
              "write `#{call.name}` for the tag, or `plain #{source(node, "self.#{call.name}(...)")}` for the value of a method of that name")
        end
      end
    end
  end
end
