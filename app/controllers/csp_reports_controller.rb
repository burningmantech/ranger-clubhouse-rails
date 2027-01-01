# frozen_string_literal: true

# Where browsers send what the report-only Content Security Policy would have
# blocked (config/initializers/content_security_policy.rb). Each report is a
# "csp-violation" row in the Error Log.
#
# Not an ApplicationController: the browser sends no CSRF token, a report may
# come from a signed-out page, and nothing here should run a sign-in lookup.
# Anyone can post here, so a report is capped in size and in rate, and the
# answer is the same whatever arrives.
class CspReportsController < ActionController::Base
  MAX_BYTES = 8.kilobytes

  # The fields that hold an address, in the legacy report ("csp-report") and in
  # the Reporting API's ("url", and its "body").
  URL_FIELDS = %w[document-uri referrer blocked-uri source-file url documentURL blockedURL sourceFile].freeze

  # What the policy names instead of an address: inline, eval, data, and so on.
  KEYWORD = /\A[a-z-]*\z/

  # Stored in place of an address that cannot be read, as ErrorLog does.
  UNREADABLE = "[UNREADABLE]"

  skip_forgery_protection
  rate_limit to: 30, within: 1.minute, with: -> { head :too_many_requests }

  def create
    body = request.body.read(MAX_BYTES + 1).to_s
    report = JSON.parse(body) if body.bytesize <= MAX_BYTES
    ErrorLog.record("csp-violation", data: { report: without_secrets(report) }, request:) if report.is_a?(Hash) || report.is_a?(Array)
    head :no_content
  rescue JSON::ParserError
    head :no_content
  end

  private

  # A page's address can carry a live secret: a reset token in its query, a
  # volunteer link in its path. The Error Log is read by every Admin, so each
  # address keeps only its scheme, host and path, the path masked the way the
  # Request Log masks it.
  def without_secrets(value)
    case value
    when Hash then value.to_h { |key, entry| [key, URL_FIELDS.include?(key) ? stored_address(entry) : without_secrets(entry)] }
    when Array then value.map { without_secrets(it) }
    else value
    end
  end

  def stored_address(value)
    return UNREADABLE unless value.is_a?(String)
    return value if value.match?(KEYWORD)

    uri = URI.parse(value)
    return UNREADABLE unless uri.scheme && uri.host

    port = ":#{uri.port}" unless uri.port == uri.default_port
    "#{uri.scheme}://#{uri.host}#{port}#{RequestLogger.sanitized_path(uri.path)}"
  rescue URI::Error
    UNREADABLE
  end
end
