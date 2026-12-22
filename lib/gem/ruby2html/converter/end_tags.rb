# frozen_string_literal: true

require_relative 'nodes'

module Ruby2html
  class Converter
    # Where an end tag is left out, what follows says where the element ends.
    # ruby2html writes the end tag, at the end of the block the element is in,
    # so that has to be where a browser ends it as well:
    #
    #   <div><% if x %><p>a<% end %></div>     it is: </div> ends the <p>
    #   <div><% if x %><p>a<% end %> b</div>   it is not: b is still in the <p>
    #
    # Raises for elements that something else may follow in any render.
    class EndTags
      # The end tags that also end what is still open inside. Any other leaves a
      # <p> or <li> open: </a> and the like move it out of their element, that
      # of a custom element is ignored, and the element goes on as well.
      END_ALL = %w[
        address article aside blockquote body button caption center colgroup datalist dd details dialog dir div dl dt fieldset
        figcaption figure footer form h1 h2 h3 h4 h5 h6 head header hgroup html li listing main menu nav object ol optgroup option
        p pre ruby search section select summary table tbody td template tfoot th thead tr ul
      ].to_set.freeze
      FORMATTING = %w[a b big code em font i nobr s small strike strong tt u].to_set.freeze
      ENDED = [:end_tag].freeze
      NOT_ENDED = [:other_end_tag].freeze
      BLANK = /\A[ \t\n\f\r]*\z/

      def initialize(source, code)
        @source = source
        @code = code
      end

      def check(nodes)
        walk(nodes, ENDED)
      end

      private
        # +after+: all that may follow the nodes, as the names of elements,
        # :text, :end_tag or :other_end_tag.
        def walk(nodes, after)
          nodes.reverse_each do |node|
            case node
            when Element then walk_element(node, after)
            when Control then walk_control(node, after)
            end
            names, empty = first(node)
            after = empty ? names | after : names
          end
        end

        def walk_element(element, after)
          name = element.name
          if element.end_implied && !(after - Parser::ENDED_BY.fetch(name) - ENDED).empty?
            raise @source.error("add the missing </#{name}>: what follows may still be inside the <#{name}>", element.offset)
          end
          if element.end_implied || (element.html? && END_ALL.include?(name) && !ended_before?(element)) then after = ENDED
          elsif after != ENDED || (element.html? && FORMATTING.include?(name)) then after = NOT_ENDED
          end
          walk(element.children, after)
        end

        # Whether a child may have ended the element, so that its end tag is for
        # another.
        def ended_before?(element, nodes = element.children)
          enders = Parser::ENDED_BY[element.name]
          !enders.nil? && nodes.any? do |node|
            case node
            when Element then enders.include?(node.name)
            when Control then node.branches.any? { |_, inside| ended_before?(element, inside) }
            end
          end
        end

        def walk_control(control, after)
          opener = control.branches.first.first
          after =
            case @code.flow(opener)
            when :output, :capture then ENDED # the helper's own markup is around it
            when :loop then @code.once?(opener) ? after : after | first_of(control.branches.first.last).first
            else after
            end
          control.branches.each { |_, nodes| walk(nodes, after) }
        end

        # [what the node may start with, whether it may write nothing]
        def first(node)
          case node
          when Text then node.value.match?(BLANK) ? [[], true] : [[:text], false]
          when Element then [[node.name], false]
          when Code then node.tag.output? ? [[@code.display(node.tag)], false] : [[], true]
          when Control then first_of_control(node)
          else [[], true]
          end
        end

        def first_of(nodes)
          names = []
          nodes.each do |node|
            more, empty = first(node)
            names |= more
            return [names, false] unless empty
          end
          [names, true]
        end

        def first_of_control(control)
          opener = control.branches.first.first
          case flow = @code.flow(opener)
          when :output then [[@code.display(opener)], false]
          when :capture then [[], true]
          else
            branches = control.branches.map { |_, nodes| first_of(nodes) }
            [branches.flat_map(&:first).uniq, flow == :loop || control.skippable? || branches.any?(&:last)]
          end
        end
    end
  end
end
