# frozen_string_literal: true

require_relative 'nodes'

module Ruby2html
  class Converter
    # An ERB template is one method body. In the converted code each element
    # with children is a block, and a block is a scope of its own:
    #
    #   <div><% total = 1 %></div><%= total %>
    #
    # needs a `total ||= nil` before the div. For the same reason a `next` can't
    # leave the loop around an element from the inside.
    class Scopes
      # Where a tag is: nodes[index], in a block of its own or not.
      Step = Struct.new(:nodes, :index, :block)

      def initialize(source, code)
        @source = source
        @code = code
        @paths = {}.compare_by_identity
      end

      def apply(nodes)
        locate(nodes, [], false)
        @code.jumps.each { |tag, opener| check_jump(tag, opener) }
        @code.variables.filter_map { |name, first, tags| declaration(name, first, tags) }
          .sort_by.with_index { |(step, _), order| [-step.index, -order] }
          .each { |step, name| step.nodes.insert(step.index, Declaration.new(name)) }
      end

      private
        def locate(nodes, path, block)
          nodes.each_with_index do |node, index|
            here = [*path, Step.new(nodes, index, block)]
            case node
            when Code then @paths[node.tag] = here
            when Comment then locate(node.nodes, here, false)
            when Element
              node.tags.each { |tag| @paths[tag] = here }
              locate(node.children, here, true)
            when Control
              @paths[node.closer] = here
              node.branches.each do |tag, inside|
                @paths[tag] = here
                locate(inside, here, false)
              end
            end
          end
        end

        # [step, name] where the variable has to be declared, if it has to: in
        # the innermost list with all its uses, before the element it is set in.
        def declaration(name, first, tags)
          path = @paths.fetch(first)
          others = tags.map { |tag| @paths.fetch(tag) }
          shared = path.each_index.take_while { |index| others.all? { |other| same?(other[index], path[index]) } }.size
          shared -= 1 if others.any? { |other| other.size == shared }
          [path[shared], name] if path.drop(shared + 1).any?(&:block)
        end

        def same?(step, other)
          !step.nil? && step.nodes.equal?(other.nodes) && step.index == other.index
        end

        def check_jump(tag, opener)
          path = @paths.fetch(tag)
          around = @paths.fetch(opener).size
          inside = path.each_index.select { |index| index >= around && path[index].block }.last
          return unless inside

          outer = path[inside - 1]
          raise @source.error("`#{tag.code.strip}` inside a <#{outer.nodes[outer.index].name}> of the loop would only leave that element: " \
                              'move it out', tag.from)
        end
    end
  end
end
