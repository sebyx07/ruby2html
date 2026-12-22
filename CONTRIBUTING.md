# Contributing

Bug reports and pull requests are welcome at https://github.com/sebyx07/ruby2html. AI-assisted contributions are welcome too; the same checks apply.

## Setup

Requirements: Ruby (see `.ruby-version`; gem supports `>= 3.1`), a C compiler (`build-essential` on Debian/Ubuntu), SQLite (demo app).

```bash
bundle install
bundle exec rake compile      # builds ext/ruby2html -> lib/ruby2html/ruby2html.so
CI=1 bundle exec rspec        # CI=1 skips the ~6 minute benchmark spec
RUBY2HTML_DISABLE_EXT=1 bundle exec rspec spec/gem   # pure-Ruby implementation
bundle exec rubocop
```

`bin/check` runs the whole pre-PR gate in one command (`bin/check fast` for the inner loop: compile, RuboCop, `spec/gem`); `bin/check --help` lists what each mode covers and what only CI runs.

`lefthook` (installed via the bundle) autocorrects staged Ruby files with RuboCop on commit once enabled with `bundle exec lefthook install`.

## Where things are

- Gem code: `lib/gem/ruby2html/` (renderer `render.rb`, pure-Ruby twin `render/pure_ruby.rb`), C extension: `ext/ruby2html/`.
- Demo Rails app (not packaged): `app/`, `config/`.
- Specs: `spec/gem/` (renderer, tools; Rails integration in `spec/gem/rails/`), `spec/features/` (demo app), `spec/benchmarks/`.
- Full map, rules and known sharp edges: [CLAUDE.md](CLAUDE.md) (`AGENTS.md` is a symlink to it) and its nested `CLAUDE.md` files. Internals: [docs/architecture.md](docs/architecture.md).

## Pull requests

1. Branch from `main`; keep PRs focused.
2. Add/adjust specs for any behavior change. Escaping changes need explicit specs.
3. C changes: recompile, keep `render/pure_ruby.rb` producing byte-identical output (parity specs), no new compiler warnings.
4. Performance claims: include before/after numbers (`bin/bench-compare`; `.claude/skills/benchmark/SKILL.md` has the procedure). The benchmark workflow comments the change against `main` on the PR. Claims in the README and `llms.txt` must match what that workflow measures.
5. Add a line to [docs/changelog/unreleased.md](docs/changelog/unreleased.md) for user-visible changes.
6. Update [llms.txt](llms.txt) if user-facing behavior changes.

The PR template carries this checklist. Releases are done by the maintainer following [docs/release.md](docs/release.md).

## Style

rubocop-rails_config (`.rubocop.yml`): single quotes, `# frozen_string_literal: true`, nested `module`/`class`, Rails-style indented private methods. C: gnu99, `-Wall -Wextra` clean, `size_t` for lengths.

## License

By contributing you agree your contributions are licensed under the MIT License.

## How PRs get merged

This repo is maintained by [developerz.ai](https://developerz.ai). Its agent reviews every PR, may request changes, and merges every PR (contributors, members, bots) once you mark it ready for review and the `CI OK` check passes; keep it a draft until then (policy: `.dz/maintainer/maintainer.yml`). Commit with an email linked to your GitHub account. Changes to CI, release or publishing automation (`.github/`, `bin/`, the gemspec, `Ruby2html::VERSION`) are made by the owner only.

