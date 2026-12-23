# Docs consolidation and Ruby 3.4 future-proofing — design

## Intent

Consolidate the agent-facing documentation so that any coding agent, whatever
tool it is, can find one authoritative project guide, and so that the same
rules are not restated in several places. Separately, move the lint target and
CI to Ruby 3.4 while still supporting Ruby 3.3, as light future-proofing.

## Goals

- A root `AGENTS.md` (the cross-tool convention location) holds every project
  rule a coding agent needs: design principles, code style, RuboCop/RSpec
  conventions, file layout, rake tasks, dependencies, error classes, fork
  safety, key decisions, and the release rule (gem/git pushes are maintainer
  actions).
- `CLAUDE.md` shrinks to a pointer to `AGENTS.md` plus Claude-specific content
  only.
- Specs and plans live under `docs/agents/{specs,plans}`; `docs/superpowers/`
  is removed.
- RuboCop analyses as Ruby 3.4; CI tests exactly Ruby 3.3.14 and 3.4.13.

## Non-goals

- No changes to `docs/agents/*.md` agent definitions or to `docs/skills/`.
- No change to `required_ruby_version` (stays `>= 3.3.0`).
- No `http` dependency bump or `ssl_context` work (separate design).

## Anti-goals

- Committed docs must not mention any individual's account, budget, or local
  environment.
- Lint target 3.4 must not let 3.4-only syntax slip into code that 3.3 runs.

## Approaches

Where the cross-agent guide lives:

1. **Root `AGENTS.md` (chosen):** the location Codex, Cursor, Copilot, Aider and
   others discover automatically.
2. `docs/AGENTS.md`: tidier tree, but other tools would not find it without a
   root stub. Rejected for that reason.
3. Keep everything in `CLAUDE.md`: Claude-only. Rejected because it defeats the
   cross-tool goal.

## Design

### Docs

- `git mv docs/superpowers/plans docs/agents/plans` and
  `git mv docs/superpowers/specs docs/agents/specs`; remove `docs/superpowers/`.
- Rewrite `docs/superpowers/` path references to `docs/agents/` repo-wide,
  including code comments in `lib/`, README, and the moved plans/specs. Only the
  path text changes; historical plan content is otherwise untouched.
- Create root `AGENTS.md` from the tool-agnostic parts of today's `CLAUDE.md`,
  stating each rule once (DRY). Follow the repo's Markdown conventions.
- Reduce `CLAUDE.md` to:
  - an instruction to read `AGENTS.md` first;
  - the subagent model roles: implementers use `sonnet`, reviewers use `haiku`,
    and a reviewer's finding is fixed by a fresh `sonnet` agent; no `opus`
    subagents unless explicitly requested;
  - project skill/subagent conventions (`docs/skills/<name>/SKILL.md`,
    `docs/agents/<name>.md`);
  - new specs and plans go in `docs/agents/{specs,plans}`, overriding the
    superpowers default location.
- Update `docs/agents/README.md` (and README if it describes doc layout) so the
  living docs describe the new structure.

### Ruby

- `.rubocop.yml`: `TargetRubyVersion: 3.4`; add `Style/ItBlockParameter:
  EnforcedStyle: disallow` with a *why* comment. On 3.3 a bare `it` in a block
  parses as a method call (inside RSpec, the example method), so it would fail
  silently instead of raising a syntax error.
- Apply the two `Style/ArgumentsForwarding` autocorrects in
  `spec/http_connection_pool/pool_spec.rb` (verified to parse on 3.3.14).
- `.github/workflows/ci.yml`: test matrix `['3.3.14', '3.4.13']`; security job
  `'3.4.13'`. `.github/workflows/release.yml`: `'3.4.13'`.
- No `.ruby-version` file: it is deliberately gitignored, and CI pins exact
  versions on its own.
- `AGENTS.md` records: the lint target is ahead of the support floor, so 3.4-only
  syntax is not allowed until 3.3 is dropped; CI pins exact patch versions, which
  must be bumped by hand.

## Verification

`bundle exec rake ci` passes under both Ruby 3.3.14 and 3.4.13 locally.
`grep -rn 'docs/superpowers' --exclude-dir=.git .` finds only this design and
its plan, which describe the move.

## Left to the builder

The exact section ordering and wording of `AGENTS.md`, and how hard to condense,
as long as no rule from today's `CLAUDE.md` is lost (except personal or
environment-specific content).
