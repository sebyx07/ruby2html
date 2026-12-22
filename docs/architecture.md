# Architecture

How ruby2html turns Ruby into HTML. Paths refer to `lib/gem/` and `ext/ruby2html/`. The authoritative rule text lives in the header comments of `ext/ruby2html/content.c`, `attributes.c`, `tag_render.c` and `html_escape.c`; `render/pure_ruby.rb` mirrors them.

## Layers

```
.html.rb template ──TemplateHandler──► compiled view method (self = view)  ─┐
ViewComponent + ComponentHelper#html ──► Ruby2html::Render (instance_exec) ─┼─► tag methods from IMPLEMENTATION
ERB html(self) { } (RailsHelper)     ──► Ruby2html::Render (instance_exec) ─┤     (Ruby2html::Native in C, or
Ruby2html::Component#view_template   ──► self = component                  ─┘      Ruby2html::PureRuby)
                                                                                    write into one UTF-8 String buffer
```

## Load sequence

1. `require 'ruby2html'` → `lib/gem/ruby2html.rb` requires only `version.rb` and `render.rb`. Everything else (components, `SVG`, the Rails glue, `TestHelpers`, `CLI`, `Converter`, `Linter`) is `autoload`ed on first use; with Rails, the Railtie loads what a page needs (`RailsComponents`, `Component`, `ComponentHelper`, `SVG` and Prism) in `before_eager_load`, so eager-loading apps pay at boot.
2. `render.rb` requires `render/pure_ruby.rb`, then tries the extension: `require 'ruby2html/ruby2html'` (installed gem: built into `lib/gem/ruby2html/`), else `require_relative '../../ruby2html/ruby2html'` (checkout: `rake compile` output in `lib/ruby2html/`). `RUBY2HTML_DISABLE_EXT=1` skips it, and so do JRuby (no C extensions; `pure_ruby.rb` loads the Java escaper `Ruby2html::JavaNative` from `ruby2html_jruby.jar` instead, built from `ext/java`) and TruffleRuby (pure Ruby by choice; `extconf.rb` does not build the extension there). On CRuby a `LoadError` prints one warning and falls back. Result: `Ruby2html::IMPLEMENTATION` = `Native` or `PureRuby`; `Ruby2html.native?`.
3. `Init_ruby2html` defines module `Ruby2html::Native` with the instance methods `plain`, `component`, `doctype`, `html_comment`, `custom_element` and the two that compiled templates call (`__r2h_html`, `__r2h_tag`), and the singleton methods `define_tag`, `escape_html`.
4. `Render` calls `define_tag(method, tag, void)` for every `HTML5_TAGS` entry on the active implementation, then `include IMPLEMENTATION`. (`spec/gem/render_spec_helper.rb` defines them on PureRuby too, to compare both in one process.) `svg` is the exception: `SvgTag#svg` passes the block a `Ruby2html::SVG` builder, whose methods call `custom_element`. `Ruby2html::Component` includes the same module.
5. With ActiveSupport loaded, `railtie.rb` defines `TemplateHandler` and registers it for `.rb` in `on_load(:action_view)`; with Rails, the Railtie makes Zeitwerk ignore `app/**/*.html.rb`.

## Tag methods and output rules

Every tag method reads the target buffer from `@current_output` of `self` (a `Render`, a `Ruby2html::Component`, or anything with that ivar) and writes straight into it:

1. `<tag` + attributes, then ` />` (void: done, content/block ignored) or `>`.
2. With a block: yield; if the buffer did not grow, append the block's return value when it is String/Symbol/Numeric. Without a block: append `content`.
3. `</tag>`; return `nil`.

Text (`content.c` / `__r2h_text`): `nil` → nothing; exact `String` → escaped; String subclass or other object that is `html_safe?` → raw; Symbol / Integer → escaped `to_s`; anything else → `to_s`, raw if the object or that String is `html_safe?`, else escaped. `plain(x)` applies the same rule; `component(x)` appends `x.to_s` raw.

Attributes (`attributes.c` / `__r2h_attributes`): `nil` omitted; `true` bare name / `false` omitted, except `data-*`, `aria-*`, `draggable`, `spellcheck`, `contenteditable` which get `"true"`/`"false"`; Hash expands with prefix (`data: { user_id: 1 }` → `data-user-id`, `_` → `-` only in nested keys), except for a top-level `class` (keys with a truthy value become tokens) and `style` (declarations, `font_size` → `font-size`), which are omitted when nothing is left; Array → space-joined escaped tokens, `nil`/`false` skipped, a Hash inside adds its truthy keys; otherwise `to_s` escaped. Names are validated (no control chars, space, `" ' < > / =`, not empty) and raise `ArgumentError`. Nothing is cached.

Escaping (`html_escape.c`): `& < > " '` → `&amp; &lt; &gt; &quot; &#39;`. One pass over 16-byte chunks with SSE2 (x86_64) or NEON (aarch64): each chunk is copied and classified, then its escapable bytes are replaced; the buffer grows on the way if the escapes need it. Shorter strings are loaded into a zero-padded chunk. Elsewhere, and with `-DR2H_NO_SIMD` (`RUBY2HTML_NO_SIMD=1 rake compile`), a byte loop. Input encodings: UTF-8/US-ASCII/BINARY copied as bytes, ASCII-only copied, others transcoded to UTF-8 (raises if impossible). `Ruby2html.escape_html` never returns the caller's mutable string.

C buffer handling (`buffer.h`): reserve (at least doubling capacity, to keep long renders linear), write, commit the length; inlined for an ordinary heap String, through libruby for one in any other state (embedded, shared, frozen, ...). Tag methods are C functions bound through a fixed pool of 200 trampolines (`R2H_MAX_TAGS`); names (tags and `custom_element`) are a letter followed by `[a-zA-Z0-9-]`, 64 bytes at most. IDs are interned at Init.

## `Ruby2html::Render`

State: `@context`, `@root` block, `@output` (`String.new(capacity: 4096, encoding: UTF_8)`), `@current_output`.

- `render` (no args): copy context ivars once (skipping `@_*` and the renderer's own `@output`, `@current_output`, `@context`, `@root`, compared as whole names), `instance_exec(&@root)`, return `@output` (wrapped in `ActiveSupport::SafeBuffer` when loaded).
- `render(*args, **opts, &blk)`: `plain(@context.render(...))`.
- Private `method_missing` forwards to the context if it publicly responds; return values are not appended.
- With ActionView: private `link_to image_tag form_with button_to` (`Render::OUTPUT_HELPERS`) → `RailsComponents::BaseComponent`.

## Rails

### Template handler (`.html.rb`)

`TemplateHandler.call(template, source)` picks a strategy:

**Compiled** (default; needs Prism and a parseable template). `RailsComponents::TemplateCompiler` walks the Prism AST and rewrites receiverless calls, skipping `def`/`class`/`module` bodies. Every line keeps its number and every value its evaluation order:

```ruby
div class: 'x' do      # => __r2h_renderer.div class: 'x' do
link_to 'Home', '/'    # => __r2h_helpers.link_to 'Home', '/'
render partial: 'nav'  # => __r2h_helpers.render partial: 'nav'
```

**Folding** (`tag_folder.rb`). The literal parts of a tag call are rendered once, at compile time, by the real renderer, so they follow every rule by construction. What is left goes positionally to two internal methods (`compiled_tag.c`, twin `render/compiled_tag.rb`), so no attributes Hash is allocated:

```ruby
p 'Hi', class: 'x'
# => __r2h_renderer.__r2h_html("<p class=\"x\">Hi</p>".freeze)
a t('.x'), href: url, id: 'n'
# => __r2h_renderer.__r2h_tag("</a>".freeze, (t('.x')), "<a href=\"".freeze, :"href", (url), "\" id=\"n\">".freeze)
```

A call that can't be proved identical (splats, block arguments, computed names, duplicate keys, invalid names, ...) is left as it is and only gets its receiver.

The generated method body (source starts on the first line):

```ruby
__r2h_prev = @__r2h; begin; __r2h_renderer = Ruby2html::Render.allocate; [__r2h_helpers = TemplateHelpers.new(__r2h_renderer, self); ]@__r2h = __r2h_renderer; __r2h_bridge = OutputBridge.open_template(self, __r2h_renderer, capacity); begin; <rewritten source>
;end; TemplateHandler.deliver(OutputBridge.template_result(__r2h_bridge, __r2h_renderer), output_buffer)     # or BEGIN/END filename comments when annotate_rendered_view_with_filenames
ensure
@__r2h = __r2h_prev
__r2h_bridge&.close
end
```

So the template runs with `self` = the view or component: ivars, locals, private helpers are native, nothing is copied. The renderer gets a String of its own (`capacity` comes from the size of the source) only when no ruby2html code is around; otherwise it writes to the end of theirs. The `__r2h_helpers` receiver is a `TemplateHelpers` (created only when the template uses one of its methods): it routes `link_to`, `button_to`, `image_tag` and `form_with` through `RailsComponents`, and writes `render` output into the buffer (a `Ruby2html::Component` straight into it, anything else through the view's `render`). `Ruby2html.register_output_helper` adds helpers to it.

**Closure** (no Prism, or parse failure so Ruby reports the syntax error): the source becomes the block of `Ruby2html::Render.new(self) do ... end` (1.x semantics: `instance_exec` on the renderer, ivars copied, `method_missing` to the view).

`handles_encoding?` is `false`, so ActionView transcodes the source first.

### Helper wrappers (`rails_components/`)

- `BaseComponent#render`: `@render.plain(@context.public_send(method, *args, **opts, &capturing(block)))`. `@render` is anything with `plain` and `current_output` (a `Render` or a `Ruby2html::Component`).
- `OutputCapture#capturing`: runs the block and cuts what it wrote off the end of the buffer (`OutputCapture.cut`), whichever component or block wrote it; returns that markup as `html_safe`, or the block's value if it wrote nothing (ActionView `capture` semantics). Nested tags therefore land inside the helper's markup.
- A form builder that a helper yields is wrapped in a `FormBuilderProxy`: `html_safe` String results are appended and `nil` returned, other results returned as is; nested builders are wrapped too.
- `OutputBridge` (`output_bridge.rb`, `output_bridge/buffers.rb`): ActionView's helpers with a block and its fragment cache ask the view's output buffer what a block wrote, while tags append to the renderer's String. While a template, an `html` block or a top-level component renders, the view gets a `TagBuffer`, which writes into the ruby2html String. Nested renders share the String of the outermost one and cut their result off its end, so tags, `concat`, cached fragments and form fields stay in order whichever template runs the block. Bridges are linked through the view, never through thread or fiber state; what starts to render in a view that another fiber or thread is using gets a copy of it. Outside that time the view has its own buffer back, so plain ERB runs ActionView's code. One check in `ActionView::Base#_run`, once per template, lets a block of tags passed into an ERB partial be captured; it is not installed when a Rails version changes that method's signature. A `Render.new(view) { }` used directly has no bridge; `html(view) { }` does.
- `SourceStamp` and `source_locations.rb` (development only, off by default): the compiler adds `data-r2h-source="path:line"` to each tag, a middleware serves the script that opens the editor. Off, the middleware is not installed and the compiled source is the same as without it.

### `RailsHelper#html(context, &block)`

`Render.new(context, &block).render` as `html_safe`, with an `OutputBridge` open; registered with `helper_method` when included in a controller.

## Components

### ViewComponent (`ComponentHelper`)

`html(&block)`: save `@__r2h`, set it to `Render.new(self, &block)`, render, restore in `ensure`. The renderer lives on the component (fiber-safe; no global state). Private `method_missing` forwards to `@__r2h` so component methods called during a render can emit tags; `respond_to_missing?` only claims the renderer's **public** methods (`public_method_defined?`, avoids recursion): `method_defined?` would also match protected ones, which `respond_to?` does not report and `method_missing` cannot call. The block runs on the renderer, so tag names shadow component methods/slots of the same name. Sidecar `.html.rb` templates use the template handler with `self` = component.

### `Ruby2html::Component`

Includes `IMPLEMENTATION` itself, so `view_template` (or `call`) runs with `self` = component and writes to `@current_output`.

- `render_in(view_context = nil, &block)` (Rails entry; without a view context it renders outside Rails): allocates a buffer pre-sized from the class's last output size (`__r2h_capacity`), calls `render_into`, returns a SafeBuffer.
- `render_into(buffer, view_context, content)`: swaps in buffer/helpers/content, calls the entry method (unless the class overrides `render?` and it returns false), restores in `ensure` (re-entrant).
- `render(component)` writes a nested `Ruby2html::Component` into the same buffer; other arguments go through `helpers.render` and are appended.
- `helpers` = view context (raises `Ruby2html::Error` without one); `content`, or `yield`, runs the caller's block: in place when it is ruby2html code, via `view_context.capture` when it comes from Rails' `render`.
- `link_to button_to image_tag form_with` → `RailsComponents` with the component as renderer.

## HtmlBeautifierMiddleware

Lazy-requires `htmlbeautifier` at construction (clear `LoadError` if absent). Beautifies only buffered (`to_ary`) `text/html` bodies with status ≥ 200 (not 204/206/304) and no `Content-Encoding`/`Transfer-Encoding`; joins chunks, beautifies, sets `Content-Length`, closes the original body. The contents of `script` and `style` are kept byte for byte; HTML it cannot parse is served unchanged and reported on `rack.errors`. Header lookup is case-insensitive.

## Command line tools

`exe/ruby2html` calls `Ruby2html::CLI.run(argv)`, which hands `convert` and `lint` to a `Command` class with the same signature (`.run(argv, stdin:, stdout:, stderr:)`, returning the exit status).

- `Converter`: `Erb` finds the tags, `RubyCode` parses the Ruby of all of them as one Prism program, `Parser` builds the tree, `EndTags`, `Whitespace` and `Scopes` check and adjust it, `Emitter` writes the code. It raises `Converter::Error` with the line where it can't write the same page.
- `Linter`: `Regions` finds the code that runs on a renderer, `Walker` visits it and tells each rule (`linter/rules/`) what becomes of every value; `Project` and `TypeIndex` find components and registered helpers across files.

## Demo app, specs, benchmarks

- `config/application.rb` loads the gem with `require_relative '../lib/gem/ruby2html'`.
- `BenchmarkController` renders `COMPLEX_DATA` via ERB, Slim, `.html.rb`, a ViewComponent (`BenchmarkComponent`), a `Ruby2html::Component` (`NativeBenchmarkComponent`) and Phlex; `spec/benchmarks/requests_spec.rb` compares them.
- `bench/render_bench.rb` (page render vs Phlex/Erubi, allocations), `bench/tag_bench.rb` (per-tag call shapes), `bench/escape_bench.rb` (escaping throughput), `bench/template_bench.rb` (a compiled `.html.rb` template vs ERB); `rake bench` runs all; `bin/bench-report` runs them plus the request comparison for the CI benchmark workflow.
- `spec/gem/render_spec_helper.rb` defines groups once and runs them for Native and PureRuby; `render_parity_spec.rb` compares outputs directly.

## Design constraints

- Speed over memory: one buffer per top-level render, direct writes from C, compile-time template rewriting, no per-call allocations on hot paths.
- Secure by default: text and attribute values escaped; raw only for `html_safe?` and `component`; attribute/tag names validated.
- Native and PureRuby are behaviorally identical; JRuby, TruffleRuby and failed builds run PureRuby.
- No runtime dependencies.
