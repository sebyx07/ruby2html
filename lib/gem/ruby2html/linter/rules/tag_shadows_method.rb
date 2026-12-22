# frozen_string_literal: true

module Ruby2html
  class Linter
    module Rules
      # h1 title      # <title></title><h1></h1>, whatever the view calls title
      # html { header } # <header></header>, not the component's header
      class TagShadowsMethod < Rule
        rule 'tag-shadows-method', :error, 'a tag name used as if it were a variable or method of the same name'

        # Elements that are pointless when empty: `td { label }` means a value.
        NEVER_EMPTY = %i[title label time data address caption legend summary].freeze

        def on_tag(call)
          return unless call.bare? && call.scope.certain? && meant_method?(call)

          element = call.element
          markup = call.void? ? "<#{element} />" : "<#{element}></#{element}>"
          # Only a template may get locals the linter doesn't see (`render :show, locals: { ... }`).
          add(call.location, "`#{call.name}` is the <#{element}> tag here, not a variable or method: it writes #{markup} and returns nil", hint(call),
              severity: call.scope.kind == :template ? :warning : :error)
        end

        private
          def meant_method?(call)
            return true if call.position == :used || Walker::INSERTED.include?(call.position) || NEVER_EMPTY.include?(call.name)

            # A statement: only when the class has a method of that name.
            call.scope.kind == :renderer && call.scope.declared.include?(call.name)
          end

          def hint(call)
            return 'nest the tag in a block' if call.void?

            case call.scope.kind
            when :renderer then "rename the method, or call it on its object: `component = self` before the block, then `component.#{call.name}`"
            when :template then "rename the method (in a component's template, call `self.#{call.name}`), or declare the local: `# locals: (#{call.name}:)`"
            else "define `#{call.name}` in the component, or give the method another name"
            end
          end
      end
    end
  end
end
