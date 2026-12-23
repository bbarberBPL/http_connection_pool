# AGENTS.md — http_connection_pool

Guide for any coding agent working in this repository. It is tool-agnostic;
tool-specific notes live in their own files (for example `CLAUDE.md`).

## Project goal

This gem provides a **portable, thread-safe, and Fiber-scheduler-aware HTTP
connection pool** built on top of `connection_pool` (>= 2.5.5, < 3) and
`concurrent-ruby`. The primary interface is the `Connectable` mixin: any class
or module that includes/extends it can send persistent HTTP requests through a
managed pool without touching sockets, mutexes, or keep-alive state directly.

The gem must remain usable outside Rails (no Rails runtime dependency). It is
verified to be compatible with Rails 7.2.x and Zeitwerk via test-only
dependencies.

## Ruby versions

- The support floor is `required_ruby_version >= 3.3.0`, while RuboCop targets
  3.4. Use no 3.4-only syntax until 3.3 is dropped;
  `Style/ItBlockParameter: disallow` enforces the bare-`it` case (on 3.3 a bare
  `it` in a block parses as a method call, which in RSpec is the example
  method, so it fails silently).
- CI pins exact patch versions (`3.3.14`, `3.4.13`). They are bumped by hand.

## Non-negotiable design principles

### 1. Thread safety and Fiber awareness

- All shared state (`Registry`, pool slots) must be safe under concurrent
  access — use `Concurrent::AtomicReference`, `Concurrent::AtomicBoolean`, and
  `Concurrent::Map` (lock-free). Never introduce a global `Mutex` on the hot
  path.
- Block forwarding in `with_connection` and `Pool#with` must use anonymous
  block pass (`&`) so the `connection_pool` gem can yield to a Fiber scheduler
  rather than parking the OS thread.
- New concurrent-ruby primitives must be required individually
  (`concurrent/atomic/atomic_boolean`, never `concurrent-ruby`) to keep load
  time and memory footprint minimal.
- **Tested on MRI (CRuby); JRuby planned but untested.** http.rb selects its
  parser by engine — `llhttp` (native C extension) on MRI, `llhttp-ffi` on
  JRuby (see the platform conditional at the bottom of http's gemspec) — so the
  gem is not inherently MRI-locked. We simply have not verified JRuby yet; do
  not claim JRuby support in docs until it is exercised in CI. One MRI-specific
  assumption to preserve: the `max_pools` soft-cap spec asserts an exact
  rejection count because MRI's GVL serialises the check-and-insert region. That
  expectation holds only under the GVL, so if a JRuby/TruffleRuby matrix is ever
  added, that test must be relaxed there rather than the soft cap being treated
  as a hard guarantee.

### 2. Security

- **Credential isolation** — pools are keyed by SHA-256 digest of
  `(origin, options)`. Two callers sharing a host but using different
  credentials each get their own pool. Never relax this.
- **ssl_context identity** — a top-level `ssl_context:` is keyed by object
  identity. Never fingerprint context contents, and never accept a
  caller-supplied context key.
- **No credential leakage** — `Pool#inspect`, `Pool#to_s`, `Pool#pretty_print`,
  and `Registry#inspect` must show only non-sensitive metadata (origin, pool
  size, closed state, option *keys*, pool count). They must never print option
  *values* (headers, auth tokens, SSL material).
- **URL validation** — `Registry#extract_origin` must reject non-http/https
  schemes and URLs with no host. The `SUPPORTED_SCHEMES` constant is the
  authoritative allowlist; do not accept arbitrary schemes. It must also
  downcase the host (DNS is case-insensitive, so `API.example.com` and
  `api.example.com` are one origin) and rescue `URI::InvalidURIError`,
  re-raising it as `InvalidURLError`.
- **Unbounded growth guard** — `max_pools` must remain available as an optional
  soft cap for registries that accept untrusted URLs. The `PoolLimitError`
  message must never include option values or digest keys.
- **Option normalization** — `pool_key` must use `normalize_options` (deep-sort
  all hash keys by `inspect`) before hashing so that logically identical
  options in different key-insertion order always resolve to the same pool.
  Sort by `inspect`, not `to_s`: a String and Symbol that stringify alike
  (`'a'`/`:a`) would otherwise order non-deterministically and split one
  logical option set across two pools.
- **Connection building** — `Pool#build_connection` builds connections through
  a single `HTTP::Options` (headers+auth, ssl, `persistent: origin`) then
  `HTTP::Session.new`, applying only `timeout`/`proxy` via the chainable
  (http.rb translates those). Pool options are **deep-frozen** in
  `Pool#initialize` so a pool's configuration cannot mutate after creation.
- **Dependency advisories** — bundler-audit runs offline in the default `ci`
  task, and a network-refreshing `rake audit` task also exists. Never remove or
  bypass the audit step. Before bumping any dependency floor for a CVE/advisory,
  verify against primary sources: `curl https://rubygems.org/api/v1/versions/<gem>.json`
  (is the patched version actually published?) and the GitHub advisory DB (does
  the GHSA/CVE resolve?). A changelog on `main` can list unreleased versions,
  and an AI summary can fabricate advisory IDs. Pinning a floor to an
  unpublished version makes the gem uninstallable.

### 3. Performance

- The `connection_pool` accessor in `ClassMethods` must be memoized in
  `@connection_pool` and re-validated only when the cached pool is closed. The
  hot path (`with_connection`) must not allocate per call.
- `PoolAccessors` readers (`base_url`, `pool_size`, etc.) walk the superclass
  chain and return on the first hit — no unbounded iteration.

### 4. Subclassing and inheritance

- `PoolAccessors` readers walk the superclass chain so subclasses inherit
  `base_url`, `pool_size`, `pool_timeout`, and `pool_options` without restating
  them. A writer pins the value on the declaring class.
- A subclass with its own `pool_options` gets an isolated pool automatically
  (different digest, different key). A subclass with no overrides shares the
  parent's pool exactly.
- `pool_options` **replaces**, it does not merge. Document this clearly; provide
  an explicit merge recipe in the README and code comments.
- `release_connection_pool` must pass `**pool_options` to `Registry#release` so
  it resolves the right digest key.

## Code style

- **All non-interpolated strings use single quotes.**
- Every file begins with `# frozen_string_literal: true`.
- No top-level comments explaining *what* the code does — method and variable
  names carry that. Comments only for *why*: hidden constraints, surprising
  invariants, known workarounds.
- No multi-line docstrings or doc blocks except the existing module-level
  comment blocks in `Connectable`, which serve as usage examples.
- Prefer `attr_reader` over manually written getter methods.
- Keep methods short. `Metrics/MethodLength: Max: 20` is the enforced limit;
  aim for much less. Extract private methods rather than exceeding it.

## Documentation

- **Whenever a change affects behaviour, dependencies, requirements, or usage,
  update `README.md` AND every relevant Markdown file under `docs/` in the same
  change.** This is a standing instruction — do not wait to be asked.
  Historical records (completed plans under `docs/agents/plans/`) are not
  retroactively edited; update living docs only.
- Project-specific skills go in `docs/skills/<name>/SKILL.md`; project-specific
  subagents go in `docs/agents/<name>.md`. See the README in each directory for
  the file conventions. Capture a workflow as a skill or agent rather than
  re-deriving it each session.
- Design specs go in `docs/agents/specs/` and implementation plans in
  `docs/agents/plans/`, named `YYYY-MM-DD-<topic>`.
- Markdown follows standard best practices: one `#` H1 per file, sentence-case
  headings in nesting order (no skipped levels), fenced code blocks with a
  language tag, reference links over bare URLs in prose, tables for structured
  comparisons, and wrapped prose at a sane width. Keep a blank line around
  headings, lists, and code fences.

## RuboCop

- Run `bundle exec rubocop -a` to auto-fix correctable offenses (for example
  `Performance/TimesMap`: `n.times.map` becomes `Array.new(n)`).
- Config lives in `.rubocop.yml`. Never skip a check with an inline
  `# rubocop:disable` comment unless there is no other option — extract a
  method or restructure instead.
- Plugins are declared with `plugins:` syntax (not `require:`):
  `rubocop-performance`, `rubocop-rake`, `rubocop-rspec`.
- `RSpec/DescribeClass` is excluded for `spec/integration/**/*` because those
  specs describe cross-cutting behaviour, not a single class.
- `bundle exec rubocop` must be clean before any commit. The `ci` Rake task
  enforces this.

## RSpec

- **Never use apostrophes in `it`/`describe`/`context` description strings** —
  `it 'uses parent's value'` is a Ruby `SyntaxError`. Use double quotes or
  rephrase: `it 'uses the parent class value'`.
- `spec_helper.rb` sets `mocks.verify_partial_doubles = true` — stubs on real
  objects (not doubles) are also verified against the actual method signature.
- The fake `HTTP::Client` is provided by the `'with a stubbed HTTP client'`
  shared context (`spec/support/stubbed_http_client.rb`), included globally in
  `spec_helper.rb`. It defines `let(:fake_client)` and stubs `HTTP.persistent`
  plus **both** `is_a?` and `kind_of?` for `HTTP::Client` — RSpec's `be_a`
  matcher uses `kind_of?`, not `is_a?`, and a missing stub fails silently. Do
  not re-stub these per file; add only test-specific stubs (for example `:get`)
  in a local `before`.
- **Helper methods/classes defined for specs go in a `spec/support` module,
  included into example groups by a matching tag** — never define them at the
  top level of a spec file (a top-level `class`/`def` leaks a global constant or
  pollutes the example-group namespace). Pattern: write `module FooHelpers` in
  `spec/support/foo_helpers.rb`, wire `config.include FooHelpers, :foo` in
  `spec_helper.rb`, then tag the group `:foo`. Existing examples:
  `ThreadSafetyHelpers` (`:thread_safety`, provides `cyclic_barrier`) and
  `FiberHelpers` (`:fiber`, provides `make_pool`/`close_created_pools`).
- `spec/support/**/*.rb` is auto-required by `spec_helper.rb`.
- Use `after do` (not `after(:each) do`) for teardown.
- `spec_helper.rb` resets the global registry in `config.after do` via
  `HttpConnectionPool::Registry.reset!` — every example starts with a clean
  singleton. Do not leak state between examples. `Registry.reset!` only touches
  the global singleton — locally constructed `Registry.new`/`Pool.new` objects
  must be closed by the example (use an `after` hook, for example
  `FiberHelpers#close_created_pools`).
- Integration specs live under `spec/integration/` and are tagged `:integration`.
  - `rails_compatibility_spec.rb` — verifies coexistence with `activesupport`
    7.2.x, shared-dep version overlap, and Connectable behaviour under
    Rails-style service objects.
  - `zeitwerk_compliance_spec.rb` — runs in a **clean subprocess** (`bundle exec
    ruby -e ...`) to exercise a real Zeitwerk eager-load. In-process checks are
    a no-op because `spec_helper` already required the gem.
- `RSpec/MultipleExpectations: Max: 3`, `RSpec/ExampleLength: Max: 20`.
- `Metrics/BlockLength` is excluded for `spec/**/*`.

## File and constant layout (Zeitwerk-conformant)

```text
lib/
  http_connection_pool.rb            # entry point — require_relative only
  http_connection_pool/
    version.rb                       # defines VERSION (not Version — universal gem exception)
    errors.rb                        # HttpConnectionPool::Error and subclasses
    ssl_context_identity.rb          # HttpConnectionPool::SslContextIdentity
    pool.rb                          # HttpConnectionPool::Pool
    registry.rb                      # HttpConnectionPool::Registry
    connectable.rb                   # HttpConnectionPool::Connectable
                                     #   ::ClassMethods
                                     #   ::PoolAccessors
```

The gem loads itself via `require_relative` — it is invisible to a host Rails
app's Zeitwerk loader. The file/constant layout must remain Zeitwerk-conformant
regardless (verified by `spec/integration/zeitwerk_compliance_spec.rb`).

## Rake tasks

| Task                      | What it does                                                     |
| ------------------------- | ---------------------------------------------------------------- |
| `rake` / `rake ci`        | `bundle:audit:check` (offline), then RuboCop, then RSpec         |
| `rake audit`              | `bundle:audit:update` (network), then `bundle:audit:check`       |
| `rake spec`               | RSpec only                                                       |
| `rake rubocop`            | RuboCop only                                                     |
| `rake bundle:audit:check` | Offline CVE scan                                                 |
| `rake build`              | Build the gem into `pkg/` (gitignored)                           |
| `rake build:checksum`     | Build, then write SHA-256 + SHA-512 to `checksums/` (gitignored) |
| `rake bump:patch`         | Bump patch version in `version.rb`, print release commands       |
| `rake bump:minor`         | Bump minor version in `version.rb`, print release commands       |
| `rake bump:major`         | Bump major version in `version.rb`, print release commands       |

`rake ci` must run clean before a PR.

## Publishing and release

- **Publishing and pushing are maintainer-only actions.** Agents never run
  `gem push`, `gem release`, `rake release`, `bundle exec rake release`, or
  `git push`; they recommend the command and the maintainer runs it. Releasing
  a gem is outward-facing and irreversible (a yanked version's number can never
  be reused).
- The release is maintainer-initiated: a maintainer runs `rake bump:*`, commits,
  and pushes the tag. Agents may author the workflows but never trigger them.
- **Checksums describe the published artifact, not the repo.** `rake
  build:checksum` writes `checksums/http_connection_pool-<version>.sha256` and
  `.sha512` in `sha256sum -c` format. Neither the `.gem` nor its checksums are
  committed (`/pkg/`, `/checksums/`, and `*.gem` are all gitignored). The
  release workflow runs `build:checksum` against the exact gem
  `rubygems/release-gem` just published and attaches the digests to the GitHub
  Release. **Do not** reintroduce a "commit checksums, then byte-compare a
  fresh CI build against them" gate: `.gem` builds are not byte-stable across
  zlib/RubyGems versions (DEFLATE output differs even with `SOURCE_DATE_EPOCH`
  pinned), so such a gate fails on essentially every release. The published gem
  is the source of truth.
- The gemspec carries `rubygems_mfa_required = 'true'`; interactive privileged
  operations need the maintainer's authenticator app, while OIDC publishing is
  accepted as MFA-compliant. It also sets `homepage`, `metadata['homepage_uri']`,
  and `metadata['source_code_uri']`.

### Continuous integration

- `.github/workflows/ci.yml` runs on push to `main` and on PRs: a `test` matrix
  over MRI Ruby `3.3.14` and `3.4.13` running `rake ci`, plus a separate
  `security` job (Ruby `3.4.13`) running `rake audit` (network advisory-DB
  refresh and check). MRI only — no JRuby/TruffleRuby matrix (the `max_pools`
  soft-cap spec is GVL-dependent).
- `.github/workflows/release.yml` triggers on a `v*.*.*` tag (Ruby `3.4.13`): it
  verifies the tag matches `HttpConnectionPool::VERSION`, re-runs the specs,
  publishes via `rubygems/release-gem` (which runs `rake release` — builds and
  pushes — over OIDC Trusted Publishing), then checksums the published gem and
  creates a GitHub Release with the gem and checksum files attached. No
  RubyGems API key is stored; `id-token: write` mints a short-lived token per
  release. Bundler's `already_tagged?` makes `rake release` skip re-tagging, so
  the tag that triggered the run does not conflict.

## Runtime dependencies (gemspec)

| Gem               | Constraint      | Why                                                         |
| ----------------- | --------------- | ----------------------------------------------------------- |
| `http`            | `~> 6.0`, `>= 6.0.7` | Underlying HTTP client (llhttp on MRI, llhttp-ffi on JRuby) |
| `connection_pool` | `>= 2.5.5, < 3` | `auto_reload_after_fork`, Fiber-aware                       |
| `concurrent-ruby` | `~> 1.3`        | `AtomicReference`, `AtomicBoolean`, `Map`                   |

Rails (`activesupport`), `zeitwerk`, `rspec`, `rubocop`, and `bundler-audit`
are **development/test only** — never add them to `spec.add_dependency`.

Planned for the next release: drop Rails < 8.0 (support Rails 8.0 and 8.1),
then remove the `GHSA-8474-xrp6-wh69` ignore from `.bundler-audit.yml`. The
`json < 3` pin in the `Gemfile` stays until Rails 8.0 support is dropped,
because json >= 3 breaks on Rails 8.0 stable (fixed on 8.1 stable).

Any bundler-audit ignore must carry a written reason and a removal condition in
`.bundler-audit.yml`. This never relaxes the rule that the audit step stays in
CI.

## Error classes

`Registry#stats` returns `Array<Hash>` (one entry per pool), not a Hash keyed
by origin. Each entry includes `:origin`, `:size`, `:checked_out`, `:idle`,
`:closed`.

All pool/registry errors descend from `HttpConnectionPool::Error`. Legacy
constants (`Pool::TimeoutError`, `Pool::ClosedError`, `Registry::PoolLimitError`)
are aliases of the canonical classes in `errors.rb`.

| Class                                 | When raised                                                     |
| ------------------------------------- | --------------------------------------------------------------- |
| `HttpConnectionPool::TimeoutError`    | No connection available within `timeout`                        |
| `HttpConnectionPool::ClosedError`     | `#with` called on a closed pool                                 |
| `HttpConnectionPool::PoolLimitError`  | New pool would exceed `max_pools` cap                           |
| `HttpConnectionPool::InvalidURLError` | URL has no/unsupported scheme or no host (`ConfigurationError`) |
| `HttpConnectionPool::OptionKeyError`  | Option value not safely keyable (`ConfigurationError`)          |

`Registry#pool_key` rejects any option value that is not a scalar or a
hash/array of scalars (`KEYABLE_SCALARS`). The one exception is a top-level
`ssl_context:` holding an `OpenSSL::SSL::SSLContext`, which is keyed by object
identity (see `docs/agents/specs/2026-12-23-ssl-context-identity-keying-design.md`).
Any non-`SSLContext` value there, or a context nested in another option, raises
`OptionKeyError`; passing `ssl:` together with `ssl_context:` raises
`ConfigurationError` (http.rb ignores `ssl:` when a context is set).

**Build one `SSLContext` and reuse it.** A new context per request means a new
pool per request, bounded only by `max_pools`. Document this wherever
`ssl_context:` is mentioned.

Request-body `HTTP::*` errors propagate raw and are intentionally not remapped.

`max_pools must be >= 1` (`ArgumentError`) and the `Registry.configure`
already-initialised guard (`RuntimeError`) stay as core errors — they are
programmer-contract violations, not pool-domain errors.

`OptionsMismatchError` was intentionally removed. Same-origin + different-options
is now a supported, non-error case handled by distinct digest keys.

## Fork safety

`connection_pool >= 2.5` defaults `auto_reload_after_fork: true` and hooks
`Process._fork`. Workers automatically get fresh connections — no action needed
for correctness. App-server `after_fork`/`on_worker_boot` hooks should still
call `Registry.instance.close_all` for hygiene (clean slate, no defunct parent
connection objects).

## Key decisions (do not reverse without discussion)

1. **SHA-256 keying over origin-only keying** — makes subclassing and
   multi-credential use safe without errors. `normalize_options` must deep-sort
   so insertion order is irrelevant.
2. **`pool_options` replaces, not merges** — simple, predictable, explicit. If
   merge semantics are needed, the caller does it; we don't infer intent.
3. **Soft `max_pools` cap** — a hard atomic cap would require a global lock and
   defeat `Concurrent::Map`. Brief overshoot under concurrency is documented and
   acceptable for a DoS backstop.
4. **No Rails runtime dependency** — the gem must work in plain Ruby, Sinatra,
   Hanami, etc. Rails compatibility is a test concern only.
5. **Subprocess for Zeitwerk spec** — in-process check is a no-op once
   `spec_helper` has required the gem. The subprocess is the only valid test.
