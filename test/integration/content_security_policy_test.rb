# frozen_string_literal: true

require "test_helper"

# The Content Security Policy is report-only (SEC-INFRA-08): it must report and
# never block until the owner decides to enforce it.
class ContentSecurityPolicyTest < ActionDispatch::IntegrationTest
  include AuthenticationTestHelper

  REPORT_ONLY = "Content-Security-Policy-Report-Only"

  test "a page carries the report-only policy and no enforcing one" do
    sign_in_as(person(:active_ranger))
    get me_root_url

    assert_response :success
    policy = response.headers[REPORT_ONLY]
    assert_includes policy, "default-src 'self'"
    assert_includes policy, "object-src 'none'"
    assert_includes policy, "report-uri /csp-report"
    assert_nil response.headers["Content-Security-Policy"]
    assert_equal "camera=(self), microphone=(), geolocation=()", response.headers["Permissions-Policy"]

    # The inline theme script and the importmap carry the nonce the header names.
    nonce = policy[/'nonce-([^']+)'/, 1]
    assert nonce.present?
    assert_select "head script[nonce=?]", nonce, text: /prefers-color-scheme/
    assert_select "script[type=importmap][nonce=?]", nonce
  end

  # Turbo hands the first page's nonce to the scripts of the pages it draws
  # next, so it must not change under a sign-in; without one it is random.
  test "the nonce holds for a whole sign-in" do
    nonce = -> { get root_url; response.headers[REPORT_ONLY][/'nonce-([^']+)'/, 1] }
    signed_out = nonce.call
    assert_not_equal signed_out, nonce.call

    cookies["session_id"] = "a-sign-in-cookie"
    signed_in = nonce.call
    assert_equal signed_in, nonce.call
    assert_not_includes signed_in, "a-sign-in-cookie"
  end

  test "a violation report is written to the Error Log" do
    report = { "csp-report" => { "document-uri" => "https://example.com/me", "violated-directive" => "script-src" } }

    assert_difference -> { ErrorLog.where(error_type: "csp-violation").count } do
      post csp_report_url, params: report.to_json, headers: { "Content-Type" => "application/csp-report" }
    end
    assert_response :no_content
    assert_equal "script-src", ErrorLog.where(error_type: "csp-violation").last.data["report"]["csp-report"]["violated-directive"]
  end

  # A page's address can carry a live secret, and every Admin reads the Error
  # Log: no query, fragment or secret path segment is kept, in either shape.
  def post_report(body, content_type)
    post csp_report_url, params: body.to_json, headers: { "Content-Type" => content_type }
    assert_response :no_content
    row = ErrorLog.where(error_type: "csp-violation").order(:id).last
    [row, "#{row.url} #{row.data.to_json}"]
  end

  def assert_no_secret(stored)
    assert_no_match "SECRET", stored
    assert_no_match "c0ffee", stored
    assert_not_includes stored, "?"
    assert_not_includes stored, "#frag"
  end

  test "a legacy report keeps no secret from any address it names" do
    [
      "https://example.com/reset-token?token=SECRET",
      "https://example.com/volunteer/confirm/c0ffee-SECRET",
      "https://example.com/volunteer/c0ffee00-0000-4000-8000-000000000000#frag"
    ].each do |page|
      row, stored = post_report(
        { "csp-report" => { "document-uri" => page, "referrer" => "https://example.com/me?token=SECRET",
                            "blocked-uri" => "https://tracker.example.net/x.js?id=SECRET",
                            "source-file" => page, "violated-directive" => "script-src" } },
        "application/csp-report"
      )

      assert_no_secret stored
      report = row.data["report"]["csp-report"]
      assert_equal "https://tracker.example.net/x.js", report["blocked-uri"]
      assert_equal "https://example.com/me", report["referrer"]
      assert_equal "script-src", report["violated-directive"]
    end

    _, stored = post_report({ "csp-report" => { "document-uri" => "https://example.com/volunteer/confirm/c0ffee" } },
                            "application/csp-report")
    assert_includes stored, "https://example.com/volunteer/confirm/[FILTERED]"
  end

  test "a Reporting API report keeps no secret from any address it names" do
    [
      "https://example.com/reset-token?token=SECRET",
      "https://example.com/volunteer/confirm/c0ffee-SECRET"
    ].each do |page|
      row, stored = post_report(
        [{ "type" => "csp-violation", "url" => page,
           "body" => { "documentURL" => page, "referrer" => "https://example.com/me?q=SECRET#frag",
                       "blockedURL" => "https://tracker.example.net:8443/x.js?SECRET", "sourceFile" => page,
                       "effectiveDirective" => "script-src-elem" } }],
        "application/reports+json"
      )

      assert_no_secret stored
      body = row.data["report"].first["body"]
      assert_equal "https://tracker.example.net:8443/x.js", body["blockedURL"]
      assert_equal "https://example.com/me", body["referrer"]
    end
  end

  test "a keyword is kept and an address that cannot be read is not stored" do
    row, = post_report({ "csp-report" => { "blocked-uri" => "inline", "source-file" => "not a url ?token=SECRET",
                                           "document-uri" => 42 } },
                       "application/csp-report")

    report = row.data["report"]["csp-report"]
    assert_equal "inline", report["blocked-uri"]
    assert_equal "[UNREADABLE]", report["source-file"]
    assert_equal "[UNREADABLE]", report["document-uri"]
  end

  test "an oversized or unreadable report writes nothing" do
    assert_no_difference -> { ErrorLog.count } do
      post csp_report_url, params: "not json", headers: { "Content-Type" => "application/csp-report" }
      post csp_report_url, params: { pad: "x" * 9.kilobytes }.to_json, headers: { "Content-Type" => "application/csp-report" }
    end
    assert_response :no_content
  end
end
