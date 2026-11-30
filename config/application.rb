require_relative 'boot'

require 'rails/all'

# Require the gems listed in Gemfile, including any gems
# you've limited to :test, :development, or :production.
Bundler.require(*Rails.groups)

require_relative '../lib/audio_cache_control'

module MusicianCms
  class Application < Rails::Application
    # Initialize configuration defaults for originally generated Rails version.
    config.load_defaults 8.1

    # Configuration for the application, engines, and railties goes here.
    #
    # These settings can be overridden in specific environments using the files
    # in config/environments, which are processed later.
    #
    # config.time_zone = "Central Time (US & Canada)"
    # config.eager_load_paths << Rails.root.join("extras")
    config.time_zone = 'Belgrade'
    config.i18n.default_locale = :en
    config.i18n.available_locales = %i[en ru es fr de]
    config.active_job.queue_adapter = :sidekiq
    config.active_storage.variant_processor = :vips

    # Audio blobs must not inherit Active Storage's public, forever cache: see
    # AudioCacheControl.
    config.middleware.use AudioCacheControl

    config.generators do |g|
      g.test_framework(
        :rspec,
        view_specs: false,
        helper_specs: false,
        routing_specs: false
      )
    end

    # Serve error pages through the app (so they get the site layout and a
    # link back to the main page) instead of the static public/*.html files.
    config.exceptions_app = routes
  end
end
