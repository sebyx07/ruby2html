# frozen_string_literal: true

require 'optparse'
require_relative 'formats'
require_relative 'project'

module Ruby2html
  class Linter
    # `ruby2html lint`: see USAGE. Exit status 0: nothing at or above the fail
    # level; 1: offenses; 2: nothing was checked (bad usage, unreadable file, no Prism).
    class Command
      USAGE = 'Usage: ruby2html lint [PATH]... [options]'
      Options = Struct.new(:format, :only, :except, :output_helpers, :fail_level, :action, keyword_init: true)

      # +stdin+ belongs to the interface of every subcommand; this one reads files.
      def self.run(argv, stdin:, stdout:, stderr:)
        new(stdout, stderr).run(argv)
      end

      def initialize(stdout, stderr)
        @stdout = stdout
        @stderr = stderr
        @options = Options.new(format: 'text', except: [], output_helpers: [], fail_level: :warning)
      end

      def run(argv)
        paths = parser.parse(argv)
        case @options.action
        when :help then @stdout.puts(parser.help)
        when :list_rules then @stdout.puts(rule_list)
        else return lint(paths)
        end
        0
      rescue OptionParser::ParseError, ArgumentError => e
        failure("#{e.message}\n#{USAGE}")
      rescue Errno::EPIPE # stdout is closed: CLI's to handle
        raise
      rescue SystemCallError => e
        failure(e.message.sub(CLI::C_FUNCTION, ''))
      rescue LoadError => e
        failure(e.message)
      end

      private
        def lint(paths)
          paths = [File.directory?('app') ? 'app' : '.'] if paths.empty?
          missing = paths.reject { |path| File.exist?(path) }
          raise ArgumentError, "no such file or directory: #{missing.join(', ')}" if missing.any?

          Rules.select(only: @options.only, except: @options.except) # an unknown rule is reported before the work
          Linter.require_prism
          project = Project.new(paths)
          linter = Linter.new(only: @options.only, except: @options.except, types: project.types,
                              output_helpers: @options.output_helpers + project.output_helpers)
          offenses = project.files.flat_map { |path| linter.lint(project.read(path), path: path) }
          @stdout.print(Formats::ALL.fetch(@options.format).call(offenses, project.size))
          offenses.any? { |offense| SEVERITIES.index(offense.severity) <= SEVERITIES.index(@options.fail_level) } ? 1 : 0
        end

        def failure(message)
          @stderr.puts("ruby2html lint: #{message}")
          2
        end

        def parser
          @parser ||= OptionParser.new do |parser|
            parser.banner = "#{USAGE}\n\nFinds the mistakes that ruby2html code makes silently. PATH: files or directories (default: app, or . without one).\n\n"
            parser.on('--format FORMAT', Formats::ALL.keys, "#{Formats::ALL.keys.join(', ')} (default: text)") { |value| @options.format = value }
            parser.on('--only RULES', Array, 'check only these rules (a,b)') { |ids| @options.only = [*@options.only, *ids] }
            parser.on('--except RULES', Array, 'skip these rules (a,b)') { |ids| @options.except += ids }
            parser.on('--output-helper NAMES', Array, 'helpers of the app that write themselves (a,b)') { |names| @options.output_helpers += names }
            parser.on('--fail-level LEVEL', SEVERITIES, "exit 1 from this severity on: #{SEVERITIES.join(', ')} (default: warning)") { |level| @options.fail_level = level }
            parser.on('--list-rules', 'show the rules') { @options.action = :list_rules }
            parser.on('-h', '--help', 'show this help') { @options.action = :help }
            parser.separator("\nDisable a rule in the source: `# ruby2html:disable RULE` on the line or alone above it, `# ruby2html:disable-file RULE` for the file.")
          end
        end

        def rule_list
          width = Rules.ids.map(&:length).max
          Rules::ALL.map { |rule| format("%-#{width}s  %-7s  %s", rule.id, rule.severity, rule.description) }
        end
    end
  end
end
