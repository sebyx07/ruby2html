# frozen_string_literal: true

module Ruby2html
  class Linter
    # The classes and modules of the parsed files, by full name: enough to tell
    # whether a class is a Ruby2html::Component and which methods it declares
    # (a component method named like a tag wins over the tag).
    class TypeIndex
      COMPONENT = 'Ruby2html::Component'

      # +parents+ and +mixins+: lists of candidate full names, innermost
      # namespace first. +opaque+: mixes in something that isn't a constant.
      Type = Struct.new(:name, :parents, :mixins, :declared, :opaque)

      # +UI::Card+ for a constant node, nil for anything dynamic.
      def self.constant_name(node)
        case node
        when Prism::ConstantReadNode then node.name.to_s
        when Prism::ConstantPathNode
          return node.location.slice.delete_prefix('::') if node.parent.nil?

          parent = constant_name(node.parent)
          parent && "#{parent}::#{node.location.slice[/\w+\z/]}"
        end
      end

      def initialize
        @types = {}
      end

      def add(node, namespace = nil)
        case node
        when Prism::ClassNode, Prism::ModuleNode
          type = declare(node, namespace)
          add(node.body, type.name) if node.body
        else
          node.compact_child_nodes.each { |child| add(child, namespace) }
        end
      end

      def [](name)
        @types[name]
      end

      # `Class.new(Ruby2html::Component) { ... }`
      def anonymous(superclass, body, namespace)
        read_body(Type.new(nil, [candidates(superclass, namespace)], [], Set.new, false), body, namespace)
      end

      def self.qualify(node, namespace)
        written = node.constant_path.location.slice
        name = constant_name(node.constant_path) || written
        namespace && !written.start_with?('::') ? "#{namespace}::#{name}" : name
      end

      def component?(type)
        ancestors(type).any? { |ancestor| ancestor == COMPONENT }
      end

      # Every method name +type+ declares, inherits or mixes in, as far as the
      # sources show it.
      def declared(type)
        lineage(type).each_with_object(Set.new) { |ancestor, names| names.merge(ancestor.declared) if ancestor.is_a?(Type) }
      end

      # Does it mix in or inherit something no source was seen for?
      def opaque?(type)
        lineage(type).any? { |ancestor| ancestor.is_a?(Type) ? ancestor.opaque : !ancestor.start_with?('Ruby2html::') }
      end

      # The modules a component uses that are not indexed yet (last name part).
      def missing_mixins
        @types.each_value.select { |type| component?(type) }.flat_map do |type|
          lineage(type).grep(String).map { |name| name[/\w+\z/] }
        end
      end

      private
        def declare(node, namespace)
          name = TypeIndex.qualify(node, namespace)
          type = @types[name] ||= Type.new(name, [], [], Set.new, false)
          type.parents |= [candidates(node.superclass, namespace)] if node.is_a?(Prism::ClassNode) && node.superclass
          read_body(type, node.body, name)
        end

        # Methods, and every name a class-level macro is given (attr_reader,
        # delegate, renders_one, option, ...): it may well define a method.
        def read_body(type, body, namespace)
          return type unless body.is_a?(Prism::StatementsNode)

          body.body.each { |statement| read_statement(type, statement, namespace) }
          type
        end

        def read_statement(type, node, namespace)
          case node
          when Prism::DefNode then type.declared << node.name if node.receiver.nil?
          when Prism::AliasMethodNode then type.declared << node.new_name.unescaped.to_sym if node.new_name.is_a?(Prism::SymbolNode)
          when Prism::CallNode
            arguments = node.arguments&.arguments || []
            return read_mixins(type, arguments, namespace) if %i[include prepend].include?(node.name) && node.receiver.nil?

            arguments.each do |argument|
              case argument
              when Prism::SymbolNode, Prism::StringNode then type.declared << argument.unescaped.to_sym
              when Prism::DefNode, Prism::CallNode then read_statement(type, argument, namespace)
              end
            end
          end
        end

        def read_mixins(type, arguments, namespace)
          arguments.each do |argument|
            if TypeIndex.constant_name(argument)
              type.mixins |= [candidates(argument, namespace)]
            elsif !argument.location.slice.end_with?('url_helpers') # they are all named *_path and *_url
              type.opaque = true
            end
          end
        end

        # Lexical lookup: Card in UI::Forms is UI::Forms::Card, UI::Card or Card.
        def candidates(node, namespace)
          name = TypeIndex.constant_name(node)
          return [] unless name
          return [name] if node.location.slice.start_with?('::')

          scopes = namespace.to_s.split('::')
          scopes.size.downto(0).map { |size| [*scopes.first(size), name].join('::') }
        end

        # Superclasses only, as names; the unknown ones included.
        def ancestors(type, seen = [])
          return seen if type.nil? || seen.include?(type.name)

          seen << type.name if type.name
          type.parents.each do |names|
            name = resolve(names)
            @types[name] ? ancestors(@types[name], seen) : seen << name
          end
          seen
        end

        # +type+, its ancestors and their mixins: a Type, or the name of one
        # that no source was seen for.
        def lineage(type, seen = [])
          return seen if type.nil? || seen.include?(type)

          seen << type
          (type.parents + type.mixins).each do |names|
            name = resolve(names)
            @types[name] ? lineage(@types[name], seen) : seen << name.to_s
          end
          seen
        end

        def resolve(names)
          names.find { |name| name == COMPONENT || @types.key?(name) } || names.last
        end
    end
  end
end
