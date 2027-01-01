# frozen_string_literal: true

class ActiveStorageCacheControl
  def initialize(app)
    @app = app
  end

  def call(env)
    status, headers, response = @app.call(env)

    # A proxied file (a member's photo) is kept a year by the reader's own
    # browser and never by a shared cache. A new photo is a new blob, so a new
    # address: the long cache cannot show a replaced one. A failure keeps the
    # app's own header, so a photo that failed once loads on the next visit.
    if env["PATH_INFO"].start_with?("/rails/active_storage/blobs/proxy") && (status.to_i.between?(200, 299) || status.to_i == 304)
      headers["Cache-Control"] = "private, max-age=31536000, immutable"
    end

    [status, headers, response]
  end
end
