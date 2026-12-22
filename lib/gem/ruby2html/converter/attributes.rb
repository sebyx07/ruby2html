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
      # Where nothing but the separation of the items matters
      COLLAPSED = %w[class style d points srcset sizes viewbox].freeze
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

      def initialize(source, code, html:)
        @source = source
        @code = code
        @html = html
      end

      # What to pass to the tag method for the items an element has.
      def arguments(items)
        entries = entries(items)
        # Unknown keywords could hold a `data:` of their own, which would
        # replace the whole hash, and any other name: a browser keeps the first
        # attribute of a name, a call the last.
        return in_reverse(entries).map { |name, value| argument(name, value) } if entries.any? { |entry| unknown?(entry) }

        groups = {}
        entries.each_with_object([]) do |(name, value), arguments|
          group = name.is_a?(String) && name[GROUPED, 1]
          if !group || entries.any? { |other, _| other == group } then arguments << argument(name, value)
          else
            arguments << Literal::Pair.new("#{group}:", groups[group] = Literal::Group.new([])) unless groups.key?(group)
            groups[group].items << argument(name[GROUPED, 2].tr('-', '_'), value)
          end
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
        # [name, value] for each attribute; the name is a String, a
        # Literal::Text for one with ERB in it, or nil for Keywords.
        def entries(items)
          entries = []
          items.each do |item|
            case item
            when Choice then entries.concat(choice(item, entries))
            when Spread then entries << [nil, Keywords.new(item.code)]
            else
              name = name(item)
              entries << [name, value(item)] unless set?(entries, name, item.offset)
            end
          end
          entries
        end

        def unknown?(entry)
          entry.last.is_a?(Keywords) && entry.last.names.nil?
        end

        def in_reverse(entries)
          entries.slice_when { |a, b| unknown?(a) || unknown?(b) }.to_a.reverse.flatten(1)
        end

        # Of two attributes with one name, a browser keeps the first.
        def set?(entries, name, offset)
          same = entries.select { |other, value| other == name || (value.is_a?(Keywords) && value.names&.include?(name)) }
          return false if same.empty?
          return true if same.none? { |_, value| value.is_a?(Conditional) || value.is_a?(Keywords) }

          raise @source.error("the attribute #{name} is set twice, the first time on a condition", offset)
        end

        def choice(choice, before)
          cases = choice.cases.map do |keyword, condition, items|
            [keyword, condition, entries(items).reject { |name, _| name.is_a?(String) && set?(before, name, choice.offset) }]
          end
          entries = cases.flat_map(&:last)
          names = entries.map(&:first).uniq
          return [] if entries.empty?

          if names.size == 1 && names.first
            values = cases.map { |keyword, condition, (entry)| [keyword, condition, entry ? entry.last.inline : 'nil'] }
            return [[names.first, Conditional.new("(#{Attributes.conditional(values)})")]]
          end

          hashes = cases.map { |keyword, condition, inner| [keyword, condition, hash(inner)] }
          hashes << [nil, nil, '{}'] if hashes.last.first
          names = names.grep(String) if entries.none? { |entry| unknown?(entry) }
          [[nil, Keywords.new("**(#{Attributes.conditional(hashes)})", names.include?(nil) ? nil : names)]]
        end

        def hash(entries)
          entries.empty? ? '{}' : "{ #{entries.map { |name, value| argument(name, value).inline }.join(', ')} }"
        end

        def argument(name, value)
          return value if value.is_a?(Keywords)

          key = name.is_a?(String) ? Literal.symbol_key(name) : "#{name.inline}:"
          Literal::Pair.new(key, value)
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
          nodes = collapse(nodes) if COLLAPSED.include?(name)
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

        def collapse(nodes)
          nodes = nodes.map { |node| node.is_a?(Text) ? Text.new(node.value.gsub(/\s+/, ' ')) : node }
          nodes.first.value = nodes.first.value.lstrip if nodes.first.is_a?(Text)
          nodes.last.value = nodes.last.value.rstrip if nodes.last.is_a?(Text)
          nodes.reject { |node| node.is_a?(Text) && node.value.empty? }
        end
    end
  end
end
