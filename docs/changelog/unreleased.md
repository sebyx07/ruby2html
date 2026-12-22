# Unreleased

Fixes fragment caching and Rails helpers with blocks in `.html.rb` templates, renders pages with many tags 3x to 4x faster, and adds SVG, custom elements, a converter from ERB, a linter, Rails generators and editor support. Most apps upgrade without a change; check the two bold items under "Changed" first.

## Added

DSL:

- Tags `hgroup`, `math`, `menu`, `search`, `selectedcontent`, `slot` and `svg`: every element of the HTML standard now has a method.
- `svg(viewBox: '0 0 24 24') { |s| s.path d: '...' }`: a builder with every SVG 2 element, in snake_case (`s.linear_gradient`).
- `custom_element('sl-button', 'Save', variant: 'primary')` for any other element, `doctype`, and `html_comment(text)`.
- Conditional classes and style Hashes: `class: ['btn', { active: @on }]`, `class: { active: @on }`, `style: { font_size: '12px' }`.

Rails:

- `cache`, `cache_if` and `cache_unless` work in templates, components and `html` blocks, `concat` in templates and `html` blocks.
- `Ruby2html.register_output_helper :turbo_frame_tag`: your own list of helpers that write themselves, as `link_to` does. The fields of a form builder that such a helper yields (`simple_form_for`) do too.
- `Ruby2html::Component` works without Rails (`CardComponent.new(title: 'Hi').render_in`) and has `render?`, `yield` as another way to write `content`, `capture`, `content_for`, `provide`, `cache`, `cache_if` and `cache_unless`.
- Generators: `rails g ruby2html:install` (`--agents` also tells coding agents about `llms.txt`) and `rails g ruby2html:component Card title body:text`. With `config.generators.template_engine :ruby2html`, which `install` sets (in API-only apps for mailers alone), `rails g scaffold`, `controller`, `mailer`, `authentication` and `view_component:component` write `.html.rb` views.
- `Ruby2html::TestHelpers` (`render_component`, `render_html`, `page`, `rendered`) for RSpec and Minitest, with or without Rails.
- Click to source: with `config.ruby2html.source_locations = true` in development, hold Alt and click an element to open the template line that wrote it in your editor. It puts file names into the page, so an app with it on does not boot in production.

Tools:

- `ruby2html convert` (`Ruby2html::Converter`) turns HTML and ERB into ruby2html code, and reports what it cannot convert faithfully, with the line and the reason.
- `ruby2html lint` (`Ruby2html::Linter`) finds what ruby2html code gets wrong silently: dropped helper values and strings, ignored content, invalid or duplicate attributes, escaped `script` code, possible XSS (values in SVG scripts included) and user-controlled URLs. Text, JSON or GitHub annotations; exit status 1 on offenses.
- `ruby2html render page.rb` prints the HTML of a file of ruby2html code, without Rails.
- RBS signatures for the public API, with a description of every tag, for editors and type checkers.
- Released gems carry a signed build provenance attestation (`gh attestation verify`).

## Changed

- **The new tag names win over helpers of the same name.** A `.html.rb` template that calls a helper `menu`, `search`, `slot`, `svg`, `math`, `hgroup`, `selectedcontent`, `doctype`, `html_comment` or `custom_element` by its bare name now gets the tag: write `self.menu`. In a ViewComponent `html { }` block, write `component = self` before the block and `component.menu` inside it. Locals, and methods that a `Ruby2html::Component` defines, still win.
- **`class:` and `style:` given a Hash** produce class names and declarations instead of `class-active="..."` and `style-color="..."` attributes. `data:`, `aria:` and other Hashes expand as before.
- A Hash inside an Array gives its truthy keys as tokens, in every attribute: `'data-controller': ['menu', { search: @searchable }]`. It was written as `{search: true}`.
- A `Ruby2html::Component` with a `render?` method that returns false renders nothing. The method was ignored before.
- `capture` and `content_for` in a `.html.rb` template are ActionView's own. Inside the block of `with_output_buffer`, a method private to Rails, they no longer collect tags: use `capture` in its place.
- `HtmlBeautifierMiddleware` leaves the contents of `<script>` and `<style>` exactly as they are.
- `.html.rb` templates with many tags render 3x to 4x faster than in 2.1.1, with the C extension and on the pure-Ruby renderer: literal markup is generated once, when the template compiles, and tags with attributes no longer allocate a Hash. Output is unchanged. With YJIT, partials and collections of a few tags are 10% to 25% faster too.
- What got slower: making Rails' captures and caching see the tags costs a little per render. A `Ruby2html::Component` of one or two tags rendered from ERB takes 0.3 to 0.4 µs longer with YJIT (12% to 23%); without YJIT small partials, components and ViewComponents take 1 to 4 µs longer, a ViewComponent with a block up to 8 µs. Compiling a template takes 2 to 3 times as long, about 1 ms for a page of 50 lines.
- The C extension also renders pages outside templates (`Render.new { }`, large components) 1.3x to 1.5x faster: buffer writes are inlined and escaping is a single pass. Short strings and strings with many escapes gain most.
- The JRuby escaper is up to about 3x faster on longer strings.
- `require 'ruby2html'` is 2 to 2.5 times faster with the C extension.
- One huge page rendered by a component class no longer makes every later render of that class allocate as much.
- The C extension is now tested on Windows and Alpine Linux too, and the Rails integration on TruffleRuby and on JRuby with Rails 8.0 and 8.1.

## Fixed

- Installing the gem without a C compiler failed, instead of falling back to the pure-Ruby renderer. (RubyGems still needs `make`.)
- `cache` blocks in `.html.rb` templates and components rendered nothing when the fragment was read from the cache.
- Tags in the block of a Rails helper were printed before the helper's element instead of inside it: `content_tag`, `tag.section`, `form_tag`, `field_set_tag`, `label_tag`, `time_tag` and every other helper that captures a block. The same for ViewComponent slots filled from a template, and for `capture`, `content_for` and `provide` in components and `html` blocks.
- `concat` in a template wrote nothing.
- A form builder passed to a partial or a ViewComponent wrote its fields in the wrong place, and labels and boxes of `f.collection_check_boxes` and `f.collection_radio_buttons` blocks were lost.
- Objects whose `to_s` is `html_safe`, such as Action Text's `post.body`, are inserted as markup, as in ERB, instead of being escaped.
- Pure-Ruby renderer (JRuby, TruffleRuby): a `throw` out of an attribute's `to_s` left a half-written tag that turned what followed into markup.
- Pure-Ruby renderer: content or token Arrays that refer to the output buffer itself render as in the C extension.
- Layouts and other `.html.rb` templates with `yield` ran in the slower compatibility mode, with the renderer as `self`.
- A template whose last line ends in a shorthand argument (`render 'form', post:`) rendered an empty page.
- `render stream: true` with an `.html.rb` layout and an ERB page sent an empty page.
- A template with one `end` too many could render an empty page instead of raising a syntax error.
- `.html.rb` files beside the components of an engine, or in another autoload path outside `app/`, stopped the app from booting.
- A component rendered on a view that requests share (`ApplicationController.helpers`) no longer sees the `content_for` of another render, nor leaves its own there.
- Instance variables whose names start like the renderer's own, such as `@root_category` or `@context_id`, were nil in `html { }` blocks.
- A `Ruby2html::Component` rendered inside a ViewComponent got that ViewComponent as `helpers`, so the app's own helpers raised. If you worked around it with `helpers.helpers.x`, write `helpers.x`.
- `render SomeComponent.new` in a `Ruby2html::Render.new { }` block without a view raised `NoMethodError`.
- On Ruby 3.3 with the Prism it ships, templates with `Some::Class.new { }` did not compile.
- With GC compaction on Ruby 3.2 and 3.3, an attribute name could come out as garbage.
- Templates that start with `=begin` or contain `__END__` raised a syntax error, and a shorthand argument named like a tag (`foo(title:)`) was not found.
- Rails' development error page showed the generated code, one line off, instead of the template.
- `HtmlBeautifierMiddleware` raised on invalid UTF-8, mixed encodings, frozen headers and HTML that htmlbeautifier cannot parse; it also re-indented 206 responses and sent `Content-Length: 0` for HEAD.
- `Ruby2html.escape_html` returns a frozen clean string with invalid UTF-8 as it is on TruffleRuby too, not a copy.
- On Rails 8.2, apps that eager-load got a deprecation warning at boot about the dependency tracker.
