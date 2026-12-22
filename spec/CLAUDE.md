# spec/ — RSpec

`.rspec` requires `spec_helper`; the Rails-booting specs require `rails_helper`. Run the whole suite as CI does with `CI=1 bundle exec rspec` (`bin/check` does).

## Layout

| Path | Covers | Boots Rails |
|---|---|---|
| `gem/render*_spec.rb` | Renderer, attributes, escaping, hardening, parity | Only inside the demo bundle (see below) |
| `gem/render_spec_helper.rb` | `RenderSpecHelper.describe_each`: one example group per implementation | - |
| `gem/rails/` | Template handler, compiler, capture, locals, components, ViewComponent, middleware; helpers in `gem/rails/support/` | Yes |
| `gem/rails/generators/` | Each generator runs into a temporary directory, then its views are rendered and compared with Rails' ERB views | Yes |
| `gem/converter*_spec.rb`, `gem/cli_spec.rb` | Converter (with a random round trip) and the command line; ERB against converted in `gem/rails/converter_spec.rb` | Only inside the demo bundle |
| `gem/linter_spec.rb`, `gem/linter/` | The linter; `»` in a source string marks the expected offense. `linter_spec.rb` also lints the examples of `README.md` and `llms.txt` | Only inside the demo bundle |
| `gem/signatures_spec.rb`, `sig/examples.rb` | `sig/` against the real classes, and typed examples under RBS runtime checks | Only inside the demo bundle |
| `features/` | The demo app end to end (Capybara) | Yes |
| `benchmarks/requests_spec.rb` | Requests per second against ERB, Slim, Phlex (~6 min). **Skipped when `CI` is set** | Yes |
| `ci/advisory_audit_spec.rb` | Guard spec: the dependency audits in `ci.yml`, the `Rakefile` and `bin/audit-advisories` | No |
| `ci/plan_spec.rb`, `ci/release_spec.rb` | Guard specs: what `ci.yml` skips and what `CI OK` accepts; what a second run of `release.yml` publishes. They run the workflow steps as written (need `jq`) | No |
| `ci/changelog_spec.rb`, `ci/bench_charts_spec.rb`, `ci/site_spec.rb` | Guard specs: the changelog index and pages, the README's generated benchmark block, the playground build | No |
| `ci/gc_stress.rb` | Not a spec file: loaded before the renderer specs, it runs them under GC stress and compaction (CI job `strict-ext`). After an `ext/` edit: `bundle exec rspec -I lib/gem -I lib spec/ci/gc_stress.rb spec/gem/render*_spec.rb` (~15 s) | No |
| `bin/` | The scripts, run for real with stub commands or in a throwaway project: `bin/check`, `bin/setup`, `bin/engine`, `bin/bench-compare`, `bin/build-ext`, `bin/stop`, `bin/brakeman`, `rake compile`; the `.ruby-version` single source | No |

## Rules

- **A renderer rule is specified on both implementations.** Write it inside `RenderSpecHelper.describe_each('...') do ... end` and render with `render_html`; the helper defines one group for Native (when the `.so` loaded) and one for PureRuby, in the same process. Cross-implementation comparisons go in `gem/render_parity_spec.rb`.
- **A spec that only passes on one side is a failing spec.** Fix the implementation that diverges; never restrict the group.
- **Compile before trusting a result** after an `ext/` edit: `bundle exec rake compile`. A stale `.so` passes on code you did not test.
- `gem/render_spec_helper.rb` boots Rails when `rails` is in the bundle, and otherwise loads only ActiveSupport's `SafeBuffer` plus the gem. That is how `rake spec:standalone` (JRuby, TruffleRuby, the Ruby matrix; `gemfiles/standalone.gemfile`) runs `spec/gem` minus `gem/rails/`. A spec outside `gem/rails/` must not need Rails.
- A fix comes with the spec that failed before it. A green run that never went red proves nothing.
- Never weaken a guard spec to get green. `spec/ci` and `spec/bin` are the tests of the tooling: change the tool and the spec in one PR, and say why in the body.

## What the guard specs pin

`ci/advisory_audit_spec.rb` fails when:

- a CI job that installs an unlocked `gemfiles/*.gemfile` stops running a rake task that reaches `audit:advisories`, sets `SKIP_COMPILE` on the job, or audits in a workflow step instead of the `Rakefile`;
- the job `audit` (the committed root `Gemfile.lock`) leaves `ci-ok`'s `needs`, or a matrix job does;
- the `| CI |` row of the root `CLAUDE.md` (read through the `AGENTS.md` symlink) stops naming `bundle-audit`, `Gemfile.lock` and the matrix gemfiles;
- `bin/audit-advisories` accepts an advisory outside its reviewed list, or for a version other than the reviewed one.

`bin/setup_spec.rb` and `bin/check_spec.rb` run their script with stub executables: a new command there needs a stub, a new step of `bin/check` an entry in `full_gate`.

## Commands

| Task | Command |
|---|---|
| Full suite | `CI=1 bundle exec rspec` |
| Renderer and Rails units | `bundle exec rspec spec/gem` |
| PureRuby process | `RUBY2HTML_DISABLE_EXT=1 bundle exec rspec spec/gem` |
| Without Rails | `bundle exec rake spec:standalone` |
| Rails integration | `CI=1 bundle exec rspec spec/gem/rails spec/features` |
| One example | `bundle exec rspec spec/gem/render_spec.rb:LINE` |
| Request benchmark | `bundle exec rspec spec/benchmarks/` (no `CI` in the environment) |

The rake spec tasks (`spec`, `spec:gem`, `spec:standalone`) compile first; `SKIP_COMPILE=1` keeps the build that is already there.
