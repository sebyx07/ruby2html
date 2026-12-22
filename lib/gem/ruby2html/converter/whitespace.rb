# frozen_string_literal: true

require_relative 'nodes'

module Ruby2html
  class Converter
    # Decides which whitespace of the source a browser shows, and sets
    # Text#shown to the text with only that, each run of it as one space.
    #
    # A run is kept when there is something inline (text, an inline element,
    # the output of a helper) both before and after it. Next to block-level
    # markup, <br> or the edge of a block it is indentation and goes away; so
    # does a second run after a kept one. What render, yield and turbo-frame
    # show can be either: a run between one of them and something inline is
    # kept, one between two of them is not.
    #
    # Inline elements are transparent: in `<a>x</a> <b>y</b>` the space is
    # between x and y. So is control flow, where "before" and "after" are all
    # the places a render may come from or go to. The set of those is a bit
    # mask of the constants below.
    class Whitespace
      EDGE = 1   # the edge of a block, or nothing yet
      SPACE = 2  # a space that is kept, or for "after" one that is still to be decided
      INLINE = 4 # something in a line of text
      EITHER = 8 # something inline or a block

      WHITESPACE = /[ \t\n\f]+/

      INLINE_ELEMENTS = %w[
        a abbr acronym b bdi bdo big cite code data del dfn em font i ins kbd label map mark nobr output q ruby rb rt rp s samp
        slot small span strike strong sub sup time tt u var tspan textpath
      ].to_set.freeze
      # Inline from the outside, a block of its own inside
      INLINE_BLOCKS = %w[
        audio button canvas embed iframe img input math meter object picture progress select svg text textarea video wbr
      ].to_set.freeze
      HIDDEN = %w[
        area base datalist desc link meta noscript param script source style template title track
      ].to_set.freeze
      # Only elements belong in these, so text of whitespace alone is never shown.
      ELEMENTS_ONLY = %w[
        html head table thead tbody tfoot tr colgroup ul ol menu dl select optgroup datalist picture video audio
      ].to_set.freeze
      SVG_TEXT = %w[text tspan textpath title desc a foreignobject].freeze

      # What each way of display is to the text around it; nothing when hidden.
      SHOWN_AS = { inline: INLINE, inline_block: INLINE, block: EDGE, either: EITHER }.freeze

      def initialize(code)
        @code = code
        @looks = {}.compare_by_identity
        @passes = Hash.new { |hash, control| hash[control] = {} }.compare_by_identity
        @trying = false
      end

      def apply(nodes)
        walk(nodes, EDGE, EDGE)
      end

      private
        # Decides for +nodes+ between +before+ and +after+. Returns what comes
        # before whatever follows them. When @trying, it only does that.
        def walk(nodes, before, after)
          ahead = Array.new(nodes.size + 1, after)
          (nodes.size - 1).downto(0) do |index|
            shows, passes = look(nodes[index])
            ahead[index] = passes ? shows | ahead[index + 1] : shows
          end

          nodes.each_with_index do |node, index|
            rest = ahead[index + 1]
            before =
              case node
              when Text then walk_text(node, before, rest)
              when Element then walk_element(node, before, outside(nodes[index + 1], rest))
              when Control then walk_control(node, before, outside(nodes[index + 1], rest))
              else look(node).first.nonzero? || before
              end
          end
          before
        end

        # What follows the end of an inline element or a branch. If that is a
        # space, the one inside goes: `<a>x </a> y` is `a 'x'` and ' y'.
        def outside(sibling, rest)
          sibling.is_a?(Text) && sibling.value.match?(/\A[ \t\n\f]/) ? SPACE : rest
        end

        def walk_text(text, before, after)
          words = text.value.gsub(WHITESPACE, ' ')
          core = words.delete_prefix(' ').delete_suffix(' ')
          if core.empty?
            shown = !words.empty? && between?(before, after) ? ' ' : ''
            text.shown = shown unless @trying
            return shown.empty? ? before : SPACE
          end

          leading = words.start_with?(' ') && between?(before, INLINE)
          trailing = words.end_with?(' ') && between?(INLINE, after)
          text.shown = "#{' ' if leading}#{core}#{' ' if trailing}" unless @trying
          trailing ? SPACE : INLINE
        end

        def between?(before, after)
          (before | after).anybits?(INLINE) && before.anybits?(INLINE | EITHER) && after.anybits?(INLINE | EITHER)
        end

        def walk_element(element, before, after)
          display = display(element)
          if display == :inline
            before = walk(element.children, before, after)
            return visible?(element) ? before : INLINE
          end

          walk_block(element) unless @trying
          SHOWN_AS[display] || before
        end

        def walk_block(element)
          return keep_all(element.children) if element.preformatted?

          drop_blank(element.children) if elements_only?(element)
          walk(element.children, EDGE, EDGE)
        end

        def walk_control(control, before, after)
          return keep_all([control]) && before if control.raw

          flow = @code.flow(control.branches.first.first)
          if flow == :output || flow == :capture
            shown = SHOWN_AS[control_display(control, flow)]
            return (walk_branches(control, EDGE, EDGE) && shown) || before unless shown == INLINE

            return walk_branches(control, before, after) | INLINE
          end
          return walk_branches(control, before, after) | (control.skippable? ? before : 0) unless flow == :loop

          again = after | look_at(control.branches.first.last).first
          before | walk_branches(control, before | try_branches(control, before, again), again)
        end

        # What a pass through a loop leaves before the next one. There are few
        # different ones, but with loops in loops a great many ways to ask.
        def try_branches(control, before, after)
          @passes[control][[before, after]] ||= begin
            trying, @trying = @trying, true
            walk_branches(control, before, after).tap { @trying = trying }
          end
        end

        def walk_branches(control, before, after)
          control.branches.map { |_, nodes| walk(nodes, before, after) }.reduce(:|)
        end

        # [what a render shows first of the node, whether it may show nothing]
        def look(node)
          @looks[node] ||= look_into(node)
        end

        def look_into(node)
          case node
          when Text then blank?(node) ? [0, true] : [INLINE, false]
          when Element
            display = display(node)
            shows = look_at(node.children).first if display == :inline
            shows.nil? || shows.zero? ? shown(display) : [shows, false]
          when Control then look_at_control(node)
          when Code then node.tag.output? ? shown(display_of(@code.display(node.tag))) : [0, true]
          else [0, true]
          end
        end

        def look_at(nodes)
          shows = 0
          nodes.each do |node|
            shown, passes = look(node)
            shows |= shown
            return [shows, false] unless passes
          end
          [shows, true]
        end

        def look_at_control(control)
          flow = @code.flow(control.branches.first.first)
          return shown(control_display(control, flow)) if flow == :output || flow == :capture

          looks = control.branches.map { |_, nodes| look_at(nodes) }
          [looks.map(&:first).reduce(:|), flow == :loop || control.skippable? || looks.any?(&:last)]
        end

        def shown(display)
          shows = SHOWN_AS[display]
          shows ? [shows, false] : [0, true]
        end

        def control_display(control, flow)
          flow == :capture ? :hidden : display_of(@code.display(control.branches.first.first))
        end

        def visible?(element)
          look_at(element.children).first != 0
        end

        def blank?(text)
          text.value.match?(/\A[ \t\n\f]*\z/)
        end

        def display(element)
          return svg_display(element) if element.namespace == :svg && element.name != 'svg'

          display_of(element.name)
        end

        def display_of(name)
          if INLINE_ELEMENTS.include?(name) then :inline
          elsif INLINE_BLOCKS.include?(name) then :inline_block
          elsif HIDDEN.include?(name) then :hidden
          elsif name.start_with?('turbo-') then :either
          elsif name.include?('-') then :inline # as elements unknown to a browser are
          else :block
          end
        end

        def svg_display(element)
          SVG_TEXT.include?(element.name.downcase) ? display_of(element.name.downcase) : :block
        end

        def elements_only?(element)
          case element.namespace
          when :svg then !SVG_TEXT.include?(element.name.downcase)
          when :math then !Parser::MATH_TEXT.include?(element.name.downcase) && !element.name.downcase.start_with?('annotation')
          else ELEMENTS_ONLY.include?(element.name)
          end
        end

        # Through control flow as well: the <li> of a loop is still in the list.
        def drop_blank(nodes)
          nodes.each do |node|
            node.value = '' if node.is_a?(Text) && blank?(node)
            next unless node.is_a?(Control) && %i[loop branches].include?(@code.flow(node.branches.first.first))

            node.branches.each { |_, inside| drop_blank(inside) }
          end
        end

        def keep_all(nodes)
          nodes.each do |node|
            case node
            when Text then node.shown = node.value
            when Element then keep_all(node.children)
            when Control then node.branches.each { |_, inside| keep_all(inside) }
            end
          end
        end
    end
  end
end
