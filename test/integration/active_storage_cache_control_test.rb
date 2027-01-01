# frozen_string_literal: true

require "test_helper"

class ActiveStorageCacheControlTest < ActiveSupport::TestCase
  PROXY_PATH = "/rails/active_storage/blobs/proxy/abc/photo.jpg"
  YEAR = "private, max-age=31536000, immutable"

  [200, 206, 304].each do |status|
    test "a proxied file answered #{status} is kept a year" do
      assert_equal YEAR, cache_control(status)
    end
  end

  [404, 500].each do |status|
    test "a proxied file answered #{status} keeps the app's own header" do
      assert_equal "no-cache", cache_control(status)
    end
  end

  test "a page outside the proxy keeps the app's own header" do
    assert_equal "no-cache", cache_control(200, path: "/me/dashboard")
  end

  private

  def cache_control(status, path: PROXY_PATH)
    app = ->(_env) { [status, { "Cache-Control" => "no-cache" }, []] }
    _status, headers, _body = ActiveStorageCacheControl.new(app).call(Rack::MockRequest.env_for(path))
    headers["Cache-Control"]
  end
end
