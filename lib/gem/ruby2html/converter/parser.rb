# frozen_string_literal: true

require 'strscan'
require_relative 'nodes'

module Ruby2html
  class Converter
    # Reads HTML with ERB in it into a tree of nodes.
    #
    # Not a browser's parser: it builds the tree the author wrote, and raises
    # where a browser would repair something, since a repaired tree would not
    # be the page the source renders.
    class Parser
      RAW_TEXT = %w[script style].freeze
      NEVER = /(?!)/
      ESCAPABLE_RAW_TEXT = %w[title textarea].freeze
      # The SVG elements whose content is HTML
      HTML_INTEGRATION = %w[foreignobject desc title].freeze
      # The MathML elements for text, which may hold HTML
      MATH_TEXT = %w[mi mo mn ms mtext].freeze

      TABLE_SECTIONS = %w[thead tbody tfoot].freeze
      TABLE_PARTS = (%w[caption colgroup col tr td th] + TABLE_SECTIONS).freeze
      # Elements with an optional end tag, and the elements that end them. A <p>
      # also ends with the <li>, <dd> or cell it is in.
      ENDED_BY = {
        'li' => %w[li], 'dt' => %w[dt dd], 'dd' => %w[dt dd], 'rt' => %w[rt rp], 'rp' => %w[rt rp],
        'option' => %w[option optgroup hr], 'optgroup' => %w[optgroup hr],
        'p' => %w[address article aside blockquote center dd details dialog dir div dl dt fieldset figcaption figure footer form
                  h1 h2 h3 h4 h5 h6 header hgroup hr li listing main menu nav ol p pre search section summary table ul] + TABLE_PARTS,
        'td' => %w[td th tr] + TABLE_SECTIONS, 'th' => %w[td th tr] + TABLE_SECTIONS, 'tr' => %w[tr] + TABLE_SECTIONS,
        'thead' => TABLE_SECTIONS, 'tbody' => TABLE_SECTIONS, 'tfoot' => TABLE_SECTIONS,
        'caption' => %w[colgroup col tr] + TABLE_SECTIONS, 'colgroup' => %w[colgroup tr] + TABLE_SECTIONS,
        'head' => %w[body], 'body' => [], 'html' => []
      }.freeze

      def initialize(source, tags, code, warnings = [])
        @source = source
        @warnings = warnings
        @scanner = StringScanner.new(source.text)
        @tags = tags
        @next_tag = 0
        @code = code
        @root = Element.new(nil, [], [], 0, :html)
        @open = [@root] # elements and Controls
      end

      def parse
        read_node until @scanner.eos?
        close_elements(@open.drop(1), 'the end of the file', @scanner.pos)
        @root.children
      end

      # A list of attributes on its own, as in `<%= 'checked="checked"' if x %>`.
      def parse_attributes
        attribute_items([]).tap do
          raise @source.error('expected attributes', 0) unless @scanner.eos?
        end
      end

      private
        # --- content ---

        def read_node
          if tag_here then read_tag(take_tag)
          elsif (text = scan(/[^<]+/)) then add_text(Entities.decode(text))
          elsif tag_after?(%w[< </]) then fail_at('ERB inside a tag name can\'t be converted')
          elsif @scanner.match?(/<[a-zA-Z]/) then read_element
          elsif @scanner.match?(%r{</[a-zA-Z]}) then read_end_tag
          elsif @scanner.peek(4) == '<!--' then add(comment)
          elsif @scanner.peek(9) == '<![CDATA[' && namespace != :html then read_cdata
          elsif @scanner.match?(%r{<[!?/]}) then add(declaration)
          else add_text(@scanner.getch)
          end
        end

        def read_tag(tag)
          return add_text(literal_text(tag)) if tag.kind == :literal

          case @code.role(tag)
          when :open
            return add(raw_block(tag)) if @code.raw_block?(tag)

            control = Control.new([[tag, []]])
            add(control)
            @open << control
          when :branch then close_branch(tag).branches << [tag, []]
          when :close
            close_branch(tag).closer = tag
            @open.pop
          else add(Code.new(tag))
          end
        end

        # `<%= javascript_tag do %>`
        def raw_block(tag)
          name = "the <%=#{tag.code.rstrip} %> block"
          control(tag, name) { nodes_until(NEVER, name, tag.from, decode: false, nested: true) }.tap { |control| control.raw = true }
        end

        # Everything a branch opened has to be closed when it ends.
        def close_branch(tag)
          control = @open.rindex { |node| node.is_a?(Control) }
          close_elements(@open.drop(control + 1), "<%#{tag.code.rstrip} %>", tag.from)
          @open.last
        end

        def read_element
          offset = @scanner.pos
          @scanner.getch
          name = scan(%r{[^\s/>]+})
          space = element_namespace(name)
          name = name.downcase if space == :html
          fail_at("<#{name}> is not a tag name ruby2html can write", offset) unless PureRuby::TAG_NAME.match?(name)
          glued_output(name, offset)

          first_tag = @next_tag
          notes = []
          attributes = attribute_items(notes)
          end_of_tag = scan(%r{/?>})
          fail_at("the <#{name}> tag has no >", offset) unless end_of_tag
          element = Element.new(name, attributes, [], offset, space, end_of_tag == '/>', notes, @tags[first_tag...@next_tag])
          add(element)
          read_content(element)
        end

        def read_content(element)
          name = element.name
          if element.html?
            return if Render::VOID_ELEMENTS.include?(name)

            raw = element.raw_text?
            if raw || ESCAPABLE_RAW_TEXT.include?(name)
              element.children = nodes_until(%r{</#{name}(?=[\s/>])}i, "<#{name}>", element.offset, decode: !raw)
              return scan(/[^>]*>/)
            end
          elsif element.self_closing
            return
          end
          @open << element
        end

        # `<option<%= ' selected' if x %>>` is an attribute, `<h<%= level %>>` a name.
        def glued_output(name, offset)
          tag = tag_here
          return if tag.nil? || !(tag.output? || tag.kind == :literal)

          text, = @code.literal(tag) if tag.output?
          fail_at("ERB inside a tag name (<#{name}<%=) can't be converted", offset) unless text&.match?(/\A(?:\s|\z)/)
        end

        def element_namespace(name)
          parent = @open.reverse_each.find { |node| node.is_a?(Element) }
          name = name.downcase
          return { 'svg' => :svg, 'math' => :math }.fetch(name, :html) if parent.html? || holds_html?(parent, name)

          parent.namespace
        end

        def holds_html?(parent, name)
          parent_name = parent.name.downcase
          return HTML_INTEGRATION.include?(parent_name) if parent.namespace == :svg
          return !%w[mglyph malignmark].include?(name) if MATH_TEXT.include?(parent_name)

          parent_name == 'annotation-xml' && parent.attributes.grep(Attribute).any? do |attribute|
            [attribute.name, attribute.value.to_a].all? { |nodes| nodes.all?(Text) } &&
              attribute.name.map(&:value).join.casecmp?('encoding') &&
              attribute.value.to_a.map(&:value).join.match?(%r{\A(?:text/html|application/xhtml\+xml)\z}i)
          end
        end

        def namespace
          element_namespace('')
        end

        def read_end_tag
          offset = @scanner.pos
          @scanner.pos += 2
          name = scan(%r{[^\s/>]+})
          fail_at("ERB inside a tag name (</#{name}<%) can't be converted", offset) if tag_here
          fail_at("the </#{name}> tag has no >", offset) unless scan(/[^>]*>/)

          if Render::VOID_ELEMENTS.include?(name.downcase)
            # A browser ignores </img>, but reads </br> as <br>.
            fail_at('</br> is not an end tag: write <br>', offset) if name.casecmp?('br')
          else
            close(name, offset)
          end
        end

        def close(name, offset)
          index = opened_at(name) || no_start_tag(name, offset)
          close_elements(@open.drop(index + 1), "</#{name}>", offset)
          @open.pop.self_closing = false
        end

        # The index of the innermost open element of the name in this branch, a
        # `<name />` only when there is no other.
        def opened_at(name)
          self_closed = nil
          (@open.size - 1).downto(1) do |index|
            element = @open[index]
            break if element.is_a?(Control)
            next unless element.name.casecmp?(name)
            return index unless element.self_closing

            self_closed ||= index
          end
          self_closed
        end

        def no_start_tag(name, offset)
          outer = @open.drop(1).reverse_each.find { |node| node.is_a?(Element) && node.name.casecmp?(name) }
          fail_at("</#{name}> has no start tag", offset) unless outer

          fail_at("</#{name}> closes the <#{outer.name}> of line #{@source.line(outer.offset)} from inside a <% %> block: " \
                  'markup has to open and close in the same branch', offset)
        end

        # Ends elements without an end tag, innermost last, because of +ending+.
        def close_elements(elements, ending, offset)
          followers = []
          elements.reverse_each do |element|
            unless element.self_closing || (element.html? && ENDED_BY.key?(element.name))
              fail_at("<#{element.name}> is still open at #{ending} on line #{@source.line(offset)}", element.offset)
            end
            @open.pop
            warn_self_closed(element) if element.html? && element.self_closing
            element.end_implied = !element.self_closing
            release_followers(element, followers)
          end
          children_of(@open.last).concat(followers.reverse)
        end

        def warn_self_closed(element)
          name = element.name
          @warnings << "line #{@source.line(element.offset)}: <#{name} /> is converted to an empty <#{name}>; " \
                       "browsers ignore the slash and put what follows inside the <#{name}>"
        end

        # An element without an end tag ended where the first child that can't
        # be in it starts: `<li>A<li>B` are siblings. `<br/>`-style tags of
        # other elements (`<i class="icon" />`) ended at once.
        #
        # +followers+: what came out of the last child, so is in the element as
        # well, the last first. Moves there what comes out of the element. One
        # list for all, because 10,000 <li> are 10,000 in one another here.
        def release_followers(element, followers)
          children = element.children
          return move(children, 0, followers) if element.self_closing

          enders = ENDED_BY.fetch(element.name)
          split = children.index { |child| child.is_a?(Element) && enders.include?(child.name) }
          unless split
            children.concat(followers.reverse)
            followers.clear
            split = children.index { |child| child.is_a?(Element) && enders.include?(child.name) }
          end
          hidden = children.first(split || children.size).find { |child| child.is_a?(Control) && ends?(child, enders) }
          fail_at("add the missing </#{element.name}>: a <% %> block inside it starts the next one", element.offset) if hidden
          move(children, split, followers) if split
        end

        def move(children, from, followers)
          followers.concat(children.slice!(from..).reverse)
        end

        def ends?(control, enders)
          control.branches.any? do |_, nodes|
            nodes.any? { |node| node.is_a?(Control) ? ends?(node, enders) : node.is_a?(Element) && enders.include?(node.name) }
          end
        end

        def children_of(node)
          node.is_a?(Control) ? node.branches.last.last : node.children
        end

        def add(node)
          children_of(@open.last) << node
        end

        def add_text(text)
          last = children_of(@open.last).last
          last.is_a?(Text) ? last.value << text : add(Text.new(+text))
        end

        def comment
          offset = @scanner.pos
          return Comment.new([]) if scan(/<!--(?:-?)>/)

          @scanner.pos += 4
          nodes = nodes_until(/--!?>/, 'the comment', offset, decode: false)
          scan(/--!?>/)
          Comment.new(nodes)
        end

        def read_cdata
          offset = @scanner.pos
          text = scan(/<!\[CDATA\[.*?\]\]>/m)
          fail_at('the CDATA section is not closed, or has ERB in it', offset) unless text&.end_with?(']]>')
          add_text(text[9..-4])
        end

        def declaration
          offset = @scanner.pos
          html = scan(/<[^>]*>/)
          fail_at('the declaration is not closed, or has ERB in it', offset) unless html&.end_with?('>')
          html.match?(/\A<!doctype\s+html\s*>\z/i) ? Doctype.new : Markup.new(html)
        end

        # --- attributes ---

        # Reads up to the end of the tag, or of the ERB block when +nested+.
        def attribute_items(notes, nested: false)
          items = []
          loop do
            next if scan(/\s+/)
            break if @scanner.eos?

            if (tag = tag_here)
              role = @code.role(tag)
              if role == :branch || role == :close
                break if nested

                fail_at("<%#{tag.code.rstrip} %> inside a tag belongs to a block outside of it")
              end
              items.concat(attribute_tag(tag, role, notes, nested))
            elsif @scanner.match?(%r{/?>}) then break
            elsif !scan(%r{/}) then items << attribute
            end
          end
          items
        end

        def attribute_tag(tag, role, notes, nested)
          return [attribute] if tag.output? && role == :none && glued_to_name?(tag)

          take_tag
          return [choice(tag, 'the tag') { attribute_items(notes, nested: true) }] if role == :open
          return printed_attributes(tag) if tag.output?

          fail_at('<%% inside a tag can\'t be converted', tag.from) if tag.kind == :literal
          fail_at('a statement in a branch inside a tag can\'t be converted: move it above the tag', tag.from) if nested && tag.ruby?
          notes << tag
          []
        end

        # `<%= name %>="x"`
        def glued_to_name?(tag)
          @source.slice(tag.to, tag.to + 1).match?(%r{\A[^\s/>]}) && @tags[@next_tag + 1]&.from != tag.to && !@code.literal(tag)
        end

        # `<%= 'checked' if x %>` and `<%= tag.attributes(id: 1) %>`
        def printed_attributes(tag)
          text, keyword, condition = @code.literal(tag)
          if text then attributes = attributes_in(text, tag)
          else
            code, keyword, condition, names = @code.tag_attributes(tag)
            unless code
              fail_at('<%= %> prints attributes the converter can\'t see: write them as name="<%= value %>" or with ' \
                      'tag.attributes', tag.from)
            end
            attributes = [Spread.new(code, names, tag)]
          end
          keyword ? [Choice.new([[keyword, condition, attributes]], tag.from, [tag])] : attributes
        end

        def attributes_in(text, tag)
          attributes = Parser.new(Source.new(text), [], @code).parse_attributes
          attributes.each { |attribute| attribute.offset = tag.from }
        rescue Error => e
          fail_at("#{text.inspect} can't be read as attributes: #{e.reason}", tag.from)
        end

        def attribute
          offset = @scanner.pos
          name = []
          until @scanner.eos?
            if (tag = tag_here)
              break unless tag.output? && @code.role(tag) == :none
              break if !name.empty? && @code.spaced?(tag) # `checked<%= ' disabled' if x %>`: the next attribute

              name << Code.new(take_tag)
            elsif (text = scan(name.empty? ? %r{=?[^\s/>=]*} : %r{[^\s/>=]+})) then name << Text.new(text)
            else break
            end
          end
          Attribute.new(name, scan(/\s*=\s*/) && attribute_value(offset), offset)
        end

        def attribute_value(offset)
          quote = scan(/["']/)
          value = nodes_until(quote ? /#{quote}/ : /[\s>]|\z/, 'the attribute value', offset, decode: true, choices: true)
          scan(/["']/) if quote
          value
        end

        # --- text with ERB in it ---

        # Text and tags up to +stop+, or to the end of the ERB block when
        # +nested+. Control flow becomes a Choice where a value is needed.
        def nodes_until(stop, where, offset, decode:, choices: false, nested: false)
          nodes = []
          loop do
            if (tag = tag_here)
              role = @code.role(tag)
              if role == :branch || role == :close
                break if nested

                fail_at("<%#{tag.code.rstrip} %> inside #{where} belongs to a block outside of it")
              end
              nodes << inner_tag(take_tag, role, where, choices) { nodes_until(stop, where, offset, decode:, choices:, nested: true) }
            else
              fail_at("#{where} is never closed", offset) if @scanner.eos?

              found = @scanner.check_until(stop)
              to = found ? @scanner.pos + found.bytesize - @scanner.matched_size : limit + 1
              text = @source.slice(@scanner.pos, [to, limit].min)
              @scanner.pos += text.bytesize
              nodes << Text.new(decode ? Entities.decode(text, attribute: choices) : text) unless text.empty?
              break if to <= limit
            end
          end
          nodes
        end

        def inner_tag(tag, role, where, choices, &)
          if role == :open
            choices ? choice(tag, where, &) : control(tag, where, &)
          elsif tag.kind == :literal then Text.new(literal_text(tag))
          elsif choices && tag.kind == :code
            fail_at("a statement inside #{where} can't be converted: move it above the tag", tag.from)
          else Code.new(tag)
          end
        end

        def control(opener, where)
          branches = [[opener, yield]]
          loop do
            tag = tag_here || fail_at("<%#{opener.code.rstrip} %> has to end inside #{where}", opener.from)
            take_tag
            return Control.new(branches, tag) if @code.role(tag) == :close

            branches << [tag, yield]
          end
        end

        def choice(opener, where, &)
          first_tag = @next_tag - 1
          cases = control(opener, where, &).branches.map do |tag, items|
            keyword, condition = @code.condition(tag)
            unless keyword || tag.code.strip == 'else'
              fail_at("only if, unless, elsif and else can be converted inside #{where}: build the value first", tag.from)
            end
            [keyword, condition, items]
          end
          Choice.new(cases, opener.from, @tags[first_tag...@next_tag])
        end

        # --- scanning ---

        def tag_here
          tag = @tags[@next_tag]
          tag if tag && tag.from == @scanner.pos
        end

        def take_tag
          tag = @tags[@next_tag]
          @next_tag += 1
          @scanner.pos = tag.to
          tag
        end

        def limit
          @tags[@next_tag]&.from || @source.text.bytesize
        end

        def tag_after?(texts)
          @next_tag < @tags.size && texts.include?(@source.slice(@scanner.pos, [limit, @scanner.pos + 3].min))
        end

        # Like StringScanner#scan, but stops where an ERB tag starts. nil when
        # there is nothing to scan.
        def scan(regexp)
          text = @scanner.check(regexp)
          return if text.nil?

          text = @source.slice(@scanner.pos, limit) if @scanner.pos + text.bytesize > limit
          return if text.empty?

          @scanner.pos += text.bytesize
          text
        end

        def literal_text(tag)
          "<%#{tag.code}#{'-' if @source.slice(tag.code_to, tag.code_to + 1) == '-'}%>"
        end

        def fail_at(message, offset = @scanner.pos)
          raise @source.error(message, offset)
        end
    end
  end
end
