# lib/ — the gem's Ruby code

Only `lib/gem/**/*.{rb,tt}` (and `sig/`, `exe/`) ships in the gem (`ruby2html.gemspec`; `require_paths = ['lib/gem']`). The rest of `lib/` belongs to the checkout: `lib/ruby2html/ruby2html.so` is `rake compile` output (gitignored, found by `render.rb` through `require_relative`), `lib/tasks/` and `lib/assets/` are the demo app's. Never glob all of `lib/` into the gemspec.

## Code map (`lib/gem/`)

| File | Responsibility |
|---|---|
| `ruby2html.rb` | Entry point: eager-loads only `version` and `render`; everything else is `autoload`ed; `register_output_helper`; requires `railtie` only when ActiveSupport is loaded |
| `ruby2html/render.rb` | Loads Native (or PureRuby) into `Ruby2html::IMPLEMENTATION`; `load_native_extension` returns false on JRuby and TruffleRuby; `Ruby2html.native?`, `Ruby2html.escape_html`; `SvgTag`; `Render`: `HTML5_TAGS`, `VOID_ELEMENTS`, `DSL_METHODS`, defines the tags on the active implementation through `define_tag`, includes the implementation; `render`, `method_missing` to the context, Rails helper wrappers, ivar copying |
| `ruby2html/render/pure_ruby.rb` | Ruby twin of Native: tag methods, `plain`, `component`, `doctype`, `html_comment`, `custom_element`, text and attribute rules, `escape_html`. `escape` picks the fastest escaper available: ERB's C escaper on CRuby, `Ruby2html::JavaNative` on JRuby, else a regex. All byte-identical |
| `ruby2html/railtie.rb` | `TemplateHandler` for `.rb` templates: compiled strategy through `TemplateCompiler` (the template runs with self = view or component, renderer in `@__r2h`); closure fallback when Prism is missing or the parse fails (`instance_exec` on a `Render`, with ivar copying); filename annotations; Zeitwerk ignores `app/**/*.html.rb` |
| `ruby2html/rails_components/template_compiler.rb`, `template_collector.rb` | Prism rewrite of receiverless tag, `plain`, `component`, `render` and helper calls. Prism is required lazily on the first compile (`available?`); the Railtie's `before_eager_load` loads it at boot in eager-loading apps |
| `ruby2html/rails_components/tag_folder.rb`, `render/compiled_tag.rb` | Folding: literal parts of a tag call are rendered at compile time by the real renderer; `__r2h_html` and `__r2h_tag` (twin of `ext/ruby2html/compiled_tag.c`) write the rest without an attributes Hash |
| `ruby2html/rails_components/template_helpers.rb`, `output_helpers.rb` | Receiver for the helpers that write themselves in compiled templates; `Ruby2html.register_output_helper` adds to them |
| `ruby2html/rails_components/output_bridge.rb`, `output_bridge/buffers.rb` | Makes ActionView's `capture`, `content_for` and fragment cache see what tags write: a buffer subclass, in place only while ruby2html code runs, and one check in `ActionView::Base#_run`. All nested ruby2html code writes to one String: never give a nested render its own while a bridge is open |
| `ruby2html/source_locations.rb`, `source_locations/middleware.rb`, `rails_components/source_stamp.rb` | Click to source: development only, loaded only when the option is on |
| `ruby2html/svg.rb` | `Ruby2html::SVG`: the builder `svg { \|s\| }` yields; each method calls `custom_element` |
| `ruby2html/cli.rb` | `Ruby2html::CLI`, behind `exe/ruby2html`: subcommands, exit codes 0/1/2, quiet on a broken pipe |
| `ruby2html/converter.rb`, `converter/**` | HTML/ERB to ruby2html: `Source`, `Erb` (tags), `RubyCode` (all tags as one Prism program), `Parser` (tree), `Whitespace`, `Scopes` (variables, `next`), `EndTags`, `Emitter`; `Command` is `ruby2html convert`, `TargetFile` writes safely |
| `ruby2html/linter.rb`, `linter/**` | `ruby2html lint`: `Regions` finds the renderer code, `Walker` tracks what becomes of each value, one class per rule in `linter/rules/`; helper names in `linter/names.rb` |
| `ruby2html/test_helpers.rb` | `Ruby2html::TestHelpers` for users' RSpec and Minitest suites |
| `generators/**` | Rails generators, found on the load path, never autoloaded; those Rails calls through `template_engine` are `hide!`-den. The demo app does not see them without `RUBYLIB=lib/gem bin/rails g ruby2html:component Card --pretend` |
| `ruby2html/rails_components/{base_component,form_builder_proxy,output_capture}.rb` | Call the real Rails helper, cut what its block wrote off the buffer, append the result; form builders whose fields write themselves |
| `ruby2html/component.rb` | `Ruby2html::Component`: includes the implementation directly (self = component); `view_template` / `call`, `render?`, `render_in(view_context = nil)`, `render_into(buffer, ...)` for nesting into a parent buffer, `helpers`, `content`, `capture`, `content_for`, `cache`, Rails helper wrappers |
| `ruby2html/component_helper.rb` | ViewComponent `html(&block)`; current renderer in `@__r2h` (saved and restored in `ensure`, fiber-safe, no `Thread.current`); `__ruby2html_renderer__`; private `method_missing` to the renderer |
| `ruby2html/rails_helper.rb` | `html(context, &block)` for ERB; `helper_method` when included in a controller |
| `ruby2html/html_beautifier_middleware.rb` | Development middleware; requires `htmlbeautifier` lazily and raises a helpful `LoadError` when it is missing |

The C side of the renderer: `ext/CLAUDE.md`.

## Rules

- **`pure_ruby.rb` and the C extension change together.** A text, attribute, tag, escaping or error rule lands on both sides in one change, with a spec in a `RenderSpecHelper.describe_each` group or `spec/gem/render_parity_spec.rb`. A start-tag exception rolls the buffer back to before the tag.
- **Tag methods:** at most one positional argument; with a block, the block wins; a block's return value counts only when the block wrote nothing (String, Symbol, Numeric); void tags ignore content and block.
- **Adding a tag:** `HTML5_TAGS` (and `VOID_ELEMENTS`) only. Skill `add-html-tag`.
- **Never add a public `Render` method named like a tag.** `Render#output` once hid `<output>`.
- **`method_missing` on the renderer** forwards only **public** context methods, and a forwarded return value is not appended.
- **Who is `self`.** Compiled `.html.rb` templates and `Ruby2html::Component` run with self = view or component (no forwarding). `ComponentHelper#html` blocks and the closure fallback run on the renderer, so **a tag name beats a same-named component method or slot** (`header` renders `<header>`).
- **Blocks given to Rails helpers** (`capture`, `content_for`, `content_tag`, `cache`, slots, ...) go through `OutputBridge`, never through a wrapper per helper. Bridges are linked through the view, never through thread or fiber state; one user's markup in another's page is the failure to look for in a change there.
- **`TemplateCompiler` keeps every line's number and every value's evaluation order.** `TagFolder` renders literal parts with the real renderer and leaves any call it can't prove identical. The compiler skips `def`, `class` and `module` bodies, explicit-receiver calls, and `Render.new { }` blocks (those run on their own renderer).
- **Keep `require 'ruby2html'` light:** no Prism, no ERB engine, no `htmlbeautifier` at load. New files are `autoload`ed.
- **Helper output in `rails_components/`** is `html_safe`-aware: never double-escaped, never under-escaped.
- **No runtime dependency** in the gemspec. `htmlbeautifier` is optional and lazy.
- RuboCop `TargetRubyVersion` is the gemspec floor: no syntax newer than that in `lib/gem/`.

## Public API (a contract)

`Render.new(ctx, &blk)`, `#render`, `#plain`, `#component`, the tag methods, `Ruby2html.escape_html`, `Ruby2html.native?`, `Ruby2html::Component`, `RailsHelper#html`, `ComponentHelper#html` and `#__ruby2html_renderer__`, the `.rb` template handler, `HtmlBeautifierMiddleware`, `Ruby2html.register_output_helper`, `Ruby2html::SVG`, `Ruby2html::TestHelpers`, `Converter.convert`, `Linter.lint`, the `ruby2html` command's options and exit codes, the generators' names and options, `config.ruby2html.*`.

A public API change updates `sig/ruby2html.rbs`; a tag change runs `bin/generate-sig`. `spec/gem/signatures_spec.rb` fails otherwise.

Breaking any of these: the owner decides first; then an "Upgrading" section in `docs/changelog/unreleased.md` and a major bump. User-visible behavior change: `docs/changelog/unreleased.md` and `llms.txt`.

## Verify

| Changed | Run |
|---|---|
| `render.rb`, `render/pure_ruby.rb` | `CI=1 bundle exec rspec spec/gem`, then `RUBY2HTML_DISABLE_EXT=1 bundle exec rspec spec/gem`; `bundle exec rake bench` when on a hot path |
| `railtie.rb`, `rails_components/**`, `component.rb`, `component_helper.rb` | `CI=1 bundle exec rspec spec/gem/rails spec/features`; try the demo pages with `bin/dev` |
| `html_beautifier_middleware.rb` | `bundle exec rspec spec/gem/rails/html_beautifier_middleware_spec.rb` |
| `version.rb` | Only in a release PR: `.github/CLAUDE.md` |
| `converter/**`, `linter/**`, `cli.rb` | `bundle exec rspec spec/gem/converter*_spec.rb spec/gem/linter spec/gem/linter_spec.rb spec/gem/cli_spec.rb`; converter: also `spec/gem/rails/converter_spec.rb` |
| `generators/**` | `bundle exec rspec spec/gem/rails/generators` |
| Anything | `bin/check` before the PR |
