# CLAUDE.md — http_connection_pool

Read `AGENTS.md` first; it is authoritative for this project. This file holds
only Claude-specific additions.

## Subagent models

- Implementers: `model: sonnet`.
- Reviewers: `model: haiku`. A reviewer's finding is fixed by a fresh `sonnet`
  agent.
- No `opus` subagents unless explicitly requested.

## Skills, subagents, specs, and plans

- Project skills live in `docs/skills/<name>/SKILL.md` and project subagents in
  `docs/agents/<name>.md`; each directory's README has the file conventions.
- Specs and plans go in `docs/agents/specs/` and `docs/agents/plans/`,
  overriding the superpowers default location.

## Permissions

`.claude/settings.local.json` carries a `git push` deny rule that mirrors the
publishing and release rule in `AGENTS.md`.
