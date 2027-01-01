# frozen_string_literal: true

require "test_helper"

# The mode switch, and what each side needs from the environment.
class SsoTest < ActiveSupport::TestCase
  include SsoTestHelper

  test "client settings are read with the space around them taken off" do
    with_sso_mode(Sso::CLIENT, client_id: " clubhouse3 ") do
      assert_equal "clubhouse3", Sso.client_settings.client_id
      assert_equal "clubhouse.example.org", Sso.server_host
    end
  end

  # SEC-INFRA-19: outside development and test, the token call that carries the
  # client secret must be encrypted.
  test "a plain http address is a web address only where plain http is allowed" do
    assert Sso.http_url?("http://clubhouse.test/sso/token", https_only: false)
    assert_not Sso.http_url?("http://clubhouse.example.org/sso/token", https_only: true)
    assert Sso.http_url?("https://clubhouse.example.org/sso/token", https_only: true)
  end

  test "a sign-in address that cannot be read leaves the host blank rather than raising" do
    with_sso_mode(Sso::CLIENT, authorize_url: "not a url") do
      assert_nil Sso.server_host
    end
  end
end
