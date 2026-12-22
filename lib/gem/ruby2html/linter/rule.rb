# frozen_string_literal: true

module Ruby2html
  class Linter
    # Base of the rules. A subclass describes itself with +rule+ and overrides
    # the events it cares about; there is one instance per region, so a rule may
    # keep what it has seen. A rule must be precise: when in doubt, stay silent.
    #
    # Severity: an :error never does what it says, a :warning is likely wrong
    # or risky, :info is advice.
    class Rule
      class << self
        attr_reader :id, :severity, :description

        private
          def rule(id, severity, description)
            @id = id
            @severity = severity
            @description = description
          end
      end

      def initialize(report)
        @report = report
      end

      # A call of a tag method.
      def on_tag(call); end

      # Any other call.
      def on_call(call); end

      # A value other than a call's that nothing uses.
      def on_dropped(node, scope); end

      private
        def add(location, message, hint, severity: self.class.severity)
          location = location.location unless location.is_a?(Prism::Location)
          @report.add(self.class.id, severity, location, message, hint)
        end

        # A piece of source for a hint, or +fallback+ when it doesn't fit.
        def source(node, fallback = '...')
          text = node.location.slice
          text.include?("\n") || text.length > 60 ? fallback : text
        end

        # The same in backquotes for a message; not the fallback, which is prose.
        def quoted(node, fallback)
          text = source(node, nil)
          text ? "`#{text}`" : fallback
        end
    end
  end
end
