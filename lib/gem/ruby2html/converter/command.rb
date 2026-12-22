# frozen_string_literal: true

require 'optparse'

module Ruby2html
  class Converter
    # `ruby2html convert`: see USAGE. Exit status 0: everything converted;
    # 1: a file failed, the others are done; 2: nothing was done (bad usage, a
    # file that doesn't exist).
    class Command
      USAGE = 'Usage: ruby2html convert FILE|DIR|-... [options]'
      # What Rails renders rather than the .html.rb file beside it
      PREFERRED = /\.(?:html|turbo_stream)(?:\+\w+)?\.erb\z/
      TEMPLATE = /(?:\.(?:html|turbo_stream)(?:\+\w+)?\.erb|\.html?|\A[^.]+\.erb)\z/
      Options = Struct.new(:output, :force, :help, keyword_init: true)

      def self.run(argv, stdin:, stdout:, stderr:)
        new(stdin, stdout, stderr).run(argv)
      end

      def initialize(stdin, stdout, stderr)
        @stdin = stdin
        @stdout = stdout
        @stderr = stderr
        @options = Options.new
        @converted = @failed = 0
        @written = {} # TargetFile#identity => the template
      end

      def run(argv)
        paths = parser.parse(argv)
        return help if @options.help

        missing = paths.reject { |path| path == '-' || File.exist?(path) }
        return usage_error("no such file or directory: #{missing.join(', ')}") if missing.any?

        output = output_for(paths)
        files = paths.flat_map { |path| File.directory?(path) ? templates(path) : [path] }.uniq { |path| full_name(path) }
        rivals = output == :stdout ? {} : rivals(files)
        files.each do |path|
          rival = rivals[path]
          next failure(path, "#{rival} is converted to #{target(rival)} as well: rename one of them") if rival

          convert(path, output, header: files.size > 1)
        end
        summary(output) unless output == :stdout && files.size == 1
        @failed.zero? ? 0 : 1
      rescue OptionParser::ParseError => e
        usage_error(e.message)
      end

      private
        def help
          @stdout.puts(parser.help)
          0
        end

        def usage_error(message)
          @stderr.puts("ruby2html convert: #{message}\n#{USAGE}")
          2
        end

        # Where the code goes: :stdout, :write or :check.
        def output_for(paths)
          raise OptionParser::MissingArgument, 'a file, a directory or - for stdin' if paths.empty?
          raise OptionParser::InvalidOption, '--force only makes sense with --write' if @options.force && @options.output != :write
          raise OptionParser::InvalidArgument, '- (stdin) can only be converted to stdout' if paths.include?('-') && @options.output == :write
          return @options.output if @options.output
          return :stdout if paths.size == 1 && !File.directory?(paths.first)

          raise OptionParser::MissingArgument, '--write, --check or --stdout for more than one file'
        end

        def templates(directory)
          Dir.glob('**/*.{erb,html,htm}', base: directory).sort.filter_map do |path|
            next if (path.split('/') & Linter::SKIPPED_DIRECTORIES).any? || !File.basename(path).match?(TEMPLATE)

            directory == '.' ? path : File.join(directory, path)
          end
        end

        # The same for `a.html` and `./a.html`, but not for a link to it.
        def full_name(path)
          path == '-' ? path : File.join(File.realpath(File.dirname(path)), File.basename(path))
        end

        # For each file that shares its target with others, one of them: a.html and a.htm.
        def rivals(files)
          same = files.select { |path| target(path) }.group_by { |path| target(full_name(path)) }.values
          same.reject(&:one?).flat_map { |paths| paths.zip(paths.rotate) }.to_h
        end

        def convert(path, output, header:)
          target = target(path)
          return failure(path, 'not an HTML template (.html.erb or .html)') unless target || path == '-'

          file = TargetFile.new(target) if output == :write
          obstacle = obstacle(file, target) if file
          return failure(path, obstacle) if obstacle

          converter = converter(path)
          code = converter.convert
          file&.write(code, force: @options.force)
          @written[file.identity] = path if file
        rescue SystemCallError => e
          failure(path, e.message.sub(CLI::C_FUNCTION, ''))
        rescue Error => e
          failure("#{path == '-' ? 'stdin' : path}:#{e.line}", e.reason)
        else
          @converted += 1
          say(@stdout, "#{path} -> #{target}") if output == :write
          @stdout.puts("# #{(target || 'stdin').gsub(/[\r\n]/, '?')}") if output == :stdout && header
          @stdout.print(code) if output == :stdout
          converter.warnings.each { |warning| say(@stderr, "#{path}: #{warning}") }
        end

        # Different targets may be one file as well: É.html.rb and é.html.rb on macOS.
        # Only the file system knows, once the first is written.
        def obstacle(file, target)
          rival = @written[file.identity]
          rival ? "#{target} is what #{rival} was converted to: rename one of them" : file.obstacle(force: @options.force)
        end

        # A template that isn't a partial gets no locals (from stdin: unknown).
        def converter(path)
          return Converter.new(@stdin.read) if path == '-'

          Converter.new(File.binread(path), erb: !path.match?(/\.html?\z/), partial: File.basename(path).start_with?('_'))
        end

        # The file for the converted code, nil for a file of another kind.
        def target(path)
          directory, name = File.split(path)
          return unless name.match?(TEMPLATE)

          name = name.sub(/\.html?\z/, '').delete_suffix('.erb')
          name = "#{name}.html" unless name.match?(/\.(?:html|turbo_stream)(?:\+\w+)?\z/)
          directory == '.' && !path.start_with?('.') ? "#{name}.rb" : File.join(directory, "#{name}.rb")
        end

        def failure(place, message)
          @failed += 1
          say(@stderr, "#{place}: #{message}")
        end

        # Progress. The files are what counts: a reader that has gone
        # (`--write | head`) stops nothing.
        def say(stream, message)
          stream.puts(message)
        rescue SystemCallError
          nil
        end

        def summary(output)
          done = output == :check ? 'can be converted' : 'converted'
          say(@stderr, "#{@converted} #{done}, #{@failed} failed")
          return if @written.values.none?(PREFERRED)

          say(@stderr, 'Rails renders the .erb files as long as they are there: look through the new files, then remove the .erb files, for example with git rm.')
        end

        def parser
          @parser ||= OptionParser.new do |parser|
            parser.banner = "#{USAGE}\n\nConverts .html.erb and .html files to ruby2html code. One file is written to stdout.\n\n"
            parser.on('--write', 'write x.html.rb beside x.html.erb or x.html') { @options.output = :write }
            parser.on('--force', 'with --write: overwrite files that exist') { @options.force = true }
            parser.on('--stdout', 'print the code of all files') { @options.output = :stdout }
            parser.on('--check', 'only report which files can be converted') { @options.output = :check }
            parser.on('-h', '--help', 'show this help') { @options.help = true }
            parser.separator("\nA file that can't be converted faithfully is reported with the line and the reason; the others are converted.")
          end
        end
    end
  end
end
