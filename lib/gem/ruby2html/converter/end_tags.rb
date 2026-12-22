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
        address article aside blockquote body button caption center colgroup dd details dialog dir div dl dt fieldset figcaption
        figure footer form h1 h2 h3 h4 h5 h6 head header hgroup html li listing main menu nav object ol p pre search section select
        summary table tbody td template tfoot th thead tr ul
      ].to_set.freeze
      FORMATTING = %w[a b big code em font i nobr s small strike strong tt u].to_set.freeze
      # Those that every end tag around them ends
      ORDINARY = %w[option optgroup rt rp].to_set.freeze
      # Elements with an end tag that can't be in one another
      HEADINGS = %w[h1 h2 h3 h4 h5 h6].freeze
      NOT_NESTED = { 'button' => %w[button], 'form' => %w[form], 'select' => %w[select], **HEADINGS.product([HEADINGS]).to_h }.freeze

      # What a start tag doesn't look beyond for an element to end (in the words
      # of the HTML standard: button scope, the special category, table scope).
      TABLE_SCOPE = %w[html table template].to_set.freeze
      BUTTON_SCOPE = (TABLE_SCOPE + %w[applet button caption marquee object select td th] + Parser::MATH_TEXT +
                      %w[annotation-xml] + Parser::HTML_INTEGRATION).freeze
      SPECIAL = (BUTTON_SCOPE + %w[
        area article aside base basefont bgsound blockquote body br center col colgroup dd details dir dl dt embed fieldset
        figcaption figure footer form frame frameset h1 h2 h3 h4 h5 h6 head header hgroup hr iframe img input keygen li link
        listing main menu meta nav noembed noframes noscript ol param plaintext pre script search section source style summary
        tbody textarea tfoot thead tr track ul wbr xmp
      ]).freeze # but for address, div and p, which it does look beyond

      ENDED = [:end_tag].freeze
      NOT_ENDED = [:other_end_tag].freeze
      BLANK = /\A[ \t\n\f\r]*\z/

      def initialize(source, code)
        @source = source
        @code = code
        @ended_by = {}.compare_by_identity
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
          note_enders(element)
          check_end(element, after) if element.end_implied
          if ends_all?(element) then after = ENDED
          elsif after != ENDED || (element.html? && FORMATTING.include?(element.name)) then after = NOT_ENDED
          end
          walk(element.children, after)
        end

        # Whether what is still open inside ends with the element.
        def ends_all?(element)
          return !ORDINARY.include?(element.name) if element.end_implied

          element.html? && END_ALL.include?(element.name) && !@ended_by.key?(element)
        end

        def check_end(element, after)
          name = element.name
          after -= NOT_ENDED if ORDINARY.include?(name)
          reason = 'what follows may still be inside' unless (after - Parser::ENDED_BY.fetch(name) - ENDED).empty?
          reason ||= "a <#{@ended_by[element]}> inside already ends" if @ended_by.key?(element)
          raise @source.error("add the missing </#{name}>: #{reason} the <#{name}>", element.offset) if reason
        end

        # Notes in @ended_by what may end the element from the inside, for the
        # element and all between the two: an end tag after it is for another.
        def note_enders(element)
          enders = Parser::ENDED_BY[element.name] || NOT_NESTED[element.name]
          ender = find_ender(element.name, enders, element.children) if enders
          @ended_by[element] ||= ender if ender
        end

        # The name of the first ender.
        def find_ender(name, enders, nodes)
          nodes.filter_map do |node|
            case node
            when Element
              next node.name if enders.include?(node.name)

              ender = find_ender(name, enders, node.children) unless stops?(name, node.name)
              @ended_by[node] ||= ender if ender
              ender
            when Code then shown_ender(enders, node.tag) if node.tag.output?
            when Control then find_ender_in_control(name, enders, node)
            end
          end.first
        end

        def find_ender_in_control(name, enders, control)
          opener = control.branches.first.first
          flow = @code.flow(opener)
          return if flow == :capture

          inside = find_ender(name, enders, control.branches.flat_map(&:last))
          (shown_ender(enders, opener) if flow == :output) || inside
        end

        # The element a helper is known to write
        def shown_ender(enders, tag)
          name = @code.display(tag)
          name if enders.include?(name)
        end

        # Whether a start tag inside of +inner+ doesn't end the +name+ around it.
        def stops?(name, inner)
          inner = inner.downcase
          case name
          when 'p' then BUTTON_SCOPE.include?(inner)
          when 'li', 'dt', 'dd' then SPECIAL.include?(inner)
          when *ORDINARY then !Parser::ENDED_BY.key?(inner)
          else TABLE_SCOPE.include?(inner)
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
