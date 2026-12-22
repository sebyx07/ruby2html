# frozen_string_literal: true

module Ruby2html
  class Linter
    module Rules
      # svg { |s| s.script "var n = '#{params[:name]}'" }   # ';alert(1)//
      #
      # An HTML <script> is raw text: `&#39;` stays as it is and can't end a string.
      # In an <svg>, browsers decode it first and run the script then.
      class SvgScript < Rule
        rule 'svg-script', :warning, 'a value in the script of an <svg>, where browsers undo the escaping: possible XSS'

        def on_tag(call)
          check(call)
        end

        def on_call(call)
          if call.scope.svg_builder?(call.node.receiver)
            check(call)
          elsif call.name == :plain && call.scope.dsl?(call.node) && call.path.include?(:script) && call.svg?
            check_code(call.content.first, call)
          end
        end

        private
          def check(call)
            check_code(call.block ? returned(call) : call.content.first, call) if call.name == :script && call.svg?
          end

          # What the block returns, if that may be the content: nothing was written
          # before (what plain writes is checked there), and an Array is ignored.
          def returned(call)
            return unless call.block.body.is_a?(Prism::StatementsNode)

            *before, last = call.block.body.body
            return if call.scope.writes?(last) || before.any? { |statement| call.scope.always_writes?(statement) }

            last unless last.is_a?(Prism::CallNode) && (Names::ITERATORS.include?(last.name) || Names::MAPPERS.include?(last.name))
          end

          def check_code(code, call)
            return if code.nil? || code.is_a?(Prism::SplatNode) || call.scope.values.safe_script?(code)

            add(code, "browsers decode entities in an <svg> script, so escaping does not protect it: XSS if a user can influence #{quoted(code, 'this code')}",
                'write the value as JSON, `#{value.to_json}`, or put it in a data attribute and read it from there')
          end
      end
    end
  end
end
