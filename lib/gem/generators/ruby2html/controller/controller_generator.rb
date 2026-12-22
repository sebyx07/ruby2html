# frozen_string_literal: true

require 'rails/generators/named_base'

module Ruby2html
  module Generators
    # The views of `rails g controller`.
    class ControllerGenerator < Rails::Generators::NamedBase
      hide!
      desc 'Creates a .html.rb view for each controller action.'
      source_root File.expand_path('templates', __dir__)

      argument :actions, type: :array, default: [], banner: 'action action'

      def copy_view_files
        base_path = File.join('app/views', class_path, file_name)
        empty_directory base_path

        actions.each do |action|
          @action = action
          @path = File.join(base_path, "#{action}.html.rb")
          template 'view.html.rb', @path
        end
      end
    end
  end
end
