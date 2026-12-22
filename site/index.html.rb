# frozen_string_literal: true

# The playground's page. bin/build-site renders it; self is its Page, which has
# the helpers used here (asset, content_security_policy, examples, config, first_result).
doctype
html lang: 'en' do
  head do
    meta charset: 'utf-8'
    meta 'http-equiv': 'Content-Security-Policy', content: content_security_policy
    meta name: 'viewport', content: 'width=device-width, initial-scale=1'
    meta name: 'referrer', content: 'no-referrer'
    meta name: 'color-scheme', content: 'light dark'
    meta name: 'description', content: 'Write ruby2html in the browser, see the HTML, or turn HTML and ERB into ruby2html code.'
    title 'ruby2html playground'
    link rel: 'icon', href: asset('icon.svg'), type: 'image/svg+xml'
    link rel: 'stylesheet', href: asset('style.css')
    script type: 'module', src: asset('app.js')
  end

  body do
    header class: 'top' do
      h1 do
        span 'ruby', class: 'ruby'
        span '2', class: 'two'
        span 'html', class: 'html'
        plain ' '
        small 'playground'
      end
      div role: 'tablist', aria: { label: 'What to do' } do
        button 'Write', type: 'button', role: 'tab', id: 'write-tab', aria: { controls: 'write', selected: 'true' }
        button 'Convert', type: 'button', role: 'tab', id: 'convert-tab', tabindex: -1,
                          aria: { controls: 'convert', selected: 'false' }
      end
      nav aria: { label: 'ruby2html' } do
        a 'Source', href: 'https://github.com/sebyx07/ruby2html'
        a 'Reference', href: 'https://github.com/sebyx07/ruby2html/blob/main/llms.txt'
      end
    end

    div id: 'engine', class: 'engine' do
      p 'The playground needs JavaScript. The HTML of the first example is below.', id: 'status', role: 'status'
      progress id: 'progress', max: 1, value: 0, hidden: true, aria: { label: 'Download of Ruby' }
      button 'Try again', type: 'button', id: 'retry', hidden: true
    end
    p '', id: 'announcer', class: 'visually-hidden', role: 'status'

    main id: 'app', data: { config: config } do
      div id: 'write', class: 'panel', role: 'tabpanel', aria: { labelledby: 'write-tab' } do
        render Editor.new(name: 'write', language: 'Ruby', action: 'Run', examples: examples[:write],
                          hint: 'Write it as a .html.rb template. It runs as you type.')

        section class: 'pane', data: { language: 'html' }, aria: { labelledby: 'html-heading' } do
          div class: 'toolbar' do
            h2 'HTML', id: 'html-heading'
            span '', id: 'write-facts', class: 'facts'
            fieldset do
              legend 'Show the HTML', class: 'visually-hidden'
              { pretty: 'Indented', raw: 'Raw' }.each do |view, text|
                label do
                  input type: 'radio', name: 'view', value: view, checked: view == :pretty
                  plain ' '
                  plain text
                end
              end
            end
            button 'Copy HTML', type: 'button', id: 'write-copy'
          end
          pre first_result[:pretty], id: 'write-output', tabindex: 0, role: 'region', aria: { label: 'HTML output' }
          h3 'Preview'
          iframe id: 'preview', title: 'Preview of the HTML', sandbox: '', srcdoc: first_result[:preview]
        end
      end

      div id: 'convert', class: 'panel', role: 'tabpanel', hidden: true, aria: { labelledby: 'convert-tab' } do
        render Editor.new(name: 'convert', language: 'HTML', action: 'Convert', examples: examples[:convert],
                          hint: 'Paste HTML or ERB. It is converted as you type.')

        section class: 'pane', data: { language: 'ruby' }, aria: { labelledby: 'ruby-heading' } do
          div class: 'toolbar' do
            h2 'Ruby', id: 'ruby-heading'
            span '', id: 'convert-facts', class: 'facts'
            button 'Copy Ruby', type: 'button', id: 'convert-copy'
            button 'Open in Write', type: 'button', id: 'convert-open', disabled: true
          end
          pre '', id: 'convert-output', tabindex: 0, role: 'region', aria: { label: 'Ruby output' }
        end
      end
    end
  end
end
