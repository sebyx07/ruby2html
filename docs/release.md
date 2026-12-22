# Release checklist

Releases go to RubyGems (`ruby2html`) and are tagged `vX.Y.Z` on GitHub (`sebyx07/ruby2html`).

**Merging a version bump to `main` is the release.** When `lib/gem/ruby2html/version.rb` changes on
`main` and `vX.Y.Z` is not tagged and released yet, `.github/workflows/release.yml`:
1. checks that `docs/changelog/X.Y.Z.md` has notes, then runs compile, `rspec`, rubocop and `rake smoke`, plus a JRuby install;
2. signs a build provenance attestation for both gems and publishes them (RubyGems trusted publishing, GitHub environment `release`; no API key in the repo);
3. only then creates the tag and the GitHub release, with the gems attached and notes from `bin/changelog-notes`.

Check a downloaded gem: `gh attestation verify ruby2html-X.Y.Z.gem --repo sebyx07/ruby2html`.

Nobody tags or `gem push`es by hand. The developerz.ai maintainer agent judges each week whether a release
is needed and opens the release PR (`.dz/schedules/release-due.md`); a fix for a published high, critical or KEV-listed
advisory in what the gem ships is the one release the owner may cut off-cycle. A **major** release is the owner's call: the
agent never opens one.

## The release PR

1. Pick the version (SemVer): patch for fixes; minor for new tags/helpers/options, perf work or intentional output changes; major for removed or renamed public API, or a raised Ruby/Rails floor.
2. Read `docs/changelog/unreleased.md` as a user would: complete, true, and with an "Upgrading to X.0" section for a major.
3. `bin/prepare-release X.Y.Z 'one line for CHANGELOG.md'`. It sets `VERSION`, moves the unreleased notes to `docs/changelog/X.Y.Z.md`, adds the row to `CHANGELOG.md`, and refreshes the versions placeholder in `.github/ISSUE_TEMPLATE/bug_report.yml` (GitHub issue forms cannot derive it). It commits nothing.
4. Verify: `bundle exec rake compile && CI=1 bundle exec rspec && bundle exec rubocop && bundle exec rake smoke`.
5. One PR titled `release: X.Y.Z`, containing nothing else. Merge on green.

## After

- `gh run list --workflow release.yml --limit 1`; `gem list -r ruby2html` shows X.Y.Z; the GitHub release exists.
- Failed before publishing: fix on `main` and start the workflow by hand (`workflow_dispatch`); it releases whatever version is not tagged and released yet.
- Failed while or after publishing (one gem or both are out, or the tag or the GitHub release is missing or a draft): **Re-run failed jobs** on that run. It skips what is published and does the rest. It has the published files: the `-java` gem as an artifact of the run (kept 90 days), and the C-extension gem because two builds of one commit are the same file (RubyGems writes a fixed date into it). Not a new run: the jar in the `-java` gem is not reproducible, so a new build has another checksum, and the workflow stops at a published gem that is not the one it built.
- Stopped because the tag is on another commit: nobody but this workflow makes `v*` tags, so look at that commit first. If its run published a gem, re-run the failed jobs of that run. If RubyGems does not have the version, the tag is a mistake: the owner deletes it and re-runs the job.
- Never reuse or bump past a published version to "fix" it. `gem yank` only by the owner.

## One-time setup (owner)

- rubygems.org → gem `ruby2html` → Trusted publishers → GitHub Actions: repository `sebyx07/ruby2html`, workflow `release.yml`, environment `release`.
