---
name: add-html-tag
description: Add a new HTML element (standard, void, or hyphenated custom element like turbo-frame) to the ruby2html DSL as its own tag method, or a new element to the SVG builder, with specs and docs. Use when a tag method is missing (NoMethodError) or the user asks to support a new element.
---

# Add an HTML tag to ruby2html

Tags are data: `Ruby2html::Render::HTML5_TAGS` / `VOID_ELEMENTS` in `lib/gem/ruby2html/render.rb`. At load, `define_tag(method_name, tag, void)` is called on the active implementation (`Ruby2html::Native` in C, or `Ruby2html::PureRuby`). No C change is needed unless a limit is hit.

## Does it need a method?

- **Any element already renders by name:** `custom_element('sl-button', 'Save', variant: 'primary')`. A design system's elements belong there (or in a helper of the app), not in the list.
- **An SVG element** goes into `Ruby2html::SVG::ELEMENTS` (`lib/gem/ruby2html/svg.rb`) in its real camelCase; the builder method is its snake_case name. It is `custom_element` underneath, and `spec/gem/render_dsl_spec.rb` renders every entry.
- **Either way**, describe the element in `bin/generate-sig` (`HTML` or `SVG` table) and run it: `sig/` ships in the gem, and `spec/gem/signatures_spec.rb` fails when it is stale.
- **MathML children** have no builder: `math { custom_element('mi', 'x') }`.
- **A new element of the HTML standard**, or one this gem integrates with (`turbo-frame`), gets a tag method: the steps below. The standard's list: <https://html.spec.whatwg.org/multipage/indices.html#elements-3>.

## Steps

1. Add the tag as written in HTML (lowercase, hyphens allowed, e.g. `turbo-frame`) to `HTML5_TAGS`, keeping the list's ordering style. Method name = `tag.tr('-', '_')`.
2. Void element per the HTML spec (no closing tag)? Also add it to `VOID_ELEMENTS` (renders `<tag attrs />`, ignores content and block; `custom_element` with that name follows).
3. Limits (`ext/ruby2html/tag_render.c`): a name is an ASCII letter followed by letters, digits and `-`, 64 bytes at most (`R2H_MAX_TAG_NAME`; the pure-Ruby twin is `PureRuby::TAG_NAME`); at most 200 tags (`R2H_MAX_TAGS`, the trampoline pool). Raising a limit is a C change: update the macros, the trampoline list and the twin, and recompile.
4. Name clashes: the new method shadows any same-named method for code running on a `Render` or `Ruby2html::Component` (and wins over component methods/slots inside ViewComponent `html` blocks). Check `Render`/`Component` methods (`render`, `content`, `helpers`, `output`, `current_output`, `link_to`, `image_tag`, `form_with`, `button_to`, and everything in `Render::DSL_METHODS`) and common Rails helpers. `TemplateCompiler` picks the tag up automatically (it reads `HTML5_TAGS`), so in `.html.rb` templates a receiverless call of that name will now be rewritten to the tag; search the demo app and specs for existing uses, and name the new tag in the changelog so users can check theirs.
5. Specs: `spec/gem/render_spec.rb` already renders every entry of `HTML5_TAGS` on both implementations. Add one to a `RenderSpecHelper.describe_each` group only for behavior of its own.
6. Inline, inline-block or hidden in a browser? Add it to the lists of `lib/gem/ruby2html/converter/whitespace.rb`: `ruby2html convert` takes an unknown name for a block.
7. `bundle exec rake compile`, `CI=1 bundle exec rspec spec/gem`, `bundle exec rubocop lib/gem/ruby2html/render.rb`.
8. Docs: mention notable new tags in `llms.txt` (DSL rule 1); `## Added` in `docs/changelog/unreleased.md`.

## `svg` is special

`svg` is in `HTML5_TAGS` (so templates find it) but its method is `Ruby2html::SvgTag#svg` in `render.rb`, included into both implementations: a block that takes an argument gets a `Ruby2html::SVG` builder. A tag that yields something would need the same treatment; the methods made by `define_tag` never yield an argument.
