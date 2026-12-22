# .github/ — CI, canary, benchmarks, release

Outside contributors do not change `.github/`, `bin/`, the `Rakefile` release tasks, the gemspec or `Ruby2html::VERSION` (owner only; dependency-bot bumps exempt): `.dz/maintainer/maintainer.yml`.

## Workflows

| File | Trigger | Does |
|---|---|---|
| `workflows/ci.yml` | pull request, push to `main`, manual | The gate. Ends in the aggregate job **`CI OK`** |
| `workflows/canary.yml` | monthly cron (the 1st), manual | CRuby, JRuby and TruffleRuby head, and Rails edge. **Not** part of `CI OK`; the monthly `improve` checkup (`.dz/schedules/improve.md`) reads it and fixes what it finds |
| `workflows/benchmark.yml` | pull request and push to `main` that touch what a benchmark measures (`lib/gem/` without the command line tools, `ext/ruby2html/`, `bench/`, `bin/bench-report`, `bin/rails`, the Rakefile, `app/`, `config/`, `db/`, the bundle, `.ruby-version`; never a `CLAUDE.md`), manual | Non-gating. Renders a table into the job summary and uploads JSON per architecture; a PR gets one sticky comment per architecture with the delta against `main`. Repository variable `BENCH_RUNNER` selects a self-hosted runner for stable numbers |
| `workflows/release.yml` | push to `main` touching `lib/gem/ruby2html/version.rb`, manual | Verify, publish both gems, tag, GitHub release |
| `workflows/pages.yml` | pull request and push to `main` that touch `site/`, `bin/build-site`, `lib/gem/` or `.ruby-version`, manual | The playground: builds it, runs it in ruby.wasm (`site/smoke.mjs`) and, on `main`, deploys it to GitHub Pages if the owner has set Pages' source to "GitHub Actions". Runs on `main` wait for each other, so an older commit never replaces a newer one. **Not** part of `CI OK` |
| `dependabot.yml` | weekly, Monday | bundler, github-actions, devcontainers and docker: minor+patch as one PR per ecosystem, security updates batched into one more, majors individually, at most 3 open version-update PRs per ecosystem (security updates have Dependabot's own cap), 14-day cooldown (security updates skip it). The maintainer agent is the only merger; there is no auto-merge workflow |
| `../bin/bench-charts` | by hand, after `bin/bench-report run docs/benchmarks/x86_64-linux.json` | Not a workflow: redraws `docs/benchmarks/*.svg` and the README Performance block from that committed run. `--check` (run by `spec/ci/bench_charts_spec.rb`, so by `bin/check`) fails when they drift |
| `zizmor.yml` | - | Reviewed exceptions for the workflow security linter, each with its reason |

## `ci.yml` jobs

| Job | Checks |
|---|---|
| `plan` | Decides what the run tests, in one checkout. `code=false` when every changed path is `*.md` or under `docs/`; `ext=false` on a pull request whose paths all are on its list of paths that cannot matter on another platform (an unknown path counts as native); `rubies` and `rails`, the two matrices. A diff it cannot read means "everything changed"; a version list it cannot read fails the job |
| `workflows` | actionlint and zizmor on `.github/workflows`; `bin/repo-guards` |
| `check` | **`bin/check`, the local gate**, on `.ruby-version` with the committed `Gemfile.lock`: repo guards, `bundle-audit`, `rake compile`, RuboCop, the full RSpec suite, Brakeman, `rake smoke`. The only place RuboCop and Brakeman run in CI |
| `audit` | `bundle-audit check --update` on the committed root `Gemfile.lock`, with plain RubyGems and no bundle |
| `gem-specs` | Per engine and version, `gemfiles/standalone.gemfile` (unlocked, no Rails): `rake spec:standalone`, the same with `RUBY2HTML_DISABLE_EXT=1` (CRuby; JRuby on `main` only), and `bin/gem-smoke` with plain RubyGems. CRuby from the gemspec floor (`bin/ruby-versions`), JRuby (Java escaper, `-java` gem), TruffleRuby (native and `+graalvm`) |
| `rails` | `spec/features spec/gem/rails` per Rails line and engine, `gemfiles/rails.gemfile` (unlocked, `RAILS_VERSION`). CRuby runs them twice, with the C extension and with `RUBY2HTML_DISABLE_EXT=1`. JRuby runs the lines `activerecord-jdbcsqlite3-adapter` has a release for, prereleases included (`bin/rails-versions --jruby`). `gemfiles/rails_common.rb` holds view_component below 4.16 off CRuby (it needs `Ractor`). Critical path of a pull request: JRuby, so it runs with `--dev` |
| `native` | Skipped when `ext` is false, like `musl`: `rake spec:standalone` and `bin/gem-smoke` on Linux arm64 (gcc), macOS arm64 (clang) and Windows (mingw-ucrt) |
| `musl` | The same in the official Alpine image of `.ruby-version` |
| `strict-ext` | `bin/build-ext --werror` with gcc and with clang; on that build `spec/gem` (the Rails specs too, so it does not follow `ext`), then the renderer specs under GC stress and compaction (`spec/ci/gc_stress.rb`) |
| `sanitizers` | `bin/build-ext --sanitize`, then `spec/gem` with ASAN and UBSAN preloaded (`use_sigaltstack=0`) |
| `ci-ok` (`CI OK`) | Fails unless every job above succeeded. Cancelled counts as failed, and so does skipped, unless the plan says to skip exactly that job |

What runs when:

| | `workflows`, `check` | `audit`, `strict-ext`, `sanitizers` | `gem-specs`, `rails` | `native`, `musl` |
|---|---|---|---|---|
| Docs only | yes | - | - | - |
| Pull request | yes | yes | Oldest and newest CRuby and Rails, newest JRuby and TruffleRuby | When `ext` is true |
| Push to `main`, manual | yes | yes | Every line | yes |

## Rules

- **The ruleset `main-protection` requires only `CI OK`.** Never rename that job (`bin/repo-guards` fails when the name is gone). A new job goes into `ci-ok`'s `needs`, or it gates nothing, and runs always or by `if: needs.plan.outputs.code == 'true'` (or `ext`). `spec/ci/plan_spec.rb` runs the plan and the `CI OK` script as written and fails when one of these slips. Live ruleset: `gh api repos/sebyx07/ruby2html/rulesets`.
- **`bin/check` is the `check` job.** Add a check to `bin/check`, not as a second workflow step, so local and CI cannot drift; `bin/repo-guards` fails when `ci.yml` stops running the bare `bin/check` or `bin/repo-guards`, or when `bin/check` stops running `bin/repo-guards`.
- Every job is required. No `continue-on-error`, no allowed failures. A flaky job is fixed or quarantined with an issue.
- **Dependency audits.** The root `Gemfile.lock`: jobs `audit` and `check`. The unlocked matrix gemfiles write their lockfile during the job (`gemfiles/*.lock`, gitignored); `rake audit:advisories` (`bin/audit-advisories`) audits that resolved set, riding on `rake compile` and on the spec tasks, so `SKIP_COMPILE=1` cannot drop it. Never move that audit into a workflow step, never set `SKIP_COMPILE` on a matrix job: `spec/ci/advisory_audit_spec.rb` fails.
- **Accepted advisories** live in `bin/audit-advisories`, by advisory id, scoped to the exact reviewed version of the floor lines the matrix resolves on purpose. A moved resolution drops every exception and fails the audit until the list is reviewed again. Never widen the list to get green.
- The matrices here and in `canary.yml` are the only place supported versions are listed. Docs link here; never copy the list. CRuby and Rails lines are generated; the JRuby lines are written out in the `plan` job (JRuby 9.4 implements Ruby 3.1: it goes when the gemspec floor moves).
- **Actions are pinned to a commit SHA** with the version in a trailing comment; `persist-credentials: false` on every checkout; top-level `permissions: contents: read`, widened per job only (`release.yml`: `contents`, `id-token` and `attestations: write` on the publish job; `benchmark.yml`: `pull-requests: write` for the sticky comment; `pages.yml`: `pages` and `id-token: write` on the deploy job). zizmor fails the build otherwise. A new exception goes in `zizmor.yml` with its reason.
- Steps that repeat are YAML anchors (`*checkout`, `*ruby`, `*matrix-ruby`), so a pin appears once per kind of step. A job with a Ruby matrix names it `matrix.ruby`.
- A new CRuby line joins the matrix the day it is released. Until the `ruby/setup-ruby` pin knows it, its latest preview runs under that name: bump the pin.
- A `.ruby-version` bump can need a newer `ruby/setup-ruby` than the 14-day cooldown has proposed: bump the pin (SHA and version comment) in the same PR.
- No expression interpolation inside `run:`; pass `${{ ... }}` through `env:`.
- A red canary never blocks a PR; fix it in its own PR before the upstream release ships.

Before pushing a workflow change, from the repository root:

```bash
docker run --rm -v "$PWD":/repo -w /repo rhysd/actionlint:1.7.12
pipx run zizmor==1.33.1 .github/workflows
bin/repo-guards
```

The versions are the ones the `workflows` job of `ci.yml` runs; change them there and here together.

## Release lane

Source of truth: `docs/release.md`. Prepare with skill `release`.

1. PR titled `release: <version>`, nothing in it but what `bin/prepare-release <version> 'summary'` writes: `VERSION`, `docs/changelog/<version>.md` with the unreleased notes, its row in `CHANGELOG.md` (an index), the versions placeholder in `ISSUE_TEMPLATE/bug_report.yml`. Check: `bin/changelog-notes <version>` prints the notes.
2. `CI OK` green, merge. **The merge is the release.**
3. `release.yml`: `version` (are the tag `v<VERSION>` and its GitHub release still missing?) then `test` (changelog page, compile, RSpec, RuboCop, `rake smoke`) and `jruby` (builds the `-java` gem), then `release` (environment `release`): stops when the tag exists on another commit; signed build provenance for both gems, RubyGems trusted publishing through OIDC, no API key (the `-java` gem, then the C-extension gem; one RubyGems already serves is skipped when its checksum is ours and stops the run when it is not), then the tag and the GitHub release with notes from `bin/changelog-notes`, unless they exist (a draft that a stopped run left is completed).

Rules:

- Never `gem push`, `rake release`, `gh release create`, or push a `v*` tag. The tag is an output of the release, created after RubyGems has the gems.
- A merge that does not change `version.rb` publishes nothing. Do not write "released" until `gem list -r ruby2html` shows the version.
- A published version is never pushed again, and never bumped past to repair it. Recovery for a run that failed before or after publishing: `docs/release.md`, section "After". `gem yank`: the owner only.
- The weekly `release-due` checkup (`.dz/schedules/release-due.md`) decides when a release PR is opened; a fix for a published high, critical or KEV-listed advisory in what ships is the one release the owner may cut off-cycle. A major release is the owner's call.
- One-time owner setup: the RubyGems trusted publisher (repository `sebyx07/ruby2html`, workflow `release.yml`, environment `release`) and the ruleset requiring `CI OK`.
