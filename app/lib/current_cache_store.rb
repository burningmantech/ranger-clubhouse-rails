# frozen_string_literal: true

# The store a rate_limit counts in. Rails captures `store: cache_store` when the
# class loads, which pins tests to the boot-time NullStore. Delegating to
# Rails.cache per request uses Redis in production and lets tests swap in a
# MemoryStore with CacheTestHelper.
module CurrentCacheStore
  def self.increment(*, **) = Rails.cache.increment(*, **)
end
