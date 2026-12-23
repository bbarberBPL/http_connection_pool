# Docs consolidation and Ruby 3.4 future-proofing implementation plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use
> superpowers:subagent-driven-development (recommended) or
> superpowers:executing-plans to implement this plan task-by-task. Steps use
> checkbox (`- [ ]`) syntax for tracking.

**Goal:** Lint as Ruby 3.4 and test on Ruby 3.3.14 and 3.4.13. Move the
cross-tool agent guide to a root `AGENTS.md`, leave `CLAUDE.md` as a thin
Claude-specific layer, and relocate the specs and plans to
`docs/agents/{specs,plans}`.

**Architecture:** Configuration and documentation only. No `lib/` behaviour
changes (only comment path text). Two tasks: Ruby config first, so the docs task
can record its rules in `AGENTS.md`.

**Tech Stack:** RuboCop 1.88, GitHub Actions (`ruby/setup-ruby`), Markdown.

**Spec:** `docs/agents/specs/2026-12-23-docs-consolidation-and-ruby-34-design.md`

## Global constraints

- `required_ruby_version` stays `'>= 3.3.0'`. Do not edit the gemspec.
- CI test matrix is exactly `['3.3.14', '3.4.13']`. The security and release
  jobs use `'3.4.13'`.
- Committed docs must not mention any individual's account, budget, or local
  environment.
- Do not edit `docs/agents/*.md` agent definitions or anything under
  `docs/skills/`.
- Follow the repo's Markdown rules: one H1, sentence-case headings in order,
  language-tagged fences, blank lines around blocks, and prose wrapped at about
  80 columns.
- `bundle exec rake ci` must pass on both Ruby 3.3.14 and 3.4.13. Run it on
  3.3.14 with `RBENV_VERSION=3.3.14 bundle exec rake ci`, running
  `RBENV_VERSION=3.3.14 bundle install` first if gems are missing.
- Never `git add -A` or `git add .`; add files by name. `Gemfile.lock` is
  gitignored, so never stage it.

## Review focus

1. **A rule is lost in the CLAUDE.md to AGENTS.md split.** Every rule in the
   old `CLAUDE.md` (except personal or environment content) must appear in
   exactly one of the two files. Task 2 Step 5 checks this heading by heading.
2. **A bare `it` slips into 3.3-run code.** `Style/ItBlockParameter: disallow`
   must actually flag it. Task 1 Step 2 proves this with a probe file.
3. **Stale `docs/superpowers` paths.** These include code comments in `lib/`
   and links between the moved plans and specs. Task 2 Step 3 greps for them.
4. **`git mv` nests directories.** `docs/agents/specs` and `docs/agents/plans`
   already exist (they hold this spec and plan), so move the *contents* rather
   than the directory, or the files land in `docs/agents/specs/specs/`. Task 2
   Step 1.
5. **The CI matrix quotes versions as strings.** Unquoted YAML `3.3.14` is fine,
   but the existing style quotes them. Keep the quotes, because `3.4` unquoted
   becomes a float and `3.10` would become `3.1`.

---

### Task 1: Ruby 3.4 lint target and pinned CI rubies

**Files:**

- Modify: `.rubocop.yml` (the `AllCops` and `Style` sections)
- Modify: `spec/http_connection_pool/pool_spec.rb:211-212` (autocorrect only)
- Modify: `.github/workflows/ci.yml` (lines 14 and 32)
- Modify: `.github/workflows/release.yml` (line 17)

**Interfaces:**

- Produces: the facts Task 2 records in `AGENTS.md`. These are the lint target
  `3.4`, `Style/ItBlockParameter: disallow` with its reason, and CI pins
  `3.3.14`/`3.4.13`.

- [ ] **Step 1: Update `.rubocop.yml`**

  Set `AllCops/TargetRubyVersion: 3.4`. Under the Style section add:

  ```yaml
  # The lint target (3.4) is ahead of the support floor (3.3). On 3.3 a bare
  # `it` in a block parses as a method call (in RSpec, the example method), so
  # 3.4's `it` block parameter would fail silently there. Lift once 3.3 is dropped.
  Style/ItBlockParameter:
    EnforcedStyle: disallow
  ```

- [ ] **Step 2: Prove the guard fires**

  Write a throwaway file `/tmp/it_probe.rb` containing
  `# frozen_string_literal: true` and `[1].each { puts it }`.

  Run: `bundle exec rubocop --only Style/ItBlockParameter /tmp/it_probe.rb`

  Expected: 1 offense, `Style/ItBlockParameter`. Delete the probe file.

- [ ] **Step 3: Autocorrect and lint**

  Run: `bundle exec rubocop -a`, then `bundle exec rubocop`

  Expected: the two `Style/ArgumentsForwarding` offenses in `pool_spec.rb` are
  corrected (`def build(**)` and `..., **)`), and the final run reports no
  offenses.

- [ ] **Step 4: Pin CI rubies**

  In `ci.yml`, set `ruby: ['3.3.14', '3.4.13']` and set the security job to
  `ruby-version: '3.4.13'`. In `release.yml`, set `ruby-version: '3.4.13'`.

- [ ] **Step 5: Run CI on both rubies**

  Run: `bundle exec rake ci`, then `RBENV_VERSION=3.3.14 bundle exec rake ci`

  Expected: both show audit "No vulnerabilities found", RuboCop with no
  offenses, and RSpec with 0 failures.

- [ ] **Step 6: Commit**

  ```bash
  git add .rubocop.yml spec/http_connection_pool/pool_spec.rb .github/workflows/ci.yml .github/workflows/release.yml
  git commit -m "Lint as Ruby 3.4 and pin CI to Ruby 3.3.14 and 3.4.13"
  ```

### Task 2: Root AGENTS.md, slim CLAUDE.md, relocate specs and plans

**Files:**

- Move: `docs/superpowers/plans/*` to `docs/agents/plans/`
- Move: `docs/superpowers/specs/*` to `docs/agents/specs/`
- Create: `AGENTS.md` (repo root)
- Modify: `CLAUDE.md` (rewrite)
- Modify: `lib/http_connection_pool/pool.rb`, `lib/http_connection_pool/registry.rb`
  (comment path text only)
- Modify: the moved `2026-06-25-error-handling.md`,
  `2026-06-26-options-build-refactor.md`, and
  `2026-06-26-options-build-refactor-design.md` (path text only)
- Modify: `docs/agents/README.md` (add a short "Specs and plans" section)

**Interfaces:**

- Consumes: Task 1's lint and CI facts.

- [ ] **Step 1: Move contents, not directories**

  ```bash
  git mv docs/superpowers/plans/*.md docs/agents/plans/
  git mv docs/superpowers/specs/*.md docs/agents/specs/
  ```

  Then confirm `docs/superpowers` is gone (`rmdir` it if an empty directory
  remains). `ls docs/agents/specs docs/agents/plans` should list 5 plans and
  5 specs, counting this plan and its spec.

- [ ] **Step 2: Rewrite paths**

  In every file the grep lists except this plan and its spec, replace
  `docs/superpowers/` with `docs/agents/`. Change only the path text.

  ```bash
  grep -rln 'docs/superpowers' --exclude-dir=.git . \
    | grep -v '2026-12-23-docs-consolidation-and-ruby-34'
  ```

- [ ] **Step 3: Verify no stale paths**

  Run: the grep from Step 2.

  Expected: no output.

- [ ] **Step 4: Write `AGENTS.md` and rewrite `CLAUDE.md`**

  `AGENTS.md` gets every tool-agnostic section of the current `CLAUDE.md`:

  - project goal
  - design principles 1–4
  - code style
  - documentation (including "update README and living `docs/` in the same
    change")
  - RuboCop
  - RSpec
  - file layout
  - rake tasks
  - publishing and release, with CI
  - runtime dependencies
  - error classes
  - fork safety
  - key decisions

  State each rule once and remove repetition. For example, the push/release
  ban appears in both the release section and CI, and the bundler-audit rule
  appears in three places. Add under a Ruby versions heading:

  - The support floor is `>= 3.3.0`, while RuboCop targets 3.4. No 3.4-only
    syntax until 3.3 is dropped; `Style/ItBlockParameter: disallow` enforces
    the `it` case.
  - CI pins exact patches (`3.3.14`, `3.4.13`), which are bumped by hand.

  Write it so any coding agent can use it: no Claude-, tool-, or user-specific
  wording. Phrase push rules as "agents never run `gem push`, `rake release`, or
  `git push`; maintainers do".

  `CLAUDE.md` becomes:

  - an H1
  - "Read `AGENTS.md` first; it is authoritative"
  - Subagent models: implementers `model: sonnet`, reviewers `model: haiku`; a
    reviewer's finding is fixed by a fresh `sonnet` agent; no `opus` subagents
    unless explicitly requested.
  - Skill and subagent locations: `docs/skills/<name>/SKILL.md`,
    `docs/agents/<name>.md`, each directory's README for conventions.
  - Specs and plans go in `docs/agents/specs/` and `docs/agents/plans/`,
    overriding the superpowers default location.
  - The `.claude/settings.local.json` `git push` deny rule, noted as mirroring
    the `AGENTS.md` release rule.

  Nothing personal or environment-specific goes in either file.

- [ ] **Step 5: Check the split**

  For each `##`/`###` heading in `git show HEAD:CLAUDE.md`, find its rules in
  `AGENTS.md` or `CLAUDE.md`. List any rule that has no home and fix it.

  Run: `bundle exec rake ci`

  Expected: green (only comments changed in `lib/`).

- [ ] **Step 6: Update `docs/agents/README.md`**

  Add a "Specs and plans" section saying design docs live in `specs/` and
  implementation plans in `plans/`, dated `YYYY-MM-DD-<topic>`. Completed plans
  are historical records and are not rewritten.

- [ ] **Step 7: Commit**

  ```bash
  git add AGENTS.md CLAUDE.md docs/agents lib/http_connection_pool/pool.rb lib/http_connection_pool/registry.rb
  git add -u docs/superpowers
  git status --short   # confirm only the intended paths are staged
  git commit -m "Move agent guide to AGENTS.md and relocate specs/plans to docs/agents"
  ```
