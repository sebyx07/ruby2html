# frozen_string_literal: true

require_relative '../component_base'

module Ruby2html
  module Generators
    # The spec of `rails g ruby2html:component`.
    class RspecGenerator < ComponentBase
      hide!
      desc 'Creates the RSpec spec of a component.'
      source_root File.expand_path('templates', __dir__)

      def create_test_file
        template 'component_spec.rb', File.join('spec/components', class_path, "#{file_name}_component_spec.rb")
      end
    end
  end
end
