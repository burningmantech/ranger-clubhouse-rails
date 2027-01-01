# frozen_string_literal: true

require "test_helper"

# config/database.yml's production entry, rendered the way Rails reads it. An RDS host is held to
# the RDS certificate bundle whether or not AWS names one; any other host (the beta's MariaDB)
# connects as it always has.
class DatabaseConfigTest < ActiveSupport::TestCase
  include EnvTestHelper

  RDS_HOST = "clubhouse.abc123.us-west-2.rds.amazonaws.com"

  test "an RDS host checks the server's certificate against the tracked bundle" do
    # Host names are not case-sensitive, so one written in capitals is RDS too.
    [RDS_HOST, RDS_HOST.upcase].each do |host|
      primary = production("RANGER_DB_HOST_NAME" => host, "RANGER_DB_SSL_CA" => nil)

      assert_equal Rails.root.join("config/rds-global-bundle.pem").to_s, primary["sslca"], host
      assert_equal "verify_identity", primary["ssl_mode"], host
      assert File.exist?(primary["sslca"])
    end
  end

  test "a host not on RDS connects as before" do
    primary = production("RANGER_DB_HOST_NAME" => "db", "RANGER_DB_SSL_CA" => nil)

    assert_nil primary["sslca"]
    assert_equal :required, primary["ssl_mode"]
  end

  test "RANGER_DB_SSL_CA wins when it is set, on any host" do
    ["db", RDS_HOST].each do |host|
      primary = production("RANGER_DB_HOST_NAME" => host, "RANGER_DB_SSL_CA" => "/elsewhere/ca.pem")

      assert_equal "/elsewhere/ca.pem", primary["sslca"], host
      assert_equal "verify_identity", primary["ssl_mode"], host
    end
  end

  test "the pool covers every Puma thread and Action Cable's workers" do
    assert_equal 12, production("RAILS_MAX_THREADS" => nil)["pool"]
    assert_equal 20, production("RAILS_MAX_THREADS" => "16")["pool"]
  end

  private

  def production(env)
    with_env(env) do
      ActiveSupport::ConfigurationFile.parse(Rails.root.join("config/database.yml")).dig("production", "primary")
    end
  end
end
