# frozen_string_literal: true

module Ruby2html
  class Linter
    # The rules, in the order --list-rules shows them.
    module Rules
      FILES = %w[
        lost_output lost_text output_as_argument tag_shadows_method positional_arguments content_and_block void_content
        self_tag invalid_attribute_name duplicate_attribute underscored_attribute escaped_code svg_script unsafe_html
        user_controlled_url javascript_url duplicate_id img_alt
      ].freeze
      FILES.each { |file| require_relative "rules/#{file}" }

      ALL = FILES.map { |file| const_get(file.split('_').map(&:capitalize).join) }.freeze

      def self.ids
        ALL.map(&:id)
      end

      # The rule classes for a list of ids; ArgumentError for an unknown one.
      def self.select(only: nil, except: [])
        unknown = [*only, *except] - ids
        raise ArgumentError, "unknown rule: #{unknown.join(', ')}" if unknown.any?

        ALL.select { |rule| (only.nil? || only.include?(rule.id)) && !except.include?(rule.id) }
      end
    end
  end
end
