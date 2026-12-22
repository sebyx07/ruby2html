# frozen_string_literal: true

require_relative '../component_base'

module Ruby2html
  module Generators
    # The Minitest test of `rails g ruby2html:component`.
    class TestUnitGenerator < ComponentBase
      hide!
      desc 'Creates the Minitest test of a component.'
      source_root File.expand_path('templates', __dir__)

      def create_test_file
        template 'component_test.rb', File.join('test/components', class_path, "#{file_name}_component_test.rb")
      end
    end
  end
end
