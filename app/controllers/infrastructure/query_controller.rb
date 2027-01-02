# frozen_string_literal: true

# What another server on the Docker network asks the Clubhouse, with no one at
# the keyboard: the radio server, at the start of every radio call.
#
# Built on ActionController::API, as Sso::ApiController is: no session, no
# CSRF token, no gatekeeper and no Current.person. The year is a parameter,
# never Current.year. Nothing is written: no row, and no entry in the Request,
# Action or Error Log (RequestLogger leaves these paths out), so a refused key
# shows only in the server's own log. A radio server with a stale key would
# otherwise write a row for every radio call.
#
# No rate limit: every request comes from one address, one per radio call.
class Infrastructure::QueryController < ActionController::API
  before_action :authenticate
  before_action :no_store
  before_action :set_year

  def radio_holder
    render json: InfrastructureQuery.radio_holder(params.expect(:barcode), @year)
  end

  def checked_out_radios
    render json: { barcodes: InfrastructureQuery.checked_out_radios(@year) }
  end

  private

  # One shared secret, the InfrastructureQueryToken setting. While it is blank
  # every request is refused.
  def authenticate
    token = Setting.get_value(Setting::INFRASTRUCTURE_QUERY_TOKEN)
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
