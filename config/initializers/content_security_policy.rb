# frozen_string_literal: true

# The Content Security Policy, in report-only mode (SEC-INFRA-08): browsers
# report what the policy would block to /csp-report (CspReportsController, the
# Error Log's "csp-violation" rows) and block nothing. Enforce it only after a
# release of reports has shown what today's pages load, and test that change.
#
# What the pages load:
# - scripts from the app itself (importmap, Turbo, Stimulus, the vendored Lexxy,
#   intro.js and cropper bundles), plus two inline scripts and the importmap's own
#   tags, which carry the nonce; Google Analytics (production only) and the Google
#   Maps JavaScript API (the People Location Map) from Google's hosts
# - styles from the app, inline style attributes, and the <style> elements Turbo,
#   Google Maps and cropper's web components add, hence 'unsafe-inline' for styles
# - images from the app (Active Storage proxies every upload), data: and blob:
#   URLs (the photo cropper and camera), and the map tiles
# - Action Cable on the app's own host
Rails.application.configure do
  google_maps = %w[https://*.googleapis.com https://*.gstatic.com https://*.google.com
                   https://*.ggpht.com https://*.googleusercontent.com]
  google_analytics = %w[https://*.googletagmanager.com https://*.google-analytics.com
                        https://*.analytics.google.com]

  config.content_security_policy do |policy|
    policy.default_src :self
    policy.base_uri :self
    policy.object_src :none
    # The vetting dialogs frame the app's own pages; nothing else frames it.
    policy.frame_ancestors :self
    policy.form_action :self
    policy.script_src :self, *google_maps, *google_analytics
    policy.style_src :self, :unsafe_inline, "https://fonts.googleapis.com"
    policy.img_src :self, :data, :blob, *google_maps, *google_analytics
    policy.font_src :self, :data, "https://fonts.gstatic.com"
    policy.connect_src :self, *google_maps, *google_analytics
    policy.frame_src :self, *google_maps
    policy.worker_src :self, :blob
    policy.report_uri "/csp-report"
  end

  # Not the Rails template's request.session.id: the Rack session lives in the
  # database (active_record_store), so every response -- /up and the crash page
  # included -- would load a session row and write a new one for a visitor
  # without, and the nonce would print the session cookie's value into the page.
  # A digest of the sign-in cookie stays the same for a whole sign-in, which
  # Turbo needs (it hands the page's nonce to the scripts of the pages it draws
  # next), and reads nothing but the request.
  config.content_security_policy_nonce_generator = lambda do |request|
    cookie = request.cookies["session_id"]
    if cookie.present?
      OpenSSL::HMAC.base64digest("SHA256", Rails.application.secret_key_base, "csp-nonce:#{cookie}")
    else
      SecureRandom.base64(16)
    end
  end
  config.content_security_policy_nonce_directives = %w[script-src]

  config.content_security_policy_report_only = true

  # The browser features no page uses are denied; the camera is the profile
  # photo page's (camera_controller.js). Set as a header rather than through
  # config.permissions_policy, which still sends the old Feature-Policy header.
  config.action_dispatch.default_headers["Permissions-Policy"] = "camera=(self), microphone=(), geolocation=()"
end
