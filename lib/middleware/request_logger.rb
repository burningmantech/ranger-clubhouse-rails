# frozen_string_literal: true

# Records every request the Clubhouse answers into the Request Log, and as a
# "page" event in the person's Action Log.
#
# Sits at the end of the middleware stack, closest to the application: Current
# still holds the signed-in person on the way back out. The values are taken
# then, and the rows written once the reply has gone out (`after_reply`), so no
# one waits on them. Asset requests are served further up the stack and never
# reach here.
class RequestLogger
  # Requests that would bury the log without telling anyone anything: the
  # health check the load balancer polls, the socket a page holds open, and the
  # browser's policy reports, which write their own Error Log row.
  SKIP_PATHS = ["/up", "/cable", "/csp-report"].freeze

  # Parameters and the complaint about them are the whole point of a rejected
  # request, and the only case worth storing a payload for.
  REJECTED_STATUS = 422

  # Pages a stranger fills in without an account: /register and /volunteer (and
  # every path under it). Neither the Request Log nor the Error Log keeps the
  # parameters or rejected response body from these pages, because the details
  # belong to somebody who has no account and never agreed to the Clubhouse
  # holding them.
  #
  # Under /volunteer the parameters of a rejected request are not kept either:
  # only the email would be masked, and the rest is an applicant's name,
  # address and answers.
  VOLUNTEER_PATH = %r{\A/volunteer(?:/|\z)}
  STRANGER_PATH = Regexp.union(%r{\A/register\z}, VOLUNTEER_PATH)

  # Secrets carried in the address on the public Volunteer Application: the
  # signed confirmation token (/volunteer/confirm/:id) and the application UUID
  # (/volunteer/:id). Replaced before any log writes the path.
  VOLUNTEER_SECRET_PATH = %r{\A(/volunteer(?:/confirm)?)/.+\z}

  # Pages whose rejected answer shows a live secret: the reset form re-renders
  # its token, and the OAuth client list shows a new client secret, once.
  SECRET_RESPONSE_PATH = %r{\A/(?:update-password\z|admin/oauth-client(?:/|\z))}

  # Off in the test environment: a system test ends its transaction as soon as
  # its last request returns, and a row written after that would stay in the
  # test database. The tests of the deferred path turn it on.
  singleton_class.attr_accessor :defer_writes
  self.defer_writes = !Rails.env.test?

  def self.stranger_page?(path)
    path.to_s.match?(STRANGER_PATH)
  end

  # Runs a log write once the reply has gone out, where the server offers that
  # (Puma's rack.after_reply), and at once everywhere else. Current is reset by
  # then, so the block must carry every value it writes. A failure there has no
  # request to fail, and is only logged: it must never reach Puma.
  def self.after_reply(env, &write)
    callbacks = env["rack.after_reply"]
    return write.call unless callbacks && defer_writes

    callbacks << lambda do
      Rails.application.executor.wrap(&write)
    rescue => e
      Rails.logger.error("RequestLogger could not write after the reply: #{e.class}: #{e.message}")
    end
  end

  def self.sanitized_path(path)
    path.to_s.sub(VOLUNTEER_SECRET_PATH, "\\1/[FILTERED]")
  end

  # The url column holds 255 characters.
  URL_LIMIT = 255

  # A page about one person, by their id: the person pages and the HQ Window.
  # The audit question these answer is who looked at whom.
  PERSON_PATH = %r{\A(?:person|hq)/(\d+)(?:/|\z)}
  # One Live entry's detail frame, and nothing else under admin/action-logs.
  ACTION_LOG_DETAIL_PATH = %r{\Aadmin/action-logs/\d+\z}

  def initialize(app)
    @app = app
  end

  def call(env)
    started_at = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    status, headers, body = @app.call(env)
    record(env, status, headers, body, started_at)
    record_failure(env, status)
    [status, headers, body]
  rescue => e
    # Nothing has turned this into a response yet, so record the status it is
    # about to become and let it carry on.
    status = status_for(e)
    record(env, status, {}, nil, started_at)
    record_failure(env, status, e)
    raise
  end

  private

  # The status the reader will see for a failure. An exception on its way out
  # is turned into a response above this point -- a record that does not exist
  # becomes 404, a stale form token 422 -- so calling every one of them 500
  # would fill the failures filter with requests that never failed.
  def status_for(exception)
    ActionDispatch::ExceptionWrapper.new(nil, exception).status_code
  rescue
    500
  end

  # A crash, or an answer in the 500s, goes in the Error Log -- whether or not
  # requests are being recorded. An exception that becomes a 404 or a 422 is
  # the Clubhouse working, and is left out.
  def record_failure(env, status, exception = nil)
    return if status.to_i < 500
    # With no database there is nowhere to write it, and each attempt would
    # hold the request for as long as a connection takes to give up.
    return if exception.is_a?(ActiveRecord::ConnectionNotEstablished) || exception.is_a?(ActiveRecord::ConnectionFailed)
    # An answer in the 500s the application gave on purpose, or has already
    # written a row for. A crash is always recorded.
    return if exception.nil? && env[ErrorLog::HANDLED_ENV]

    request = ActionDispatch::Request.new(env)
    if exception
      ErrorLog.record_exception(exception, "server-exception", extra: { status: }, request:)
    else
      ErrorLog.record("server-error-status", data: { status: }, request:)
    end
  rescue => e
    Rails.logger.error("RequestLogger could not record a failure: #{e.class}: #{e.message}")
  end

  def record(env, status, headers, body, started_at)
    request = ActionDispatch::Request.new(env)
    return unless record?(request)

    # One switch for the whole middleware: with recording off the Clubhouse
    # keeps no note of a request at all -- neither the entry in the Request Log
    # nor the page in the Action Log.
    return unless Setting.get_value(Setting::REQUEST_LOG_ENABLED)

    # Measured now, as the answer leaves the application: the rows below may be
    # written after the reply, and Current is gone by then.
    elapsed_ms = (Process.clock_gettime(Process::CLOCK_MONOTONIC) - started_at) * 1_000
    path = path_for(request)
    person_id = Current.person&.id

    row = {
      person_id:,
      ips: request.remote_ip.to_s,
      url: path,
      status:,
      method: request.request_method,
      response_size: response_size(headers, body),
      completion_time: elapsed_ms,
      request_payload: request_payload(request, status),
      response_payload: response_payload(request, body, status)
    }

    # Rails' own paths, autocomplete lookups, and Action Log Live detail frames
    # are not pages anybody visited: an Active Storage redirect is a page's
    # images arriving, and expanding a Live Action Log row must not feed a new
    # page-visit back into the Live stream. The radio server asks
    # infrastructure/query at the start of every radio call, with nobody signed
    # in: the Request Log keeps each call, and the Action Log none.
    visit = !(path.start_with?("rails/", "me/messages/suggest_callsigns", "autocomplete/search",
                               "infrastructure/query/") ||
              path.match?(ACTION_LOG_DETAIL_PATH))

    # The controller notes where a request came from only once the request gets
    # that far. A signed-out visitor sent to the sign-in page, a path nothing
    # answers and an outdated browser never do -- most of what a crawler asks
    # for -- and their visits would be recorded as coming from nowhere.
    ip_address = Current.ip_address || request.remote_ip
    user_agent = Current.user_agent || request.user_agent

    self.class.after_reply(env) do
      RequestLog.record(**row)
      next unless visit

      Current.set(ip_address:, user_agent:) do
        ActionLog.record(person_id, "page-visit", path, nil, path[PERSON_PATH, 1]&.to_i)
      end
    rescue => e
      note_unrecorded(e, request)
    end
  rescue => e
    note_unrecorded(e, request)
  end

  # A request that was answered must not fail because the note about it could
  # not be written.
  def note_unrecorded(exception, request)
    Rails.logger.error("RequestLogger could not record a request: #{exception.class}: #{exception.message}")
    ErrorLog.record_exception(exception, "page-request", request:)
  end

  # An Active Storage path is a page's images or files arriving, and its signed
  # blob id is a permanent link to the file: neither log keeps it.
  def record?(request)
    request.request_method != "OPTIONS" && SKIP_PATHS.exclude?(request.path) &&
      !request.path.start_with?("/rails/active_storage/")
  end

  # The path alone, with secret /volunteer/... segments masked. A query string
  # can carry the same personal data the payload filter hides, and it is not
  # covered by that filter.
  def path_for(request)
    self.class.sanitized_path(request.path).delete_prefix("/").presence&.truncate(URL_LIMIT) || "/"
  end

  def response_size(headers, body)
    length = headers["content-length"] || headers["Content-Length"]
    return length.to_i if length

    # A download is never read just to measure it -- that would pull the whole
    # file into memory for the sake of one number.
    return 0 if body.nil? || body.respond_to?(:to_path)

    body.respond_to?(:body) ? body.body.to_s.bytesize : 0
  end

  # Masked before it is stored. The filter is built here rather than taken
  # from the request, which only carries one once the application has put it
  # there -- and a password reaching this method unmasked is written to a
  # table people read.
  def request_payload(request, status)
    return nil unless status == REJECTED_STATUS
    return nil if request.path.match?(VOLUNTEER_PATH)

    values = readable_values(request.parameters.except("controller", "action"))

    JSON.generate(parameter_filter.filter(values))
  rescue
    nil
  end

  # An uploaded file has no useful text form -- writing one out gives an object
  # address and nothing else. Its name is the part worth keeping, and it can
  # sit at any depth, so the whole structure is walked.
  def readable_values(value)
    case value
    when ActionDispatch::Http::UploadedFile then value.original_filename
    when Hash then value.transform_values { |entry| readable_values(entry) }
    when Array then value.map { |entry| readable_values(entry) }
    else value
    end
  end

  def parameter_filter
    @parameter_filter ||= ActiveSupport::ParameterFilter.new(Rails.application.config.filter_parameters)
  end

  def response_payload(request, body, status)
    return nil unless status == REJECTED_STATUS && body.respond_to?(:body)
    return nil if self.class.stranger_page?(request.path) || request.path.match?(SECRET_RESPONSE_PATH)

    body.body
  end
end
