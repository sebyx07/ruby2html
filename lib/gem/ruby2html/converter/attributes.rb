# frozen_string_literal: true

require_relative 'nodes'

module Ruby2html
  class Converter
    # Keyword arguments for a list of attributes.
    #
    # data-* and aria-* become nested hashes. An attribute that is there on a
    # condition gets a value that is nil otherwise; several on one condition
    # become a splat.
    class Attributes
      # Where nothing but the separation of the items matters, in style outside
      # of its strings.
      COLLAPSED = %w[class style d points srcset sizes viewbox].freeze
      CSS_STRING = /"[^"]*"|'[^']*'/
      GROUPED = /\A(data|aria)-([^_]+)\z/

      # A value that may be nil
      Conditional = Class.new(Literal::Value)

      # Keywords that aren't one attribute: `**(condition ? { ... } : {})`, or
      # the arguments of tag.attributes. +names+ is nil where they are unknown.
      Keywords = Struct.new(:code, :names) do
        alias_method :inline, :code

        def wrapped(_width)
          code
        end
      end

      # An argument to be. +name+ is a String, a Literal::Text for one with ERB
      # in it, or nil for Keywords. +effect+: see RubyCode#effect.
      # +sure+: whether it is written in any case, whatever its code gives.
      Entry = Struct.new(:name, :value, :effect, :sure) do
        # `data` for data-user-id
        def group
          name[GROUPED, 1] if name.is_a?(String)
        end

        def keywords?
          value.is_a?(Keywords)
        end

        def unknown?
          keywords? && value.names.nil?
        end
      end

      def initialize(source, code, html:)
        @source = source
        @code = code
        @html = html
      end

      # What to pass to the tag method for the items an element has.
      def arguments(items)
        entries = entries(items)
        entries = unknown_first(entries, items) if entries.any?(&:unknown?)
        check_names(entries, items)
        groups = groups(entries)
        entries.each_with_object([]) do |entry, arguments|
          group = groups[entry.group]
          next arguments << argument(entry) unless group

          arguments << Literal::Pair.new("#{entry.group}:", Literal::Group.new(group)) if group.empty?
          group << argument(entry, entry.name[GROUPED, 2].tr('-', '_'))
        end
      end

      # `x if y` and its longer forms for values of [keyword, condition, code].
      # A missing branch is nil.
      def self.conditional(cases)
        (keyword, condition, code), (other_keyword, _, other) = cases
        return "#{code} #{keyword} #{condition}" if cases.size == 1
        if cases.size == 2 && other_keyword.nil?
          code, other = [code, other].map { |value| value.include?(' ? ') ? "(#{value})" : value }
          code, other = other, code if keyword == 'unless'
          return "#{condition} ? #{code} : #{other}"
        end

        branches = cases.map { |word, test, value| word ? "#{word} #{test} then #{value}" : "else #{value}" }
        "#{branches.join(' ')} end"
      end

      private
        def entries(items)
          seen = {} # name => whether it is set for sure
          items.each_with_object([]) do |item, entries|
            case item
            when Choice
              entry = choice(item, seen)
              next unless entry

              (entry.keywords? ? entry.value.names.to_a : [entry.name]).each { |name| seen[name] ||= false }
              entries << entry
            when Spread then entries << Entry.new(nil, Keywords.new(item.code, item.names), @code.effect([item.tag]))
            else
              name = name(item)
              effect = @code.effect(tags_in(item))
              next left_out(effect, item.offset) if set?(seen, name, item.offset)

              entries << Entry.new(name, value(item), effect, name.is_a?(String) && sure?(item))
              seen[name] = true
            end
          end
        end

        # A value that is all code may be nil: no attribute in ruby2html, though
        # an empty one in ERB.
        def sure?(attribute)
          nodes = attribute.value.to_a
          nodes.empty? || nodes.any? { |node| node.is_a?(Text) && !node.value.strip.empty? }
        end

        def tags_in(attribute)
          [*attribute.name, *attribute.value].flat_map do |node|
            case node
            when Code then [node.tag]
            when Choice then node.tags
            else []
            end
          end
        end

        # A browser keeps the first attribute of a name, a call the last. So
        # attributes the code doesn't show go in front of those of the tag: right
        # as long as these come first in the tag and are there in any case. In a
        # `data:` of the others there may be any data-*.
        def unknown_first(entries, items)
          return entries if entries.one?

          *others, unknown = entries
          unless unknown.unknown? && others.all? { |entry| entry.sure && !entry.group && !%w[data aria].include?(entry.name) }
            raise @source.error('tag.attributes may set an attribute of the tag as well: give it all of them', offset_of_keywords(items))
          end
          return [unknown, *others] unless @code.ordered?(unknown.effect, others.map(&:effect).max)

          raise @source.error('the attributes have to change places, which their values may notice: assign them to variables above the tag',
                              offset_of_keywords(items))
        end

        # tag.attributes leaves out what is nil or false, and then a browser
        # takes the next attribute of the name.
        def check_names(entries, items)
          keywords = entries.select(&:keywords?).reject(&:unknown?)
          return if keywords.empty?

          count = entries.flat_map { |entry| entry.keywords? ? entry.value.names.to_a.uniq : [entry.name] }.tally
          twice = keywords.flat_map { |entry| entry.value.names }.find { |name| count[name] > 1 }
          return unless twice

          raise @source.error("the attribute #{twice} is in the tag twice, once from tag.attributes: a browser takes the first that is there, " \
                              'so leave one out', offset_of_keywords(items))
        end

        def offset_of_keywords(items)
          item = items.find { |other| !other.is_a?(Attribute) }
          item.is_a?(Spread) ? item.tag.from : item.offset
        end

        # The groups (data, aria) to write as one hash, each with an Array for
        # its arguments. That is where its first attribute is, so the others
        # have to pass what is between.
        def groups(entries)
          names = entries.flat_map { |entry| entry.keywords? ? entry.value.names.to_a : [entry.name] }.to_set
          %w[data aria].filter_map do |group|
            next if names.include?(group)

            between = nil # the effect of what they would have to pass
            stays = entries.any? do |entry|
              if entry.group == group
                blocked = !between.nil? && @code.ordered?(between, entry.effect)
                between ||= 0
                blocked
              else
                between &&= [between, entry.effect].max
                false
              end
            end
            [group, []] unless stays
          end.to_h
        end

        # Of two attributes with one name, a browser keeps the first.
        def set?(seen, name, offset)
          seen.fetch(name) { return false } ||
            raise(@source.error("the attribute #{name} is set twice, the first time on a condition", offset))
        end

        # ERB runs the code of attributes a browser ignores.
        def left_out(effect, offset)
          return unless @code.ordered?(effect, 1)

          raise @source.error('code that changes something is in attributes that are left out: move it above the tag', offset)
        end

        # One Entry for all, nil when there is nothing left of them.
        def choice(choice, seen)
          cases = choice.cases.map do |keyword, condition, items|
            ignored, entries = entries(items).partition { |entry| entry.name.is_a?(String) && set?(seen, entry.name, choice.offset) }
            ignored.each { |entry| left_out(entry.effect, choice.offset) }
            [keyword, condition, entries]
          end
          entries = cases.flat_map(&:last)
          effect = @code.effect(choice.tags)
          return left_out(effect, choice.offset) if entries.empty?

          names = entries.map(&:name).uniq
          if names.size == 1 && names.first
            values = cases.map { |keyword, condition, (entry)| [keyword, condition, entry ? entry.value.inline : 'nil'] }
            return Entry.new(names.first, Conditional.new("(#{Attributes.conditional(values)})"), effect)
          end

          hashes = cases.map { |keyword, condition, inner| [keyword, condition, hash(inner)] }
          hashes << [nil, nil, '{}'] if hashes.last.first
          names = entries.flat_map { |entry| entry.keywords? ? entry.value.names || [nil] : [entry.name] }
          Entry.new(nil, Keywords.new("**(#{Attributes.conditional(hashes)})", names.include?(nil) ? nil : names.grep(String)), effect)
        end

        def hash(entries)
          entries.empty? ? '{}' : "{ #{entries.map { |entry| argument(entry).inline }.join(', ')} }"
        end

        def argument(entry, name = entry.name)
          return entry.value if entry.keywords?

          key = name.is_a?(String) ? Literal.symbol_key(name) : "#{name.inline}:"
          Literal::Pair.new(key, entry.value)
        end

        def name(attribute)
          if attribute.name.all?(Text)
            name = attribute.name.map(&:value).join
            name = name.downcase if @html
            return name unless name.empty? || name.match?(PureRuby::INVALID_ATTRIBUTE_NAME)

            raise @source.error("#{name.inspect} is not an attribute name ruby2html can write", attribute.offset)
          end

          Literal::Text.new(attribute.name.map { |node| node.is_a?(Text) ? node.value : Literal::Value.new(@code.value(node.tag, bare: true)) })
        end

        def value(attribute)
          name = attribute.name.all?(Text) ? attribute.name.map(&:value).join.downcase : ''
          nodes = attribute.value
          return Literal::Value.new(words?(name) ? "''" : 'true') if nodes.nil?

          nodes = nodes.reject { |node| node.is_a?(Code) && !node.tag.ruby? }
          nodes = collapse(nodes, name) if COLLAPSED.include?(name)
          list = tokens(nodes) if name == 'class'
          return list if list

          only = nodes.first if nodes.size == 1
          case only
          when Code then Literal::Value.new(lone_value(only.tag, name))
          when Choice then Literal::Value.new("(#{value_choice(only)})")
          else
            word = literal_word(only, name)
            word ? Literal::Value.new(word) : Literal::Text.new(string_parts(nodes))
          end
        end

        # Whether ruby2html writes true and false as words for the attribute.
        def words?(name)
          PureRuby::STRING_BOOLEAN.match?(name)
        end

        # `value="<%= x? %>"` is the word true; `value: true` is no value.
        def lone_value(tag, name)
          code = @code.value(tag)
          return code if words?(name) || !@code.boolean?(tag)

          code.match?(/\A[\w.@]+\?\z/) ? "#{code}.to_s" : "(#{code}).to_s"
        end

        # `['btn', ('active' if x)]` for a class with conditions in it, as long
        # as each part is a token of its own.
        def tokens(nodes)
          return if nodes.all?(Text) || nodes.none? { |node| node.is_a?(Choice) || (node.is_a?(Code) && conditional_tokens?(node.tag)) }
          return unless nodes.each_cons(2).all? { |a, b| a.is_a?(Text) ? a.value.end_with?(' ') : b.is_a?(Text) && b.value.start_with?(' ') }

          items = nodes.flat_map do |node|
            case node
            when Text then Literal.string(node.value.strip) unless node.value.strip.empty?
            when Code then @code.tokens(node.tag) || @code.value(node.tag)
            else "(#{value_choice(node)})"
            end
          end.compact
          return Literal::Value.new(items.first) if items.size == 1 && !items.first.start_with?('*')

          Literal::List.new(items.map { |item| Literal::Value.new(item) })
        end

        def conditional_tokens?(tag)
          @code.conditional?(tag) || @code.tokens(tag)
        end

        # `1` and `false` instead of `'1'` and `'false'` where that writes the same.
        def literal_word(node, name)
          return unless node.is_a?(Text)

          node.value if node.value.match?(/\A(?:0|[1-9]\d{0,8})\z/) || (words?(name) && %w[true false].include?(node.value))
        end

        def string_parts(nodes)
          nodes.map do |node|
            case node
            when Text then node.value
            when Code then Literal::Value.new(@code.value(node.tag, bare: true))
            else Literal::Value.new(value_choice(node))
            end
          end
        end

        def value_choice(choice)
          Attributes.conditional(choice.cases.map do |keyword, condition, nodes|
            nodes = nodes.reject { |node| node.is_a?(Code) && !node.tag.ruby? }
            only = nodes.first if nodes.size == 1
            code =
              case only
              when Code then @code.value(only.tag)
              when Choice then "(#{value_choice(only)})"
              else Literal::Text.new(string_parts(nodes)).inline
              end
            [keyword, condition, code]
          end)
        end

        # Whether each CSS string ends in the text it starts in.
        def whole_strings?(css)
          !css.include?('\\') && !css.gsub(CSS_STRING, '').match?(/["']/)
        end

        def collapse(nodes, name)
          return nodes if name == 'style' && nodes.any? { |node| node.is_a?(Text) && !whole_strings?(node.value) }

          spaces = name == 'style' ? /#{CSS_STRING}|\s+/o : /\s+/
          nodes = nodes.map do |node|
            node.is_a?(Text) ? Text.new(node.value.gsub(spaces) { |match| match.match?(/\A\s/) ? ' ' : match }) : node
          end
          nodes.first.value = nodes.first.value.lstrip if nodes.first.is_a?(Text)
          nodes.last.value = nodes.last.value.rstrip if nodes.last.is_a?(Text)
          nodes.reject { |node| node.is_a?(Text) && node.value.empty? }
        end
    end
  end
end
