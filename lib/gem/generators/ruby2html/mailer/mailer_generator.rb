# frozen_string_literal: true

require 'rails/generators/named_base'

module Ruby2html
  module Generators
    # The views and layouts of `rails g mailer`. The text part stays ERB: ruby2html escapes for HTML.
    class MailerGenerator < Rails::Generators::NamedBase
      hide!
      desc 'Creates the .html.rb and .text.erb views of a mailer.'
      source_root File.expand_path('templates', __dir__)

      TEMPLATES = { html: 'html.rb', text: 'text.erb' }.freeze

      argument :actions, type: :array, default: [], banner: 'method method'

      # `rails new` writes ERB mailer layouts. A second one for the same format would be dead code:
      # Rails renders the .erb one.
      def copy_layouts
        return unless behavior == :invoke

        TEMPLATES.each do |format, extension|
          layout = File.join('app/views/layouts', class_path, 'mailer')
          next if Dir.exist?(destination_root) && Dir.glob("#{layout}.#{format}.*", base: destination_root).any?

          template "layout.#{extension}", "#{layout}.#{extension}"
        end
      end

      def copy_view_files
        base_path = File.join('app/views', class_path, "#{file_name}_mailer")
        empty_directory base_path

        actions.each do |action|
          @action = action
          TEMPLATES.each_value do |extension|
            @path = File.join(base_path, "#{action}.#{extension}")
            template "view.#{extension}", @path
          end
        end
      end

      private
        def file_name
          @_file_name ||= super.sub(/_mailer\z/i, '')
        end
    end
  end
end
