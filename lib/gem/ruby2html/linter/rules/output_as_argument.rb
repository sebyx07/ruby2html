# frozen_string_literal: true

module Ruby2html
  class Linter
    module Rules
      # li a('Home', href: '/')     # <a>Home</a><li></li>
      # li link_to('Home', '/')     # the same
      class OutputAsArgument < Rule
        rule 'output-as-argument', :error, 'a tag or self-writing helper as an argument: it writes before the element, and returns nil'

        def on_tag(call)
          report(call) unless call.bare? # tag-shadows-method
        end

        def on_call(call)
          report(call) if call.scope.writer?(call.node) || call.scope.builder_output?(call.node)
        end

        private
          def report(call)
            return unless Walker::INSERTED.include?(call.position)

            add(call.location, "`#{call.name}` writes itself and returns nil: its output ends up before what it is an argument of",
                "nest it in a block: `li { #{source(call.node)} }`")
          end
      end
    end
  end
end
