# frozen_string_literal: true

require "test_helper"

class RequestLoggerTest < ActionDispatch::IntegrationTest
  include AuthenticationTestHelper
  include TimesheetAdminTestHelper # ensure_role / grant_role

  # A response body of the shape ActionDispatch hands back: enumerable, and
  # able to give up its whole content at once.
  class StubBody
    def initialize(text)
      @text = text
    end

    def body
      @text
    end

    def each
      yield @text
    end
  end

  # A response backed by a file on disk: Rack serves it by path rather than by
  # reading it, and reading it here would be the bug.
  class FileishBody
    def to_path
      "/tmp/export.csv"
    end

    def body
      raise "the body must not be read"
    end

    def each
      yield ""
    end
  end

  setup do
    Rails.cache.clear
    Current.reset
    RequestLog.delete_all
    ErrorLog.delete_all

    enable_recording(true)

    @person = person(:active_ranger)
  end

  teardown do
    Current.reset
    Rails.cache.clear
  end

  def enable_recording(enabled)
    Setting.where(name: Setting::REQUEST_LOG_ENABLED).delete_all
    Setting.create!(name: Setting::REQUEST_LOG_ENABLED, value: enabled.to_s)
  end

  # Runs one request through the middleware alone, with a stubbed application
  # underneath it.
  def run_request(path, status: 200, method: "GET", body: "ok", headers: {}, **env_options)
    app = ->(_env) { [status, headers, StubBody.new(body)] }
    env = Rack::MockRequest.env_for(path, method: method, **env_options)

    RequestLogger.new(app).call(env)
  end

  # Makes recording fail the way a database problem would, then puts it back.
  def with_failing_record
    original = RequestLog.method(:record)
    RequestLog.define_singleton_method(:record) { |**| raise ActiveRecord::StatementInvalid, "no room" }
    yield
  ensure
    RequestLog.define_singleton_method(:record, original)
  end

  def run_failing_request(exception)
    app = ->(_env) { raise exception }

    RequestLogger.new(app).call(Rack::MockRequest.env_for("/me/dashboard"))
  end

  test "records an answered request" do
    run_request("/me/dashboard", status: 200, body: "hello")

    log = RequestLog.last

    assert_equal "me/dashboard", log.url
    assert_equal 200, log.status
    assert_equal "GET", log.method
    assert_equal 5, log.response_size
    assert log.completion_time >= 0
  end

  test "prefers the content length the response declares" do
    run_request("/me/dashboard", headers: { "content-length" => "1234" })

    assert_equal 1234, RequestLog.last.response_size
  end

  test "records the signed-in person" do
    Current.person = @person

    run_request("/me/dashboard")

    assert_equal @person.id, RequestLog.last.person_id
  end

  test "stores the root path as something readable" do
    run_request("/")

    assert_equal "/", RequestLog.last.url
  end

  test "leaves the query string out of the recorded path" do
    run_request("/me/dashboard?token=secret")

    assert_equal "me/dashboard", RequestLog.last.url
    assert_no_match "secret", RequestLog.last.url
  end

  test "keeps what was sent and returned only for a rejected request" do
    run_request("/me/profile", method: "POST", status: 422, body: "<p>Try again</p>",
                params: { "callsign" => "Bumblebee", "password" => "hunter2" })

    log = RequestLog.last

    assert_match "Bumblebee", log.request_payload
    assert_no_match(/hunter2/, log.request_payload)
    assert_equal "<p>Try again</p>", log.response_payload
  end

  # SEC-AUTHN-01: the reset form re-renders its live token at 422, and the
  # OAuth client list shows a new secret at 422.
  test "keeps no rejected page that shows a live secret" do
    run_request("/update-password", method: "POST", status: 422,
                body: %(<input type="hidden" name="token" value="live-reset-token">))
    run_request("/admin/oauth-client/7", method: "PATCH", status: 422, body: "<code>new-client-secret</code>")
    run_request("/admin/oauth-client", method: "POST", status: 422, body: "<code>new-client-secret</code>")

    assert_equal [nil, nil, nil], RequestLog.order(:id).pluck(:response_payload)
  end

  test "keeps no payloads for a request that succeeded" do
    run_request("/me/profile", method: "POST", status: 200,
                params: { "callsign" => "Bumblebee" })

    log = RequestLog.last

    assert_nil log.request_payload
    assert_nil log.response_payload
  end

  test "records a failure as a failure and lets it carry on" do
    assert_raises(ArgumentError) { run_failing_request(ArgumentError.new("boom")) }

    assert_equal 500, RequestLog.last.status
  end

  test "writes a crash to the error log, even with request recording off" do
    enable_recording(false)
    Current.person = @person

    assert_raises(ArgumentError) { run_failing_request(ArgumentError.new("boom")) }

    log = ErrorLog.last
    assert_equal "server-exception", log.error_type
    assert_equal "boom", log.data.dig("exception", "message")
    assert_equal @person.id, log.person_id
    assert_match %r{/me/dashboard\z}, log.url
  end

  test "writes an answer in the 500s to the error log" do
    Current.person = @person

    run_request("/me/dashboard?name=Hubcap", status: 503)

    log = ErrorLog.last
    assert_equal "server-error-status", log.error_type
    assert_equal 503, log.data["status"]
    assert_equal @person.id, log.person_id
    assert_equal "http://example.org/me/dashboard", log.url
  end

  test "writes no second row for a failure the application already accounted for" do
    app = lambda do |env|
      ErrorLog.record("oauth2-client-failed", request: ActionDispatch::Request.new(env))
      [502, {}, StubBody.new("no")]
    end
    RequestLogger.new(app).call(Rack::MockRequest.env_for("/sso/callback"))
    run_request("/register", status: 503, ErrorLog::HANDLED_ENV => true)

    assert_equal ["oauth2-client-failed"], ErrorLog.pluck(:error_type)
  end

  test "keeps nothing a stranger typed into the registration form" do
    app = ->(_env) { raise "boom" }
    env = Rack::MockRequest.env_for("/register", method: "POST", params: { register_form: { street1: "1 Main" } })

    assert_raises(RuntimeError) { RequestLogger.new(app).call(env) }

    assert_equal "[NOT STORED]", ErrorLog.last.data["parameters"]
  end

  test "identifies stranger pages and masks /volunteer secret segments" do
    assert RequestLogger.stranger_page?("/register")
    assert RequestLogger.stranger_page?("/volunteer")
    assert RequestLogger.stranger_page?("/volunteer/0193a8b2-4c1d-7e9f-8a2b-3c4d5e6f7a8b")
    assert RequestLogger.stranger_page?("/volunteer/confirm/signed-token-abc")
    assert_not RequestLogger.stranger_page?("/register/extra")
    assert_not RequestLogger.stranger_page?("/volunteers/123")
    assert_not RequestLogger.stranger_page?("/me/dashboard")

    assert_equal "/volunteer", RequestLogger.sanitized_path("/volunteer")
    assert_equal "/volunteer/[FILTERED]",
                 RequestLogger.sanitized_path("/volunteer/0193a8b2-4c1d-7e9f-8a2b-3c4d5e6f7a8b")
    assert_equal "/volunteer/confirm/[FILTERED]",
                 RequestLogger.sanitized_path("/volunteer/confirm/signed-token-abc")
    assert_equal "/volunteers/123", RequestLogger.sanitized_path("/volunteers/123")
    assert_equal "/register", RequestLogger.sanitized_path("/register")
  end

  test "a 422 on /register still stores its masked parameters and no response body" do
    run_request("/register", method: "POST", status: 422, body: "<p>Secret Name</p>",
                params: { "register_form" => { "first_name" => "Hubcap" } })

    log = RequestLog.last
    assert_equal "register", log.url
    assert_match "Hubcap", log.request_payload.to_s
    assert_nil log.response_payload
  end

  test "a 422 under /volunteer stores no parameters or response body and masks any UUID or token" do
    uuid = "0193a8b2-4c1d-7e9f-8a2b-3c4d5e6f7a8b"
    token = "signed-confirm-token-999"

    run_request("/volunteer", method: "POST", status: 422, body: "<p>Secret Name</p>",
                params: { "volunteer" => { "email" => "stranger@example.com", "first_name" => "Secret" } })
    root_log = RequestLog.last
    assert_equal "volunteer", root_log.url
    assert_nil root_log.request_payload
    assert_nil root_log.response_payload

    run_request("/volunteer/#{uuid}", method: "PATCH", status: 422, body: "<p>Secret Story</p>",
                params: { "prospective_application" => { "why_volunteer" => "Secret Story" } })
    uuid_log = RequestLog.last
    assert_equal "volunteer/[FILTERED]", uuid_log.url
    assert_no_match uuid, uuid_log.url
    assert_nil uuid_log.request_payload
    assert_nil uuid_log.response_payload
    assert_equal "volunteer/[FILTERED]", ActionLog.where(event: "page-visit").last.message

    run_request("/volunteer/confirm/#{token}", method: "POST", status: 422, body: "<p>Expired</p>",
                params: { "confirm" => "1" })
    token_log = RequestLog.last
    assert_equal "volunteer/confirm/[FILTERED]", token_log.url
    assert_no_match token, token_log.url
    assert_nil token_log.request_payload
    assert_nil token_log.response_payload
    assert_equal "volunteer/confirm/[FILTERED]", ActionLog.where(event: "page-visit").last.message
  end

  test "a 500 under /volunteer stores no parameters and no UUID or token in request_log or error_logs" do
    uuid = "0193a8b2-4c1d-7e9f-8a2b-3c4d5e6f7a8b"
    token = "signed-confirm-token-999"
    crashing_app = ->(_env) { raise "boom" }

    env = Rack::MockRequest.env_for("/volunteer", method: "POST",
                                    params: { volunteer: { first_name: "Secret", street1: "1 Main" } })
    assert_raises(RuntimeError) { RequestLogger.new(crashing_app).call(env) }

    err = ErrorLog.last
    assert_equal "http://example.org/volunteer", err.url
    assert_equal "http://example.org/volunteer", err.data["url"]
    assert_equal "[NOT STORED]", err.data["parameters"]
    assert_nil RequestLog.last.request_payload

    env = Rack::MockRequest.env_for("/volunteer/#{uuid}", method: "PATCH",
                                    params: { prospective_application: { street1: "1 Main" } })
    assert_raises(RuntimeError) { RequestLogger.new(crashing_app).call(env) }

    err = ErrorLog.last
    assert_equal "http://example.org/volunteer/[FILTERED]", err.url
    assert_equal "http://example.org/volunteer/[FILTERED]", err.data["url"]
    assert_no_match uuid, err.url
    assert_equal "[NOT STORED]", err.data["parameters"]
    assert_equal "volunteer/[FILTERED]", RequestLog.last.url
    assert_nil RequestLog.last.request_payload

    run_request("/volunteer/confirm/#{token}", method: "POST", status: 500,
                params: { "secret" => "value" })
    err = ErrorLog.last
    assert_equal "http://example.org/volunteer/confirm/[FILTERED]", err.url
    assert_no_match token, err.url
    assert_equal "[NOT STORED]", err.data["parameters"]
    assert_equal "volunteer/confirm/[FILTERED]", RequestLog.last.url
    assert_nil RequestLog.last.request_payload
  end

  test "real /volunteer/confirm/:id and /volunteer/:id requests keep tokens and UUIDs out of request_log and action_logs" do
    Setting.find_or_initialize_by(name: Setting::VOLUNTEER_APPLICATION_ENABLED).update!(value: "true")
    application = ProspectiveApplication.create!(
      email: "logger.real@example.com",
      year: 2026,
      status: ProspectiveApplication::STATUS_HOLD_EMAIL_VERIFY
    )
    token = application.email_verification_token

    get volunteer_confirm_path(id: token)
    assert_response :success

    confirm_get_log = RequestLog.order(:id).last
    assert_equal "volunteer/confirm/[FILTERED]", confirm_get_log.url
    assert_no_match token, confirm_get_log.url
    assert_equal "volunteer/confirm/[FILTERED]", ActionLog.where(event: "page-visit").order(:id).last.message

    post volunteer_confirm_path(id: token)
    assert_response :see_other

    confirm_post_log = RequestLog.order(:id).last
    assert_equal "volunteer/confirm/[FILTERED]", confirm_post_log.url
    assert_no_match token, confirm_post_log.url

    get volunteer_application_path(id: application.uuid)
    assert_response :success

    app_log = RequestLog.order(:id).last
    assert_equal "volunteer/[FILTERED]", app_log.url
    assert_no_match application.uuid, app_log.url
    assert_equal "volunteer/[FILTERED]", ActionLog.where(event: "page-visit").order(:id).last.message
  end

  test "still records a crash whose request cannot be read or holds bytes that are not text" do
    app = ->(_env) { raise "boom" }
    env = Rack::MockRequest.env_for("/me/dashboard?a=%ff", "HTTP_X_ODD" => "caf\xE9".b,
                                                           "HTTP_X_CSRF_TOKEN" => "abc")

    assert_raises(RuntimeError) { RequestLogger.new(app).call(env) }

    data = ErrorLog.last.data
    assert_equal "caf\uFFFD", data.dig("headers", "HTTP_X_ODD")
    assert_equal "[FILTERED]", data.dig("headers", "HTTP_X_CSRF_TOKEN")
  end

  test "does not try the error log when the database is what failed" do
    assert_raises(ActiveRecord::ConnectionNotEstablished) do
      run_failing_request(ActiveRecord::ConnectionNotEstablished.new("down"))
    end

    assert_equal 0, ErrorLog.where(error_type: "server-exception").count
  end

  test "keeps passwords and the session cookie out of the error log" do
    app = ->(_env) { raise "boom" }
    env = Rack::MockRequest.env_for("/session", method: "POST", params: { password: "hunter2" },
                                                "HTTP_COOKIE" => "session=abc")

    assert_raises(RuntimeError) { RequestLogger.new(app).call(env) }

    data = ErrorLog.last.data
    assert_equal "[FILTERED]", data.dig("parameters", "password")
    assert_not data["headers"].key?("HTTP_COOKIE")
  end

  test "writes nothing to the error log for a missing record or a rejection" do
    assert_raises(ActiveRecord::RecordNotFound) { run_failing_request(ActiveRecord::RecordNotFound.new("nope")) }
    run_request("/me/dashboard", status: 422)

    assert_equal 0, ErrorLog.count
  end

  test "records the status the reader will actually be shown, not always 500" do
    assert_raises(ActiveRecord::RecordNotFound) { run_failing_request(ActiveRecord::RecordNotFound.new("nope")) }

    assert_equal 404, RequestLog.last.status
  end

  test "records a stale form token as the rejection it becomes" do
    assert_raises(ActionController::InvalidAuthenticityToken) do
      run_failing_request(ActionController::InvalidAuthenticityToken.new)
    end

    assert_equal 422, RequestLog.last.status
  end

  test "keeps the name of an uploaded file rather than the object behind it" do
    upload = ActionDispatch::Http::UploadedFile.new(tempfile: Tempfile.new("x"), filename: "headshot.jpg",
                                                    type: "image/jpeg")
    app = ->(_env) { [422, {}, StubBody.new("nope")] }
    env = Rack::MockRequest.env_for("/me/photo", method: "POST")
    env["action_dispatch.request.request_parameters"] = { "person" => { "photo" => upload } }

    RequestLogger.new(app).call(env)

    assert_equal '{"person":{"photo":"headshot.jpg"}}', RequestLog.last.request_payload
  end

  test "does not read a download into memory just to measure it" do
    app = ->(_env) { [200, {}, FileishBody.new] }

    RequestLogger.new(app).call(Rack::MockRequest.env_for("/export.csv"))

    assert_equal 0, RequestLog.last.response_size
  end

  test "skips the health check and the socket" do
    run_request("/up")
    run_request("/cable")

    assert_equal 0, RequestLog.count
  end

  test "skips the policy reports a browser sends, and the refusals they draw" do
    assert_no_difference -> { ActionLog.count } do
      run_request("/csp-report", method: "POST", status: 204)
      run_request("/csp-report", method: "POST", status: 429)
    end

    assert_equal 0, RequestLog.count
  end

  test "skips a preflight request" do
    run_request("/me/dashboard", method: "OPTIONS")

    assert_equal 0, RequestLog.count
  end

  # The error log is as much the point of this test as the other two counts.
  # With recording off the middleware used to raise on every single request and
  # write the crash there, which left the two counts below at zero for the
  # wrong reason.
  test "records nothing while recording is switched off" do
    enable_recording(false)

    status, = run_request("/me/dashboard")

    assert_equal 200, status
    assert_equal 0, RequestLog.count
    assert_equal 0, ActionLog.count
    assert_equal 0, ErrorLog.count
  end

  test "answers the request even when the log cannot be written" do
    with_failing_record do
      status, = run_request("/me/dashboard")

      assert_equal 200, status
    end

    assert_equal 0, RequestLog.count
  end

  # OPT-PERF-WEB-02: under Puma the rows wait until the reply has gone, by
  # which time Current has been reset, so every value is taken beforehand.
  test "writes its rows after the reply when the server offers to" do
    RequestLogger.defer_writes = true
    callbacks = []
    Current.person = @person
    Current.ip_address = "203.0.113.9"
    Current.user_agent = "Probe/1.0"

    status, = run_request("/person/#{@person.id}", "rack.after_reply" => callbacks)
    Current.clear_all # what the executor does once the request ends

    assert_equal 200, status
    assert_equal 0, RequestLog.count
    assert_equal 1, callbacks.size

    callbacks.each(&:call)

    log = RequestLog.last
    assert_equal ["person/#{@person.id}", @person.id], [log.url, log.person_id]
    visit = ActionLog.where(event: "page-visit").last
    assert_equal [@person.id, @person.id, "203.0.113.9", "Probe/1.0"],
                 [visit.person_id, visit.target_person_id, visit.ip, visit.user_agent]
    assert_nil Current.ip_address
  ensure
    RequestLogger.defer_writes = false
  end

  test "a write after the reply that fails is logged, never raised into the server" do
    RequestLogger.defer_writes = true
    callbacks = []
    run_request("/me/dashboard", "rack.after_reply" => callbacks)

    with_failing_record { callbacks.each(&:call) }

    assert_equal 0, RequestLog.count
    assert_equal "page-request", ErrorLog.last.error_type
  ensure
    RequestLogger.defer_writes = false
  end

  test "records the page as an action of the signed-in person" do
    Current.person = @person

    run_request("/me/dashboard")

    log = ActionLog.last

    assert_equal "page-visit", log.event
    assert_equal "me/dashboard", log.message
    assert_equal @person.id, log.person_id
    assert_nil log.target_person_id
  end

  test "records whose page it was" do
    run_request("/person/#{@person.id}/timesheets")

    assert_equal @person.id, ActionLog.last.target_person_id

    run_request("/hq/#{@person.id}")

    assert_equal @person.id, ActionLog.last.target_person_id

    run_request("/person/bulk-lookup")

    assert_nil ActionLog.last.target_person_id
  end

  # An Active Storage path is a page's images arriving, and its signed blob id
  # is a permanent link to the file (SEC-INFRA-06): neither log keeps it.
  test "records nothing for Active Storage paths" do
    run_request("/rails/active_storage/blobs/redirect/abcd1234/headshot.jpg")

    assert_equal 0, RequestLog.count
    assert_equal 0, ActionLog.where(event: "page-visit").count
  end

  test "does not count Rails' own paths as pages visited" do
    run_request("/rails/mailers")

    assert_equal "rails/mailers", RequestLog.last.url
    assert_equal 0, ActionLog.where(event: "page-visit").count
  end

  test "does not count Action Log Live detail frames as pages visited" do
    run_request("/admin/action-logs/42")

    assert_equal "admin/action-logs/42", RequestLog.last.url
    assert_equal 0, ActionLog.where(event: "page-visit").count

    run_request("/admin/action-logs")
    run_request("/admin/action-logs/export")

    assert_equal 1, ActionLog.where(event: "page-visit", message: "admin/action-logs").count
    assert_equal 1, ActionLog.where(event: "page-visit", message: "admin/action-logs/export").count
  end

  test "records a real request end to end" do
    ensure_role(Role::ADMIN, "Admin")
    grant_role(@person, Role::ADMIN)
    sign_in_as(@person)

    get admin_request_logs_path

    assert_response :success

    log = RequestLog.last

    assert_equal "admin/request-logs", log.url
    assert_equal @person.id, log.person_id
    assert_equal 200, log.status
    assert_equal "GET", log.method
    assert log.response_size.positive?
  end

  # The controller notes where a request came from only once the request gets
  # that far, and most of what a crawler asks for never does: a signed-out
  # visitor is sent to the sign-in page first, a path nothing answers reaches
  # no controller, and an outdated browser is turned away at the door.
  test "records where a page was asked from even when no controller got that far" do
    crawler = {
      "X-Forwarded-For" => "203.0.113.7",
      "User-Agent" => "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) " \
                      "Chrome/91.0.4472.124 Safari/537.36"
    }

    get "/me", headers: crawler
    assert_response :redirect

    get "/no-such-page", headers: crawler
    assert_response :not_found

    get "/", headers: crawler
    assert_response :not_acceptable

    visits = ActionLog.where(event: "page-visit").order(:id)

    assert_equal ["me", "no-such-page", "/"], visits.map(&:message)
    visits.each do |visit|
      assert_equal "203.0.113.7", visit.ip, visit.message
      assert_equal crawler["User-Agent"], visit.user_agent, visit.message
    end
  end
end
