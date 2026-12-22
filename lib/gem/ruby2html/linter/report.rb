# frozen_string_literal: true

module Ruby2html
  class Linter
    # Worst first; the index is the rank Command compares --fail-level with.
    SEVERITIES = %i[error warning info].freeze

    # One finding. +line+ and +column+ start at 1; +column+ counts characters.
    Offense = Struct.new(:path, :line, :column, :rule, :severity, :message, :hint, :source_line, keyword_init: true)

    # Collects the offenses of one file and leaves out the disabled ones:
    #
    #   raw @body # ruby2html:disable unsafe-html -- sanitized on save
    #
    #   # ruby2html:disable unsafe-html, lost-output   (alone on a line: the next line of code)
    #   # ruby2html:disable-file unsafe-html           (anywhere: the whole file)
    #
    # Without rule ids the comment disables every rule. A list with a typo in it
    # is still a list: what isn't an id disables nothing.
    class Report
      DIRECTIVE = /\#\s*ruby2html:disable(?<file>-file)?(?:\s+(?<list>\S.*))?\s*\z/
      ALL = /\A(?:--|\#)/ # no list, only a reason or another comment

      def initialize(path, source, comments)
        @path = path.dup.force_encoding(Encoding::UTF_8).scrub('?') # to print: with LC_ALL=C it is in another encoding
        @lines = source.lines
        @offenses = []
        @file_rules = []
        @line_rules = Hash.new { |rules, line| rules[line] = [] }
        comments.each { |comment| read_directive(comment.location) }
      end

      def add(rule, severity, location, message, hint = nil)
        line = location.start_line
        return if rule != SYNTAX_RULE && (disabled?(@file_rules, rule) || (@line_rules.key?(line) && disabled?(@line_rules[line], rule)))

        @offenses << Offense.new(path: @path, line: line, column: location.start_character_column + 1, rule: rule,
                                 severity: severity, message: message, hint: hint, source_line: @lines[line - 1].to_s.chomp)
      end

      def offenses
        @offenses.sort_by { |offense| [offense.line, offense.column, offense.rule] }
      end

      private
        def read_directive(location)
          return unless (directive = DIRECTIVE.match(location.slice))

          list = directive[:list]
          ids = list.nil? || list.match?(ALL) ? [:all] : list.split(/\s*,\s*/).map { |id| id[/\A\S+/] }
          return @file_rules.concat(ids) if directive[:file]

          line = location.start_line
          line += 1 while @lines[line - 1]&.match?(/\A\s*(?:#|$)/)
          @line_rules[line].concat(ids)
        end

        def disabled?(rules, rule)
          rules.include?(:all) || rules.include?(rule)
        end
    end
  end
end
