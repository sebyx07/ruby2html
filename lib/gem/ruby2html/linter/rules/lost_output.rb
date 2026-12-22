# frozen_string_literal: true

module Ruby2html
  class Linter
    module Rules
      # t('.title')            # a line of its own renders nothing
      # helpers.link_to 'x', y # Rails' helper: returns the link
      # self.link_to 'x', y    # in a template, the same
      class LostOutput < Rule
        rule 'lost-output', :error, 'a helper that only returns its value, called without writing it'

        # On the view even the self-writing helpers are the ones of Rails.
        VIEW_HELPERS = (Names::RETURNING + Names::WRITERS + [:capture]).freeze

        def on_call(call)
          return unless Walker::DROPPED.include?(call.position) && lost?(call)

          message = "`#{label(call.node)}` only returns its value, and nothing writes it"
          message = "the block already wrote output, so the value of `#{label(call.node)}` is ignored" if call.position == :late
          add(call.location, message, hint(call))
        end

        def on_dropped(node, scope)
          return unless node.is_a?(Prism::YieldNode) && scope.kind == :template

          add(node, '`yield` only returns the content, and nothing writes it', "write it: `plain #{source(node, 'yield')}`")
        end

        private
          def lost?(call)
            node = call.node
            return own_lost?(call) if call.scope.own?(node)
            return true if call.scope.view_call?(node) && VIEW_HELPERS.include?(node.name)
            return true if tag_builder?(call) || translation?(node)

            Names::PURE.include?(node.name) && !call.scope.builder?(node.receiver)
          end

          def own_lost?(call)
            name = call.name
            return false if call.scope.declared.include?(name) || call.scope.output_helpers.include?(name)

            case name
            when :content_for then call.content.size == 1 && call.node.block.nil? # reads the content
            when :capture then true
            when :content then call.scope.kind != :component && call.bare? # ViewComponent's returns it
            else Names::RETURNING.include?(name)
            end
          end

          # `tag.span 'x'`
          def tag_builder?(call)
            receiver = call.node.receiver
            receiver.is_a?(Prism::CallNode) && receiver.name == :tag && receiver.receiver.nil? && receiver.arguments.nil? &&
              !call.scope.declared.include?(:tag)
          end

          def translation?(node)
            TypeIndex.constant_name(node.receiver) == 'I18n' && %i[t translate l localize].include?(node.name)
          end

          def label(node)
            node.receiver.nil? || node.receiver.location.slice.match?(/[^\w.@]/) ? node.name : "#{node.receiver.location.slice}.#{node.name}"
          end

          def hint(call)
            element = element_name(call)
            return "use the tag method: `#{element} ...`" if element
            return "call it without `#{call.node.receiver.location.slice}.`: that one writes itself" if call.scope.view_call?(call.node) && Names::WRITERS.include?(call.name)

            "write it: `plain #{source(call.node)}`, or pass it to a tag"
          end

          # The tag method that replaces `content_tag :span` or `tag.span`.
          def element_name(call)
            name = call.name if tag_builder?(call)
            if call.name == :content_tag
              first = call.content.first
              name = first.unescaped.tr('-', '_').to_sym if first.is_a?(Prism::SymbolNode) || first.is_a?(Prism::StringNode)
            end
            name if Scope::TAGS.include?(name)
          end
      end
    end
  end
end
