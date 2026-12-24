# Ruby2html

[![CI](https://github.com/sebyx07/ruby2html/actions/workflows/ci.yml/badge.svg)](https://github.com/sebyx07/ruby2html/actions/workflows/ci.yml)
[![Gem Version](https://img.shields.io/gem/v/ruby2html)](https://rubygems.org/gems/ruby2html)
[![Downloads](https://img.shields.io/gem/dt/ruby2html)](https://rubygems.org/gems/ruby2html)
[![License: MIT](https://img.shields.io/github/license/sebyx07/ruby2html)](LICENSE)
[![Ruby >= 3.1](https://img.shields.io/badge/ruby-%3E%3D%203.1-CC342D)](ruby2html.gemspec)
[![Maintained by developerz.ai](https://img.shields.io/badge/maintained%20by-developerz.ai-6f42c1)](https://developerz.ai)

Write views in plain Ruby and get escaped, compact HTML. Every HTML5 tag is a method; a C extension does the escaping, attribute serialization and tag rendering, with a pure-Ruby implementation of the same output where the extension is not available. Works standalone, as Rails `.html.rb` templates, inside ERB, and in ViewComponent.

```ruby
div class: 'card', 'data-controller': 'card' do
  h2 @product.title
  p @product.description
  a 'Details', href: product_path(@product), class: 'btn'
end
```

```html
<div class="card" data-controller="card"><h2>Lamp</h2><p>Warm &amp; bright</p><a href="/products/1" class="btn">Details</a></div>
```

- **Plain Ruby views.** No template language: `if`, `each`, locals and methods are the control flow.
- **Escaped by default.** Text and attribute values are always escaped; raw HTML only from what is marked `html_safe`. See [Escaping and security](#escaping-and-security).
- **Light.** No runtime dependencies. `require 'ruby2html'` loads only the renderer; Prism, the Rails glue and the optional beautifier load on first use (or at boot in eager-loading production apps).
- **Fast.** The fixed parts of a `.html.rb` template are rendered once, when it compiles. Benchmarks against ERB, Slim, Phlex and ViewComponent run in CI; see [Performance](#performance) for what they show.
- **Easy to adopt.** `ruby2html convert` turns your ERB into Ruby, `ruby2html lint` catches mistakes, and `rails g scaffold` can write `.html.rb` views. See [Tools](#tools).
- **CRuby, JRuby, TruffleRuby.** All three run the same spec suite in CI. See [Compatibility](#compatibility).
- **AI-ready.** One-file reference for coding agents: [`llms.txt`](llms.txt).

## Installation

```ruby
# Gemfile
gem 'ruby2html'
```

```bash
bundle install
```

On CRuby the install compiles the C extension: it needs `make` and a C compiler (`build-essential` on Debian, `build-base` on Alpine). Without the compiler the gem falls back to its slower pure-Ruby renderer; `Ruby2html.native?` tells which one is loaded. Requires Ruby >= 3.1; the Rails integration requires Rails >= 7.2.

## Quick start

### Standalone

```ruby
require 'ruby2html'

Ruby2html::Render.new do # optional context object: its public methods and ivars become available
  html do
    head { title 'Ruby2html Example' }
    body { h1 'Hello, World!' }
  end
end.render
# => "<html><head><title>Ruby2html Example</title></head><body><h1>Hello, World!</h1></body></html>"
```

### Rails views (`.html.rb`)

No setup beyond the Gemfile line. File: `app/views/products/index.html.rb`

```ruby
div class: 'container' do
  h1 'Products', class: 'main-title'
  link_to 'Home', root_path, class: 'btn btn-primary', 'data-turbo': false

  @products.each do |product|
    h2 product.title, class: 'item-title', id: "product-#{product.id}"
    p product.description, class: 'item-description'
  end
end

plain '<div>Inline html</div>'.html_safe
render partial: 'shared/navbar'
```

The template runs in the view, so controller instance variables, locals, helpers and routes are available. Partials can be `.html.rb` too; layouts can stay ERB or Slim.

`link_to`, `button_to`, `image_tag`, `form_with`, `render`, `cache` and `concat` write their output themselves; `content_for` and `provide` store it. Any other helper only returns a value, which you output: `h1 t('.title')`, `plain content_tag(:em, 'x')`. A bare `t('.title')` line renders nothing. `Ruby2html.register_output_helper :icon` in an initializer makes a helper of yours write itself too. Helpers that take a block accept tags in it: `plain content_tag(:section) { p 'x' }`.

Forms use Rails' own `form_with` and `FormBuilder`:

```ruby
form_with model: @user do |f|
  f.label :email
  f.text_field :email
  f.submit 'Save'
end
```

### Inside ERB

```ruby
class ApplicationController < ActionController::Base
  include Ruby2html::RailsHelper # exposes the html(context) helper to views
end
```

```erb
<h1>Legacy ERB header</h1>
<%= html(self) do
  div class: 'ruby2html-section' do
    h2 'This section is powered by Ruby2html'
    @items.each { |item| p item[:title] }
  end
end %>
```

ERB, Slim and Ruby2html views, partials and components can be mixed, so adoption can be gradual.

### ViewComponent

```ruby
class ApplicationComponent < ViewComponent::Base
  include Ruby2html::ComponentHelper
end
```

Inline `call`:

```ruby
class GreetingComponent < ApplicationComponent
  def initialize(name)
    @name = name
  end

  def call
    html do
      h1 "Hello, #{@name}!", class: 'greeting', 'data-user': @name
      p 'Welcome to Ruby2html!', class: 'welcome-message'
    end
  end
end
```

Or a sidecar template, `app/components/farewell_component.html.rb`:

```ruby
div class: 'farewell' do
  h1 "Goodbye, #{@name}!", class: 'farewell-message'
end
```

Public component methods can be called from the template and may emit tags themselves (see `app/components/first_component.rb`).

### `Ruby2html::Component` (no ViewComponent required)

```ruby
class CardComponent < Ruby2html::Component
  def initialize(title:)
    @title = title
  end

  def view_template
    div class: 'card' do
      h2 @title
      content                              # block passed to render
      link_to 'More', helpers.root_path
    end
  end
end

# any view or controller
render CardComponent.new(title: 'Hi')
```

Tag methods run on the component itself (no instance-variable copying); nested ruby2html components write into the parent's buffer.

### DSL in brief

- Every HTML5 tag is a method (`div`, `p`, `ul`, `li`, `img`, `input`, ...), plus `turbo_frame` / `turbo_stream`. SVG: `svg(viewBox: '0 0 24 24') { |s| s.path d: '...' }`. Anything else: `custom_element 'sl-button', 'Save'`.
- `tag content, **attrs` or `tag(**attrs) { nested tags }`. Numbers and symbols are converted (`td 42`); `nil` renders nothing.
- Attributes: `'data-id': 1` or `data: { id: 1 }`, `class: ['btn', { on: active }]`, `style: { font_size: '12px' }`, `disabled: true` → bare `disabled`, `nil`/`false` omitted.
- Void tags self-close: `img src: 'a.png'` → `<img src="a.png" />`.

Full rules, the Rails helper list and the pitfalls table: [`llms.txt`](llms.txt).

## Tools

```bash
bundle exec ruby2html convert app/views/posts/index.html.erb   # print the ruby2html version
bundle exec ruby2html convert app/views --write                # write .html.rb files beside the originals
bundle exec ruby2html lint                                     # find mistakes in app/
rails g ruby2html:install                                      # scaffold, controller and mailer views in ruby2html
rails g ruby2html:component Card title body:text               # a component and its test
```

`convert` refuses, with the line and the reason, what it cannot turn into the same page. `lint` finds what goes wrong silently, such as a bare `t('.title')` or unescaped user input, and exits 1, so it can run in CI (`--format github` annotates the pull request). Both read Ruby code with Prism: Ruby 3.3 or later, or the `prism` gem.

### Testing components

```ruby
include Ruby2html::TestHelpers # RSpec or Minitest

html = render_component(CardComponent.new(title: 'Hi')) { p 'Body' }
page.assert_selector 'h2', text: 'Hi' # with Capybara; `rendered` is a Nokogiri fragment
```

### Click to source

```ruby
# config/environments/development.rb
config.ruby2html.source_locations = true
```

Hold Alt and point at an element to see which template line wrote it; click to open that line in your editor: the one of `config.ruby2html.editor_url`, else the one Rails knows (`RAILS_EDITOR` or `EDITOR`, Rails 8.1+), else VS Code. Every tag then carries its file name, so an app with this on refuses to boot in production.

### Editor support

The gem ships RBS signatures with a description of every tag. For Steep, add `library 'ruby2html'` to the `Steepfile`.

### Pretty HTML in development

```ruby
# Gemfile (development group): gem 'htmlbeautifier'
# config/environments/development.rb
config.middleware.use Ruby2html::HtmlBeautifierMiddleware
```

## Escaping and security

- **Text content is escaped**: `h1 '<b>'` → `<h1>&lt;b&gt;</h1>`. The five characters `& < > " '` become `&amp; &lt; &gt; &quot; &#39;`.
- **Attribute values are always escaped**: `div title: %q("><x>)` → `title="&quot;&gt;&lt;x&gt;"`.
- **Attribute names are validated**: a name with a space, quote, `=`, `<`, `>`, `/` or a control character raises `ArgumentError`.
- **Raw HTML is opt-in.** An object is inserted unescaped, as content or through `plain`, in two cases: it answers `html_safe?` with true (Rails helpers' `SafeBuffer`, `'<hr>'.html_safe`, or a class of your own), or its `to_s` returns such a string (Action Text's `post.body`). A plain `String` is always escaped. `component(html)` appends its argument raw, always: pass it trusted HTML only, never user input.

What the gem does not do for you:

- **URLs are not checked.** `a 'x', href: user_url` renders a `javascript:` URL as given. Validate the scheme yourself.
- **Attribute names are not a safe place for user input.** `div(**params)` lets a user set `onclick`.
- **`script` and `style` content is escaped like any other text**, so inline JavaScript containing `<` or `&` comes out entity-encoded and will not run as written. Use `plain javascript_tag(...)`, or `plain` with trusted `html_safe` code. Inside an `<svg>` it is the other way round: browsers decode entities in its scripts, which undoes the escaping, so never put user data into one.

The C extension and the pure-Ruby implementation are compared output for output by parity specs, JRuby (with its Java escaper) and TruffleRuby run the same renderer specs, and the C extension runs under ASAN and UBSAN in CI. To report a vulnerability, see [SECURITY.md](SECURITY.md).

## Performance

<!-- bench-charts:start (generated by bin/bench-charts, do not edit) -->

Pages per second, and requests per second in the last column: **higher is better**. The chart shows the first column.

| Per second | One page, in Rails | Another page, without Rails | Full Rails request |
|---|--:|--:|--:|
| **ruby2html, C extension** (default) | 9,548 | 6,046 | 466 |
| ruby2html, pure Ruby (fallback) | 3,955 | 1,960 | - |
| ERB | 5,427 | 7,198 | 418 |
| Slim | - | - | 467 |
| Phlex | - | 445 | 373 |

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/benchmarks/template-render-dark.svg">
  <img src="docs/benchmarks/template-render-light.svg" alt="Bar chart of pages per second: ruby2html (C extension) 9,548, ERB 5,427, ruby2html (pure Ruby) 3,955." width="760">
</picture>

Measured with Ruby 4.0.10 with YJIT, AMD EPYC 7282 16-Core Processor, 2026-12-22. [All numbers](docs/benchmarks/README.md).

<!-- bench-charts:end -->

How to read it:

- **C extension or pure Ruby:** Ruby (CRuby) uses the C extension, which is the faster one. The pure-Ruby renderer writes the same HTML where the extension is not available: on JRuby and TruffleRuby, or without a C compiler.
- **Compare within a column.** Each column is a different page.
- **In a full request the engines are close**, because Rails and the database take most of the time.
- **ERB beats the C extension in two cases:** a page outside Rails, and a page made of many small partials. It beats the pure-Ruby renderer in both columns where that was measured.

Run it yourself:

```bash
bundle exec rake bench
```

How the C extension keeps the cost down:

- **Tag methods in C**: each tag writes open tag, content or block output and close tag straight into one shared buffer.
- **Escaping**: one pass over 16-byte chunks, SSE2 (x86_64) or NEON (arm64), for `& < > " '`; strings under 16 bytes take the same path.
- **Attributes**: written directly into the buffer, with no intermediate strings and no cache.
- **Templates and components**: `.html.rb` templates are rewritten at compile time (Prism) to run in the view itself, and `Ruby2html::Component` runs tag methods on the component, so neither copies instance variables or goes through `method_missing` per render.

## Compatibility

Everything here is a CI job in [`ci.yml`](.github/workflows/ci.yml). All of them run on every code push to `main`. A pull request runs the oldest and the newest CRuby and Rails, the newest JRuby and TruffleRuby, and the C extension with `-Werror`, sanitizers and GC stress; the other platforms (arm64, macOS, Windows, Alpine) when the change can matter there:

| | What CI runs |
|---|---|
| CRuby | The gem specs and an install of the packaged gem on every release from 3.1 (the gemspec floor) to the latest. The matrix is generated, so new Ruby releases are picked up without edits. |
| C extension | Linux x86_64 (SSE2), Linux arm64 and macOS arm64 (NEON), Windows x64 (MinGW UCRT) and Alpine (musl); gcc and clang with `-Werror`; ASAN + UBSAN; the renderer specs with a garbage collection at every allocation. |
| Pure Ruby | The gem specs and the Rails integration specs with `RUBY2HTML_DISABLE_EXT=1`. |
| JRuby | The gem specs and an install of the packaged `-java` gem on every line from 9.4; the Rails integration specs on every Rails line that has an `activerecord-jdbcsqlite3-adapter` (for Rails 8 a prerelease). JRuby runs the pure-Ruby implementation with a prebuilt Java escaper (no JDK needed to install). |
| TruffleRuby | The gem specs and an install of the packaged gem, on the native and the GraalVM build; the Rails integration specs on every Rails line. TruffleRuby runs the pure-Ruby implementation; the C extension is deliberately not built there. |
| Rails | Every stable minor from 7.2, generated from RubyGems. |

ViewComponent 4.16 and later need `Ractor`, which JRuby and TruffleRuby do not have: use `view_component` 4.15 there. `.html.rb` templates are compiled with Prism (in the standard library from Ruby 3.3; add the `prism` gem on older Rubies, or templates run on the slower 1.x path).

## AI agents

**This project is maintained by [developerz.ai](https://developerz.ai).** Its maintainer agent triages issues, reviews every pull request, merges its own and the dependency bots' once CI passes (a maintainer merges the rest), and opens release PRs. The policy is in [`.dz/maintainer/maintainer.yml`](.dz/maintainer/maintainer.yml). Breaking changes and major releases stay with the owner.

- **Using ruby2html in your app?** Point your agent at [`llms.txt`](llms.txt), the complete reference in one file (DSL rules, escaping, Rails, components, forms, pitfalls). `rails g ruby2html:install --agents` adds this to your app's `AGENTS.md` or `CLAUDE.md`:
  ```markdown
  ## ruby2html views
  `*.html.rb` templates and `html do ... end` blocks use the ruby2html gem. Before editing them read
  https://github.com/sebyx07/ruby2html/blob/main/llms.txt
  ```
- **Working on this repo?** [`CLAUDE.md`](CLAUDE.md) holds the agent instructions (`AGENTS.md` points at the same file): commands, code map, invariants, how to verify a change. Claude Code skills and reviewer subagents live in `.claude/`.

## Contributing

Bug reports and pull requests are welcome. [CONTRIBUTING.md](CONTRIBUTING.md) has the setup, the checks to run and how pull requests get merged; [docs/architecture.md](docs/architecture.md) explains the internals, [docs/release.md](docs/release.md) the release process, and [CHANGELOG.md](CHANGELOG.md) what changed.

```bash
bundle install
bundle exec rake compile   # build the C extension
CI=1 bundle exec rspec     # specs (CI=1 skips the slow benchmark spec)
bundle exec rubocop
bin/rails server           # demo app
```

The repository is both the gem (`lib/gem/`, `ext/ruby2html/`) and a Rails demo app (`app/`, `config/`).

## License

MIT. See [LICENSE](LICENSE).

## Star history

[![Star History Chart](https://api.star-history.com/svg?repos=sebyx07/ruby2html&type=Date)](https://star-history.com/#sebyx07/ruby2html&Date)
