# frozen_string_literal: true

# What another server on the Docker network asks the Clubhouse, with no one at
# the keyboard: the radio server, at the start of every radio call.
#
# Built on ActionController::API, as Sso::ApiController is: no session, no
# CSRF token, no gatekeeper and no Current.person. The year is a parameter,
# never Current.year. Nothing is written but the call's own row in the Request
# Log, where a refused key shows as a 401: no page visit in the Action Log
# (RequestLogger leaves these paths out of it) and no Error Log row for a
# refusal, which a radio server with a stale key would write on every radio
# call. A crash still reaches the Error Log.
#
# No rate limit: every request comes from one address, one per radio call.
class Infrastructure::QueryController < ActionController::API
  before_action :authenticate
  before_action :no_store
  before_action :set_year

  def radio_holder
    # A file part in a request body passes for a scalar, and no query can hold it.
    barcode = params.expect(:barcode)
    return head :bad_request unless barcode.is_a?(String)

    render json: InfrastructureQuery.radio_holder(barcode, @year)
  end

  def checked_out_radios
    render json: { barcodes: InfrastructureQuery.checked_out_radios(@year) }
  end

  private

  # One shared secret, the InfrastructureQueryToken setting. While it is blank
  # every request is refused. Read past the settings cache, which can hand back
  # a key for minutes after it was changed or blanked, and stripped: a space
  # pasted in with the key could never match what a header carries.
  def authenticate
    token = Setting.fresh_value(Setting::INFRASTRUCTURE_QUERY_TOKEN).to_s.strip
    given = request.authorization.to_s[/\ABearer\s+(\S+)\z/i, 1]
    return if token.present? && given && ActiveSupport::SecurityUtils.secure_compare(given, token)

    response.headers["WWW-Authenticate"] = "Bearer"
    head :unauthorized
  end

  def set_year
    @year = Integer(params.expect(:year), 10, exception: false)
    head :bad_request unless @year
  end
end
