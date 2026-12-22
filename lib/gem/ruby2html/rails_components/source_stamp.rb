# frozen_string_literal: true

module Ruby2html
  module RailsComponents
    class TemplateCompiler
      # Adds the attribute of SourceLocations to the tag calls of a template.
      # A call that TagFolder folds gets it there, as literal markup; any other
      # has it written into its arguments.
      class SourceStamp
        def initialize(path)
          @path = path
        end

        # +attributes+ of a tag call to fold, with the source.
        def add(node, attributes)
          tag?(node.name) ? SourceLocations.stamp(source(node), attributes) : attributes
        end

        # [insertions before the arguments' own edits, insertions after them],
        # each [offset, text], for a call that isn't folded.
        def insertions(node)
          return [[], []] unless tag?(node.name)

          arguments = node.arguments&.arguments || []
          if arguments.last.is_a?(Prism::KeywordHashNode)
            around_attributes(node, arguments.last.location)
          elsif arguments.empty?
            [[without_arguments(node)], []]
          else
            after_content(node, arguments.last)
          end
        end

        private
          # The line of the tag's name; the first is the wrapping method's.
          def source(node)
            "#{@path}:#{node.message_loc.start_line - 1}"
          end

          # plain, component, doctype and html_comment take no attributes.
          def tag?(name)
            Render.instance_method(name).arity.negative?
          end

          def attribute(node)
            "#{SourceLocations::ATTRIBUTE.name.dump}: #{source(node).dump}"
          end

          # div(**attrs) => div(**::Ruby2html::SourceLocations.stamp("...", **attrs)):
          # only the render knows whether the attributes have one.
          def around_attributes(node, location)
            call = "**::Ruby2html::SourceLocations.stamp(#{source(node).dump}, "
            [[[location.start_offset, call]], [[location.end_offset, ')']]]
          end

          # div(&block) => div("data-r2h-source": "...", &block)
          def without_arguments(node)
            separator = ', ' if node.block.is_a?(Prism::BlockArgumentNode)
            if node.opening_loc
              [node.opening_loc.end_offset, "#{attribute(node)}#{separator}"]
            elsif separator
              [node.block.location.start_offset, "#{attribute(node)}#{separator}"]
            else
              [node.message_loc.end_offset, "(#{attribute(node)})"]
            end
          end

          # br v 1 => br (v 1), "data-r2h-source": "..."
          def after_content(node, content)
            location = content.location
            return [[], [[location.end_offset, ", #{attribute(node)}"]]] if content.is_a?(Prism::SplatNode)

            [[[location.start_offset, '(']], [[location.end_offset, "), #{attribute(node)}"]]]
          end
      end
    end
  end
end
