# frozen_string_literal: true

require 'find'
require 'pathname'

module Ruby2html
  class Linter
    # The files below some paths: which of them have ruby2html code, and what
    # only shows across files (component base classes, registered helpers). That
    # is looked up in the whole app around them, so that a file gets the same
    # offenses alone, in an editor or a pre-commit hook, as in a run over the app.
    # Files are matched as bytes first and parsed only when they can matter.
    class Project
      COMPONENT = /Ruby2html::Component\b/n
      # A renderer block. (A miss would only skip a file, so match generously.)
      RENDERER_BLOCK = /\bhtml\b[ \t]*(?:\(|\{|do\b)|\bRender\b\s*\.\s*new\b/n
      REGISTRATION = /\bregister_output_helper\b/n
      # Not tied to the start of a line, which makes it seven times slower; what
      # it finds in a comment does no harm (see index_components).
      DECLARATION = /\b(?:class|module)[ \t]+(?:::)?(?:\w+::)*(\w+)(?:[ \t]*<[ \t]*(?:::)?(?:\w+::)*(\w+))?/n

      attr_reader :types, :output_helpers

      def initialize(paths)
        # Other files than Ruby's are left out, so a list of changed files will do.
        @files = paths.flat_map { |path| File.directory?(path) ? ruby_files(path) : [path] }.uniq.select { |path| path.end_with?('.rb') }
        around = directories_around(paths)
        @types = TypeIndex.new
        @output_helpers = []
        @relevant = Set.new
        @declaring = Hash.new { |files, name| files[name] = Set.new }
        @subclassing = Hash.new { |files, name| files[name] = Set.new }
        others = (around - paths).flat_map { |directory| ruby_files(directory) }.reject { |path| Linter.template?(path) }
        (@files | others).each { |path| scan(path) }
        # The usual place of register_output_helper is an initializer.
        configs = around.map { |directory| File.join(File.dirname(directory), 'config') }
        ['config', *configs].uniq { |directory| File.expand_path(directory) }.each do |directory|
          ruby_files(directory).each { |path| read_registrations(path) } if File.directory?(directory)
        end
        index_components if @components
      end

      def read(path)
        File.read(path, encoding: 'BOM|UTF-8')
      end

      # The files to lint, in path order.
      def files
        @files.select { |path| @relevant.include?(path) }
      end

      def size
        @files.size
      end

      private
        # The app directory of every path (an engine or a package has its own) and
        # the one here; in a project without any, all of it.
        def directories_around(paths)
          directories = paths.filter_map do |path|
            Pathname(path).ascend.find { |parent| app_directory?(parent) }&.to_s
          end
          directories << 'app' if File.directory?('app')
          directories << '.' if directories.empty? && File.file?('Gemfile')
          directories.uniq { |directory| File.expand_path(directory) }
        end

        # `/home/app` is not one.
        def app_directory?(path)
          path.basename.to_s == 'app' && %w[views components].any? { |name| path.join(name).directory? }
        end

        def ruby_files(directory)
          files = []
          # Find doesn't follow symbolic links, so it starts below +directory+, which may be one.
          entries = Dir.children(directory, encoding: Encoding::UTF_8).sort.map { |name| File.join(directory, name) }
          Find.find(*entries, ignore_error: false) do |path|
            name = File.basename(path)
            if name.start_with?('.') || SKIPPED_DIRECTORIES.include?(name)
              Find.prune
            elsif name.end_with?('.rb') && File.file?(path)
              files << path.delete_prefix('./')
            end
          end
          files
        end

        def scan(path)
          bytes = File.binread(path)
          return @relevant << path if Linter.template?(path)

          @relevant << path if RENDERER_BLOCK.match?(bytes)
          if COMPONENT.match?(bytes)
            @components = true
            @relevant << path
          end
          read_registrations(path, bytes)
          bytes.scan(DECLARATION) do |name, superclass|
            @declaring[name] << path
            @subclassing[superclass] << path if superclass
          end
        end

        # From the subclasses of a `Component` to theirs, and so on, then the
        # modules they mix in. Matched by the last part of the name, so this may
        # parse too much; TypeIndex resolves the names exactly.
        def index_components
          parsed = Set.new
          names = ['Component']
          until names.empty?
            files = @subclassing.fetch(names.shift, []).reject { |path| parsed.include?(path) }
            files.each { |path| index(path, parsed) }
            names.concat(files.flat_map { |path| subclasses_in(path) })
          end
          loop do
            files = @types.missing_mixins.flat_map { |name| @declaring.fetch(name, []).to_a }.uniq.reject { |path| parsed.include?(path) }
            break if files.empty?

            files.each { |path| index(path, parsed) }
          end
        end

        def index(path, parsed)
          parsed << path
          @types.add(Prism.parse(read(path)).value)
          @relevant << path
        end

        def subclasses_in(path)
          File.binread(path).scan(DECLARATION).filter_map { |name, superclass| name if superclass }
        end

        def read_registrations(path, bytes = File.binread(path))
          return unless REGISTRATION.match?(bytes)

          registrations(Prism.parse(read(path)).value) do |argument|
            @output_helpers << argument.unescaped.to_sym if argument.is_a?(Prism::SymbolNode) || argument.is_a?(Prism::StringNode)
          end
        end

        def registrations(node, &block)
          node.arguments&.arguments&.each(&block) if node.is_a?(Prism::CallNode) && node.name == :register_output_helper
          node.compact_child_nodes.each { |child| registrations(child, &block) }
        end
    end
  end
end
