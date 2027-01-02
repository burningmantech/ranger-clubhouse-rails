require_relative "boot"

# Each framework the app uses; Action Mailbox and Action Text are left out (nothing uses them)
require "rails"
require "active_model/railtie"
require "active_job/railtie"
require "active_record/railtie"
require "active_storage/engine"
require "action_controller/railtie"
require "action_mailer/railtie"
require "action_view/railtie"
require "action_cable/engine"
require "rails/test_unit/railtie"

# Require the gems listed in Gemfile, including any gems
# you've limited to :test, :development, or :production.
Bundler.require(*Rails.groups)

module Clubhouse3
  class Application < Rails::Application
    # Initialize configuration defaults for originally generated Rails version.
    config.load_defaults 8.0

    # Please, add to the `ignore` list any other `lib` subdirectories that do
    # not contain `.rb` files, or that should not be reloaded or eager loaded.
    # Common ones are `templates`, `generators`, or `middleware`, for example.
    config.autoload_paths << "app/forms"
    config.autoload_paths << "app/lib/reports"
    # lib/middleware is required by hand below: the middleware stack is built
    # while the app boots, and a constant that is autoloaded cannot be named
    # that early.
    config.autoload_lib(ignore: %w[assets tasks middleware])

    require_relative "../lib/middleware/request_logger"
    require_relative "../lib/middleware/not_found_page"
    require_relative "../lib/middleware/active_storage_cache_control"

    # A failed request is answered by ErrorPages (app/lib): the crash page for a
    # reader, the static files in public/ for the rest. A lambda, because the
    # constant is autoloaded and cannot be named while the app boots.
    config.exceptions_app = ->(env) { ErrorPages.call(env) }

    # The paths answered whatever Host the request names, wherever the Host is
    # checked (config.hosts: production with RANGER_CLUBHOUSE_HOST, and
    # development). The load balancer's health check sends the task's own IP,
    # and the radio server calls Puma by its container name (web:3000). Whole
    # paths, slashes squeezed as the router squeezes them, so that nothing else
    # under a prefix (/infrastructure/query/..) is let past the check.
    config.host_authorization = {
      exclude: ->(request) {
        request.path.squeeze("/").in?(%w[/up /infrastructure/query/radio-holder /infrastructure/query/checked-out-radios])
      }
    }

    # Appended, so both run next to the application. RequestLogger can still read
    # the signed-in person off Current. NotFoundPage, inside it, draws Page Not
    # Found below the session, flash and cookie middleware, and the request log
    # records the page the reader was given.
    config.middleware.use RequestLogger
    config.middleware.use NotFoundPage
    config.middleware.insert_before ActionDispatch::Static, ActiveStorageCacheControl

    # Configuration for the application, engines, and railties goes here.
    #
    # These settings can be overridden in specific environments using the files
    # in config/environments, which are processed later.
    #
    # config.time_zone = "Central Time (US & Canada)"
    # config.eager_load_paths << Rails.root.join("extras")

    config.session_store :active_record_store

    config.time_zone = "America/Phoenix"
    config.active_record.default_timezone = :local

    config.active_storage.variant_processor = :vips

    # Whether broadcast email may go to each Ranger's own address. Off here, so
    # any environment that does not say otherwise holds it back -- a dev copy of
    # the database is full of real people. See Rbs.email_mode.
    config.x.rbs_email_rangers = false

    # Whether all other mail goes out through Amazon SES. Off here for the same
    # reason; only production can turn it on. See SesMailDelivery.install!.
    config.x.ses_mail_live = false

    # Cache the settings before the first request. Only config.ru runs this
    # hook, so tasks and the image build, which has no database, skip it.
    # Development skips it too: its cache lives in each process, so the job
    # workers Puma forks would keep a copy that no save could clear.
    # A database that cannot answer yet must not stop the boot.
    server do
      Setting.cache_all unless Rails.env.development?
    rescue ActiveRecord::ActiveRecordError => e
      Rails.logger.warn("Settings were not cached at boot: #{e.message}")
    end
  end
end
