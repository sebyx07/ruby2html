# frozen_string_literal: true

require 'optparse'

module Ruby2html
  # The `ruby2html` executable. Exit status 0: done; 1: it failed; 2: nothing
  # was done (bad usage, a file that doesn't exist). Errors go to stderr.
  class CLI
    COMMANDS = {
      'convert' => 'turn HTML and ERB into ruby2html code',
      'lint' => 'find mistakes in ruby2html code',
      'render' => 'print the HTML of a ruby2html file',
      'version' => 'show the version and the renderer in use',
      'help' => 'show the help of a command'
    }.freeze
    RENDER_USAGE = 'Usage: ruby2html render FILE|- [--pretty]'
    ALIASES = { '-v' => 'version', '--version' => 'version', '-h' => 'help', '--help' => 'help' }.freeze

    # What to leave out of a SystemCallError's message: "Permission denied @ rb_sysopen - a.rb".
    C_FUNCTION = / @ \w+/

    # `render` failed; the message is for the user.
    Failure = Class.new(StandardError)

    def self.run(argv, stdin: $stdin, stdout: $stdout, stderr: $stderr)
      new(stdin, stdout, stderr).run(argv)
    end

    def initialize(stdin, stdout, stderr)
      @streams = { stdin:, stdout:, stderr: }
      @stdin = stdin
      @stdout = stdout
      @stderr = stderr
    end

    def run(argv)
      name, *arguments = argv
      return usage_error('which command?') unless name

      status = dispatch(ALIASES.fetch(name, name), arguments)
      @stdout.flush # a closed pipe shows here, not at exit
      status
    rescue Errno::EPIPE # the reader (`| head`) has seen enough
      discard_output
      status || 0
    rescue SystemCallError => e # stdout is on a full disk
      discard_output
      @stderr.puts("ruby2html: #{e.message.sub(C_FUNCTION, '')}")
      1
    rescue Failure => e
      @stderr.puts("ruby2html render: #{e.message}")
      1
    rescue Interrupt
      130
    end

    private
      # Ruby would report the output that is left again when it flushes stdout at exit.
      def discard_output
        @stdout.reopen(File::NULL, 'w') if @stdout.equal?($stdout) && @stdout.is_a?(IO)
      rescue SystemCallError
        nil # it is flushed here as well, and gone after that
      end

      def dispatch(name, arguments)
        case name
        when 'convert' then Converter::Command.run(arguments, **@streams)
        when 'lint' then Linter::Command.run(arguments, **@streams)
        when 'render' then render(arguments)
        when 'version' then version
        when 'help' then help(arguments.first)
        else unknown(name)
        end
      end

      def render(arguments)
        pretty = help = false
        parser = OptionParser.new do |options|
          options.banner = "#{RENDER_USAGE}\n\nRuns a file of ruby2html code without Rails and prints its HTML.\n\n"
          options.on('--pretty', 'indent the HTML (needs the htmlbeautifier gem)') { pretty = true }
          options.on('-h', '--help', 'show this help') { help = true }
        end
        paths = parser.parse(arguments)
        if help
          @stdout.puts(parser.help)
          return 0
        end
        return render_usage_error("it takes one file, or - for stdin (#{paths.size} given)") unless paths.size == 1

        path = paths.first
        return render_usage_error("no such file or directory: #{path}") unless path == '-' || File.exist?(path)

        html = html_of(path)
        @stdout.puts(pretty ? beautify(html) : html)
        0
      rescue OptionParser::ParseError => e
        render_usage_error(e.message)
      end

      def render_usage_error(message)
        @stderr.puts("ruby2html render: #{message}\n#{RENDER_USAGE}")
        2
      end

      def html_of(path)
        source, name = path == '-' ? [@stdin.read, 'stdin'] : [File.read(path, encoding: Encoding::UTF_8), path]
        evaluate([source, name])
      rescue SystemCallError => e
        message = e.message.sub(C_FUNCTION, '')
        raise Failure, message.include?(path) ? message : "#{message} - #{path}" # TruffleRuby leaves it out
      rescue SyntaxError => e
        raise Failure, e.message
      rescue StandardError, NotImplementedError, LoadError => e
        line = e.backtrace_locations&.find { |location| location.path == name }&.lineno
        raise Failure, "#{name}#{":#{line}" if line}: #{e.message} (#{e.class})"
      end

      # The code sees the locals of this method, hence the name of the only one.
      def evaluate(__source_and_name)
        Render.new { instance_eval(*__source_and_name) }.render
      end

      def beautify(html)
        require 'htmlbeautifier'
        HtmlBeautifier.beautify(html)
      rescue LoadError
        raise Failure, '--pretty needs the htmlbeautifier gem: gem install htmlbeautifier'
      end

      def version
        engine = "#{RUBY_ENGINE} #{RUBY_ENGINE_VERSION}, " unless RUBY_ENGINE == 'ruby'
        @stdout.puts("ruby2html #{VERSION} (#{implementation}; #{engine}Ruby #{RUBY_VERSION}, #{RUBY_PLATFORM})")
        0
      end

      def implementation
        return 'native: C extension' if Ruby2html.native?

        defined?(JavaNative) ? 'pure Ruby with the Java escaper' : 'pure Ruby'
      end

      def help(command)
        case command
        when nil then @stdout.puts(overview)
        when 'version', 'help' then @stdout.puts("Usage: ruby2html #{command}\n\n#{COMMANDS[command].capitalize}.")
        when *COMMANDS.keys then return dispatch(command, ['--help'])
        else return unknown(command)
        end
        0
      end

      def overview
        width = COMMANDS.keys.map(&:size).max
        list = COMMANDS.map { |name, description| "  #{name.ljust(width)}  #{description}" }
        "Usage: ruby2html COMMAND [arguments]\n\n#{list.join("\n")}\n\n`ruby2html help COMMAND` shows a command's options."
      end

      def unknown(name)
        suggestion = nearest(name)
        usage_error("unknown command #{name.inspect}#{". Did you mean #{suggestion.inspect}?" if suggestion}")
      end

      def nearest(name)
        require 'did_you_mean'
        DidYouMean::SpellChecker.new(dictionary: COMMANDS.keys).correct(name).first
      rescue LoadError
        nil # a Ruby without the gem gives no suggestion
      end

      def usage_error(message)
        @stderr.puts("ruby2html: #{message}\n\n#{overview}")
        2
      end
  end
end
