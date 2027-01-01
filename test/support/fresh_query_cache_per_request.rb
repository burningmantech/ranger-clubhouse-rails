# frozen_string_literal: true

# Each integration request starts with an empty query cache, as a server's does.
# The executor wraps the whole test case, so the cache otherwise spans every
# request in it: a page requested twice answered its second time from the
# first one's reads, and counted almost no queries. Until 2026-12-31 every
# signed-in request wrote person.last_seen_at first, and that write cleared the
# cache; it now writes at most every five minutes (ApplicationController#stamp_last_seen).
module FreshQueryCachePerRequest
  def process(...)
    ActiveRecord::Base.clear_query_caches_for_current_thread
    super
  end
end

ActionDispatch::Integration::Session.prepend(FreshQueryCachePerRequest)
