# frozen_string_literal: true

# One side of the playground where code is typed: the toolbar, the editor with
# its line numbers, and the messages under it. assets/app.js finds the parts by
# "#{name}-...".
class Editor < Ruby2html::Component
  def initialize(name:, language:, action:, hint:, examples:)
    @name = name
    @language = language
    @action = action
    @hint = hint
    @examples = examples
  end

  def view_template
    section class: 'pane', data: { language: @language.downcase }, aria: { labelledby: "#{@name}-heading" } do
      toolbar
      div id: "#{@name}-bar", class: 'notice', hidden: true do
        p '', id: "#{@name}-notice"
        button 'Restore my draft', type: 'button', id: "#{@name}-restore"
      end
      div class: 'editor' do
        pre '1', id: "#{@name}-lines", class: 'lines', aria: { hidden: true }
        textarea @examples.values.first.source,
                 id: "#{@name}-source", spellcheck: 'false', autocapitalize: 'off', wrap: 'off',
                 aria: { labelledby: "#{@name}-heading", describedby: "#{@name}-hint" }
      end
      p @hint, id: "#{@name}-hint", class: 'hint'
      div id: "#{@name}-messages", class: 'messages', role: 'region', aria: { label: 'Messages' }
    end
  end

  private
    def toolbar
      div class: 'toolbar' do
        h2 @language, id: "#{@name}-heading"
        label 'Example', for: "#{@name}-example"
        select id: "#{@name}-example" do
          option 'Custom', value: '', hidden: true # once the code is edited
          @examples.each { |key, example| option example.title, value: key, selected: key == @examples.keys.first }
        end
        button 'Copy link', type: 'button', id: "#{@name}-share"
        button @action, type: 'button', id: "#{@name}-run", class: 'primary', title: 'Ctrl+Enter or ⌘+Enter'
      end
    end
end
