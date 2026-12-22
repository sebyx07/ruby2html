# frozen_string_literal: true

module Ruby2html
  class Linter
    # The output formats of `ruby2html lint`: +call(offenses, file_count)+
    # returns the text to print.
    module Formats
      # app/views/posts/index.html.rb:3:7: error [lost-text] nothing writes ...
      #   div { h2 'x'; 'suffix' }
      #                 ^
      #   fix: write it: `plain 'suffix'`
      module Text
        def self.call(offenses, file_count)
          offenses.map { |offense| "#{entry(offense)}\n" }.join + summary(offenses, file_count)
        end

        def self.entry(offense)
          # Tabs are kept, so that the caret lines up at any tab width.
          margin = offense.source_line[0, offense.column - 1].to_s.gsub(/[^\t]/, ' ')
          lines = ["#{offense.path}:#{offense.line}:#{offense.column}: #{offense.severity} [#{offense.rule}] #{offense.message}",
                   "  #{offense.source_line}", "  #{margin}^"]
          lines << "  fix: #{offense.hint}" if offense.hint
          lines.map { |line| "#{line}\n" }.join
        end

        def self.summary(offenses, file_count)
          files = "#{file_count} #{file_count == 1 ? 'file' : 'files'} checked"
          return "#{files}, no offenses\n" if offenses.empty?

          counts = SEVERITIES.filter_map do |severity|
            count = offenses.count { |offense| offense.severity == severity }
            "#{count} #{severity}#{'s' if count > 1 && severity != :info}" if count > 0
          end
          "#{files}: #{counts.join(', ')}\n"
        end
        private_class_method :entry, :summary
      end

      module Json
        def self.call(offenses, file_count)
          require 'json'
          "#{JSON.pretty_generate(files: file_count, offenses: offenses.map(&:to_h))}\n"
        end
      end

      # Workflow commands: GitHub shows them on the lines of the pull request.
      # https://docs.github.com/actions/reference/workflows-and-actions/workflow-commands
      module Github
        COMMANDS = { error: 'error', warning: 'warning', info: 'notice' }.freeze
        DATA = { '%' => '%25', "\r" => '%0D', "\n" => '%0A' }.freeze
        PROPERTY = DATA.merge(':' => '%3A', ',' => '%2C').freeze

        def self.call(offenses, _file_count)
          offenses.map do |offense|
            properties = { file: offense.path, line: offense.line, col: offense.column, title: "ruby2html #{offense.rule}" }
            properties = properties.map { |name, value| "#{name}=#{value.to_s.gsub(/[%\r\n:,]/, PROPERTY)}" }.join(',')
            message = [offense.message, offense.hint && "fix: #{offense.hint}"].compact.join("\n")
            "::#{COMMANDS.fetch(offense.severity)} #{properties}::#{message.gsub(/[%\r\n]/, DATA)}\n"
          end.join
        end
      end

      ALL = { 'text' => Text, 'json' => Json, 'github' => Github }.freeze
    end
  end
end
