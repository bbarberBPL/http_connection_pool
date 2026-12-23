# `ssl_context:` identity keying implementation plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use
> superpowers:subagent-driven-development (recommended) or
> superpowers:executing-plans to implement this plan task-by-task. Steps use
> checkbox (`- [ ]`) syntax for tracking.

**Goal:** Accept `ssl_context:` by keying pools on the context's object
identity, and raise the `http` floor to 6.0.7.

**Architecture:** `Registry#pool_key` swaps a top-level `SSLContext` for an
unforgeable identity token before the existing keyability check and
normalisation. `Pool#native_options` passes the context to `HTTP::Options`.

**Tech Stack:** Ruby, http.rb 6.0.7, RSpec, OpenSSL.

**Spec:** `docs/agents/specs/2026-12-23-ssl-context-identity-keying-design.md`

## Global constraints

- Gemspec: `spec.add_dependency 'http', '~> 6.0', '>= 6.0.7'`. Delete the
  5-line `# >= 1.3.7: fixes CVE-2026-54904 ...` comment above `concurrent-ruby`
  and keep its `add_dependency` line unchanged.
- Only the top-level `:ssl_context` option may hold an object, and it must be
  an `OpenSSL::SSL::SSLContext`. Anything else there raises
  `HttpConnectionPool::OptionKeyError`.
- Passing both `ssl:` and `ssl_context:` raises
  `HttpConnectionPool::ConfigurationError` (the existing base class; add no new
  class).
- `Pool#inspect`, `Pool#to_s`, `Registry#inspect` and every error message must
  never show the context, its `object_id`, or the token.
- No global `Mutex`, and no per-call allocation added to `with_connection`.
  Keying runs only on `pool_for`/`release`.
- Code style: single quotes, *why*-only comments, methods of 20 lines or fewer,
  no `rubocop:disable`, no apostrophes in RSpec descriptions.
- Every doc that mentions `ssl_context:` states the catch: build one context
  and reuse it. A new context per request creates a new pool per request,
  bounded only by `max_pools`. Configure the context fully before passing it,
  because the pool freezes it.

## Review focus

1. **Token forgery.** `ssl_context: [:some, 123]` or a String must raise
   `OptionKeyError`, never key successfully (test in Step 1).
2. **Nested contexts.** An `SSLContext` inside `headers:` or `ssl:` still
   raises `OptionKeyError` (test in Step 1).
3. **`release` symmetry.** `release(url, ssl_context: ctx)` removes the pool
   that `pool_for(url, ssl_context: ctx)` created (test in Step 1).
4. **Credential isolation with a context.** The same context with different
   `headers:` gives different pools (test in Step 1).
5. **Leaks in inspect output.** `Registry#inspect` and `Pool#inspect` with a
   context contain neither `SSLContext` internals nor its `object_id`
   (test in Step 1).

---

### Task 1: Identity-keyed `ssl_context:` and http 6.0.7 floor

**Files:**

- Modify: `lib/http_connection_pool/registry.rb` (`pool_key`, `KEYABLE_SCALARS`
  comment, new private helper(s))
- Modify: `lib/http_connection_pool/pool.rb:136-146` (`native_options`)
- Modify: `http_connection_pool.gemspec`
- Modify: `spec/http_connection_pool/registry_spec.rb` (around lines 290-320:
  replace the rejection examples)
- Modify: `spec/http_connection_pool/pool_spec.rb` (around lines 239-250:
  replace the boundary-rejection example, and add a real-build example)
- Modify: `README.md` (options table line 151 and the v6 note lines 157-163),
  `AGENTS.md` (security, error classes, and the `http` row in runtime
  dependencies), and `docs/agents/specs/2026-06-25-error-handling-design.md`
  ("Future work (case C)": add one line marking it resolved by the new design)

**Interfaces:**

- Produces: `Registry#pool_for(url, ssl_context: ctx, **opts)` and
  `#release(url, ssl_context: ctx, **opts)` accept an `OpenSSL::SSL::SSLContext`.

- [ ] **Step 1: Write the failing specs** in a `describe 'ssl_context identity
  keying'` group in `registry_spec.rb`, replacing the old rejection examples.
  Use `ctx_a = OpenSSL::SSL::SSLContext.new` and `ctx_b` built the same way.

  - `it 'returns the same pool for the same context object'`: `pool_for(url,
    ssl_context: ctx_a)` called twice gives the same object (`equal`).
  - `it 'returns distinct pools for distinct but identically configured
    contexts'`: `ctx_a` vs `ctx_b` are `not_to equal`.
  - `it 'isolates pools by other options when the context is shared'`: same
    `ctx_a`, different `headers:`, `not_to equal`.
  - `it 'releases the pool created for a context'`: after `release(url,
    ssl_context: ctx_a)`, `stats` is empty.
  - `it 'rejects a non-SSLContext ssl_context value'`: for each of `'x'`,
    `[:ssl_context, 1]`, and `Object.new`, expect `OptionKeyError` matching
    `/ssl_context/`.
  - `it 'rejects an SSLContext nested in another option'`: `headers: { 'X' =>
    ctx_a }` raises `OptionKeyError`.
  - `it 'rejects ssl and ssl_context together'`: `ssl: { verify_mode: 0 },
    ssl_context: ctx_a` raises `ConfigurationError` matching `/ssl.*ssl_context/`,
    and is `not_to be_a(OptionKeyError)`.
  - `it 'keeps the context out of inspect output'`: after `pool_for(url,
    ssl_context: ctx_a)`, neither `registry.inspect` nor
    `registry.pool_for(url, ssl_context: ctx_a).inspect` includes
    `ctx_a.object_id.to_s`. The pool's inspect still includes `ssl_context`
    (the option key).

  In `pool_spec.rb` under "building real connections (http v6 integration)",
  replace the boundary-rejection example with `it 'builds a real session
  carrying the ssl_context'`. It builds with `ssl_context: ctx`, then expects
  the built session's options `ssl_context` to `equal(ctx)` and `ctx` to be
  frozen.

- [ ] **Step 2: Run them and confirm they fail**

  Run: `bundle exec rspec spec/http_connection_pool/registry_spec.rb
  spec/http_connection_pool/pool_spec.rb`

  Expected: the new examples fail with `OptionKeyError` (the current
  rejection) or with mismatched pools.

- [ ] **Step 3: Implement keying in `registry.rb`**

  In `pool_key(origin, options)`, call a new private
  `keyable_options(options) -> Hash` before `ensure_keyable!`. It:

  - returns `options` unchanged when `:ssl_context` is absent;
  - raises `ConfigurationError` when `options.key?(:ssl)` too, with a message
    naming both option keys and saying http.rb ignores `ssl:` when a context is
    given (no values in the message);
  - raises `OptionKeyError` unless the value `is_a?(OpenSSL::SSL::SSLContext)`
    (the message names `:ssl_context` and the value's class only);
  - otherwise returns `options.merge(ssl_context: <token>)`.

  The token must be something no keyable value can `inspect` to. Use a frozen
  instance of a private `Data`/`Struct` constant whose `inspect` returns
  `"#<ssl_context identity #{object_id}>"` and which is listed in the
  `ensure_keyable!` scalar case. The merged hash is used only for hashing and
  is never stored or shown. Update the `KEYABLE_SCALARS` comment, dropping the
  FUTURE/case C note, to say why identity is safe: the pool holds the context,
  so its id cannot be recycled while the key is live. Add
  `require 'openssl'` if it is not already loaded.

- [ ] **Step 4: Pass the context through in `pool.rb`**

  `native_options` adds `opts[:ssl_context] = @options[:ssl_context] if
  @options[:ssl_context]` and deletes the TODO.

- [ ] **Step 5: Run the specs and confirm they pass**

  Run: the Step 2 command. Expected: 0 failures.

- [ ] **Step 6: Gemspec and lockfile**

  Apply the gemspec changes from Global constraints. The `http` comment is one
  or two lines naming 6.0.7 and the GHSAs listed in the spec's Intent. Run
  `bundle update http --conservative`. `bundle exec ruby -e 'require "http";
  puts HTTP::VERSION'` prints `6.0.7`. Never stage `Gemfile.lock`.

- [ ] **Step 7: Docs**

  - **README:** the `:ssl_context` table row reads "supported: keyed by object
    identity; reuse one context", and the v6 note is rewritten to cover
    identity keying, the reuse warning, `ssl:` + `ssl_context:` raising
    `ConfigurationError`, and the context being frozen.
  - **`AGENTS.md`:**
    - **Security:** credential isolation now includes context identity. Add a
      one-line rule: never fingerprint context contents, and never accept a
      caller-supplied context key.
    - **Error classes:** `ssl_context:` is no longer rejected. Only
      non-`SSLContext` values or nested objects raise `OptionKeyError`, and
      `ssl:` with `ssl_context:` raises `ConfigurationError`.
    - **Runtime dependencies:** the `http` row becomes `~> 6.0, >= 6.0.7`.
  - **Error-handling design:** in its case C section, add "Resolved by
    `docs/agents/specs/2026-12-23-ssl-context-identity-keying-design.md`
    (identity keying)."

- [ ] **Step 8: Full CI on both rubies**

  Run: `bundle exec rake ci` and `RBENV_VERSION=3.3.14 bundle exec rake ci`
  (run `RBENV_VERSION=3.3.14 bundle update http --conservative` first if
  needed).

  Expected: "No vulnerabilities found", no offenses, 0 failures, on both.

- [ ] **Step 9: Commit**

  ```bash
  git add lib/http_connection_pool/registry.rb lib/http_connection_pool/pool.rb http_connection_pool.gemspec spec/http_connection_pool/registry_spec.rb spec/http_connection_pool/pool_spec.rb README.md AGENTS.md docs/agents/specs/2026-06-25-error-handling-design.md docs/agents/specs/2026-12-23-ssl-context-identity-keying-design.md docs/agents/plans/2026-12-23-ssl-context-identity-keying.md
  git commit -m "Key ssl_context pools by identity; require http >= 6.0.7"
  ```

  End the message with a blank line, then
  `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`.
