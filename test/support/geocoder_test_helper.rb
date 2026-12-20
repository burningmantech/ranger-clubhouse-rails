# frozen_string_literal: true

module GeocoderTestHelper
  # Swaps PersonGeocoder.fetcher for the block's duration and restores it in
  # ensure. `answer` may be a Hash (returned as JSON), a String (returned as
  # is), an Exception instance (raised), or a callable taking the request URI
  # and returning one of those. Yields the array of requested URIs.
  def with_fake_geocoder(answer)
    requests = []
    original = PersonGeocoder.fetcher

    PersonGeocoder.fetcher = lambda do |uri|
      requests << uri
      reply = answer.respond_to?(:call) ? answer.call(uri) : answer
      case reply
      when Exception then raise reply
      when Hash then reply.to_json
      when String then reply
      else raise ArgumentError, "Unsupported fake geocoder answer: #{reply.class}"
      end
    end

    yield requests
  ensure
    PersonGeocoder.fetcher = original
  end
end
