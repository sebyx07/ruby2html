# frozen_string_literal: true

require 'rails/generators/named_base'
require 'rails/generators/resource_helpers'

module Ruby2html
  module Generators
    # The views of `rails g scaffold` and `rails g scaffold_controller`: Rails' ERB templates in ruby2html.
    class ScaffoldGenerator < Rails::Generators::NamedBase
      include Rails::Generators::ResourceHelpers

      hide!
      desc 'Creates the .html.rb views of a scaffold.'
      source_root File.expand_path('templates', __dir__)

      argument :attributes, type: :array, default: [], banner: 'field:type field:type'

      def create_root_folder
        empty_directory view_path
      end

      def copy_view_files
        %w[index show new edit].each { |view| template "#{view}.html.rb", view_path("#{view}.html.rb") }
        template '_form.html.rb', view_path("_#{form_partial}.html.rb")
        template 'partial.html.rb', view_path("_#{singular_name}.html.rb")
      end

      private
        # `render @form` takes _form for the partial of a model called Form, which Rails' ERB
        # scaffold writes over the form.
        def form_partial
          singular_name == 'form' ? 'form_fields' : 'form'
        end

        # The block parameter of form_with, next to the model's local in the same partial.
        def form_builder
          singular_table_name == 'form' ? 'f' : 'form'
        end

        # What Rails' own form ends with: 8.2 writes a <button>.
        def submit_method
          Rails.gem_version >= Gem::Version.new('8.2.0.alpha') ? 'button' : 'submit'
        end

        def view_path(*file)
          File.join('app/views', controller_file_path, *file)
        end
    end
  end
end
