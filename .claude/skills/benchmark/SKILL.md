---
name: benchmark
description: Measure ruby2html rendering performance and compare before/after a change (C extension, pure-Ruby twin, render.rb, template handler, components). Use when a change claims or may affect speed, or when the user asks to benchmark, profile or compare against ERB/Slim/Phlex/ViewComponent.
---

# Benchmark ruby2html (before/after)

Project rule: speed over memory. Perf claims need numbers from the same machine, Ruby and YJIT state.

## Tools

| Command | Measures |
|---|---|
| `bin/bench-compare [REF]` | **before/after**: every `bench/*.rb` on the working tree against a ref (default `origin/main`), with a verdict per benchmark: faster, slower or noise. `--only REGEXP`, `--pure`, `--rounds N`, `--json` |
| `bundle exec rake bench` | compiles, runs every `bench/*.rb` |
| `bundle exec ruby bench/render_bench.rb` | full page render vs Phlex / Erubi, plus allocations per render |
| `bundle exec ruby bench/template_bench.rb` | a compiled `.html.rb` template vs the same page in Erubi, plus allocations |
| `bundle exec ruby bench/tag_bench.rb` | per-tag cost for common call shapes |
| `bundle exec ruby bench/escape_bench.rb` | escaping throughput, clean/dirty, short/long |
| `bundle exec rspec spec/benchmarks/` | request-level through the demo app: ERB, Slim, `.html.rb`, ViewComponent, Phlex (10 s warmup + 60 s each, ~6 min; skipped when `CI` is set) |

Variants: `--yjit` (or `RUBY_YJIT_ENABLE=1`), `RUBY2HTML_DISABLE_EXT=1` (pure Ruby), `BENCH_TIME=5` (seconds per ips run), `RUBY2HTML_NO_SIMD=1 bundle exec rake compile` (scalar escape path; recompile normally afterwards). Read each script's header for its options.

## Procedure

1. Record environment: `ruby -v` (shows `+YJIT`), `uname -m`, which variant flags were used.
2. `bin/bench-compare [REF]`, and again with `--pure`. It exports the ref with `git archive`, builds both sides and interleaves the rounds: no worktree, no stash, no recompile of the checkout.
3. "noise" means "no measurable change", whatever the percentage says. A difference you expect but do not see: `--only` that benchmark with `--rounds 20`, on a quiet machine.
4. Check the allocation column for regressions too: it does not depend on the load.
5. Correctness: `CI=1 bundle exec rspec`.
6. Report a table: benchmark, before, after, ratio, error; environment line. Never round away regressions.

README tables are updated only when the maintainer asks, with the environment line.
