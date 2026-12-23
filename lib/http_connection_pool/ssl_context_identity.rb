# frozen_string_literal: true

module HttpConnectionPool
  # Stand-in for a top-level ssl_context: when hashing a pool key. A context's
  # security settings (min_version, raw OpenSSL options) are not readable, so it
  # is keyed by identity instead. That is safe because the pool deep-freezes and
  # holds the context, so its object_id cannot be recycled while the key is
  # live. The inspect form is unquoted, so no scalar or array of scalars can
  # render the same way. Registry adds it only after ensure_keyable! has run and
  # only for a real SSLContext, so callers cannot supply one themselves.
  SslContextIdentity = Data.define(:id) do
    def inspect = "#<ssl_context identity #{id}>"
    alias_method :to_s, :inspect
  end
end
