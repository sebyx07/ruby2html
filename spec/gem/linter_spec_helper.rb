# frozen_string_literal: true

require_relative 'render_spec_helper'

# Lints source strings in which a `»` marks where an offense starts:
#
#   LinterSpecHelper.describe Ruby2html::Linter do
#     it('...') { expect_offenses('lost-output', "»t('.title')") }
#   end
#
# Without Prism (Ruby 3.1 and 3.2, JRuby) the group is one skipped example.
module LinterSpecHelper
  TEMPLATE = 'app/views/posts/show.html.rb'
  COMPONENT = 'app/components/card_component.rb'
  MARK = '»'

  def self.describe(described, &block)
    prism = Ruby2html::RailsComponents::TemplateCompiler.available?
    RSpec.describe(described, caller: caller) do # its own line, for `rspec file:LINE`
      include LinterSpecHelper

      prism ? class_exec(&block) : it('needs Prism') { skip 'Prism is not installed (it ships with Ruby 3.3 and newer)' }
    end
  end

  def lint(source, path: TEMPLATE, **options)
    Ruby2html::Linter.lint(source, path: path, **options)
  end

  # Exactly the marked places, with the rule alone.
  def expect_offenses(rule, marked, path: TEMPLATE, **options)
    source = marked.delete(MARK)
    found = lint(source, path: path, only: [rule], **options)
    expect(found.map { |offense| [offense.line, offense.column] }).to eq(positions(marked)), <<~MESSAGE
      expected #{rule} at #{positions(marked)} in:
      #{source}
      found: #{describe_offenses(found)}
    MESSAGE
    found
  end

  # Nothing to report, by any rule.
  def expect_clean(source, path: TEMPLATE, **options)
    found = lint(source, path: path, **options)
    expect(found).to be_empty, "expected no offense in:\n#{source}\nfound: #{describe_offenses(found)}"
  end

  private
    def positions(marked)
      marked.lines.flat_map.with_index(1) do |line, number|
        *before, _last = line.split(MARK, -1)
        before.each_with_index.map { |_, index| [number, before.first(index + 1).sum(&:length) + 1] }
      end
    end

    def describe_offenses(offenses)
      offenses.map { |offense| "\n  #{offense.line}:#{offense.column} [#{offense.rule}] #{offense.message}" }.join
    end
end
