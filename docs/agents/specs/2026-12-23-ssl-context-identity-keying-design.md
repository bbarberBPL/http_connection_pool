# `ssl_context:` identity keying and http 6.0.7 floor: design

## Intent

Restore `ssl_context:` support (deferred "case C" in
`docs/agents/specs/2026-06-25-error-handling-design.md`) without reintroducing
the silent credential collision the keyability guard prevents. In the same
change, raise the `http` floor to 6.0.7, the first release with all of the
GHSA-8wcq-jcmr-x237 / GHSA-q3w3-fq3x-rhmc / GHSA-r6f4-6p5w-wr8f /
GHSA-ghqf-g6r6-74qp / GHSA-ph5j-43wj-rccx fixes. Its persistent-path fix
(input like `@evil.com/x` could redirect a persistent session's headers to
another host) bears directly on this gem.

## Goals

- `pool_for(url, ssl_context: ctx)` and `Connectable` `pool_options
  ssl_context: ctx` work. The same `SSLContext` object always resolves to the
  same pool, and a different object always resolves to a different pool.
- `release(url, ssl_context: ctx)` resolves the same key.
- Docs clearly tell developers and agents to build one context and reuse it,
  never one per request.

## Non-goals and anti-goals

- No fingerprinting of context contents (impossible: `min_version` and the
  raw OpenSSL options are not readable).
- No caller-supplied key discriminator. That was rejected because a reused
  name for different contexts is a silent collision.
- `SSLContext` anywhere other than the top-level `:ssl_context` option, and any
  other non-scalar object, stays an `OptionKeyError`.

## Approaches

1. **Identity keying (chosen):** key on the object's identity. The pool's
   deep-frozen options hold a strong reference to the context, so its
   `object_id` cannot be recycled while the pool (and therefore its key) is in
   the registry. This matches http.rb 6.0.6, which compares contexts by
   identity. The cost is that a context built per request creates a pool per
   request. `max_pools` bounds that, and it is documented.
2. Caller-supplied key: rejected (collision by caller error, plus new API).
3. Construction wrapping: redundant with the existing `ssl:` hash.

## Design

- **Registry keying.** Only the top-level `:ssl_context` value gets special
  handling, and it must be an `OpenSSL::SSL::SSLContext`. Any other value there
  raises `OptionKeyError`, so a caller cannot forge the identity token with a
  scalar or array. For keying, replace it with an identity token that no
  scalar or array of scalars can produce once `inspect`ed. All other options
  go through the existing `ensure_keyable!` / `normalize_options` unchanged.
- **Conflict guard.** Passing both `ssl_context:` and `ssl:` raises
  `HttpConnectionPool::ConfigurationError`. http.rb silently ignores `ssl:`
  when a context is present (`HTTP::Connection::Internals#start_tls`), so a
  caller could believe verification settings apply when they do not. This is
  the designer's call.
- **Pool.** `native_options` passes `ssl_context` through, and the TODO is
  removed. `deep_freeze` freezes the context. A probe confirmed a frozen
  context still opens an `SSLSocket`, and freezing stops callers from mutating
  a context after the pool is keyed on it. The docs note: configure the context
  fully before passing it.
- **Inspect safety.** `Pool#inspect` and `Registry#inspect` keep showing option
  keys only, never the context or its token.
- **Gemspec.** `spec.add_dependency 'http', '~> 6.0', '>= 6.0.7'`, with a short
  *why* comment naming the advisories. Remove the existing `concurrent-ruby`
  CVE comment block (maintainer request); keep the constraint itself.
- **Docs.**
  - README: the options table and v6 note.
  - `AGENTS.md`: the security section, the error-classes text, and the
    `http` dependency row.
  - The "Future work (case C)" section of the error-handling spec: mark it
    resolved by this design.
  - The `Registry::KEYABLE_SCALARS` comment.
  - Every place that documents `ssl_context:` states the catch: reuse one
    context, because a new context per request means a new pool per request,
    bounded only by `max_pools`.

## Verification

`bundle exec rake ci` is green on Ruby 3.4.13 and 3.3.14 with the lockfile
resolved to http 6.0.7 (`bundle update http --conservative`).
