require_relative 'boot'

require 'rails/all'

# Require the gems listed in Gemfile, including any gems
# you've limited to :test, :development, or :production.
Bundler.require(*Rails.groups)

require_relative '../lib/audio_cache_control'
require_relative '../lib/active_storage_audio_serving'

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

    # Active Storage only serves images/PDF inline by default and forces every
    # other type to `Content-Disposition: attachment`. Browsers then treat an
    # <audio> source as a download instead of a streaming media resource. These
    # are the formats the library accepts, so they are safe to display inline.
    config.active_storage.content_types_allowed_inline = (
      Array(config.active_storage.content_types_allowed_inline) +
      %w[
        audio/aac audio/flac audio/mp4 audio/mpeg audio/ogg
        audio/wav audio/webm audio/x-flac audio/x-m4a audio/x-wav
      ]
    )

    # Audio blobs must not inherit Active Storage's public, forever cache: see
    # AudioCacheControl.
    config.middleware.use AudioCacheControl

    # Serve whole-file audio requests as a regular 200 response instead of the
    # 206 that browsers refuse to reuse from their HTTP cache. See
    # ActiveStorageAudioServing.
    config.to_prepare do
      ActiveStorage::Streaming.prepend(ActiveStorageAudioServing) unless
        ActiveStorage::Streaming < ActiveStorageAudioServing
    end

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
