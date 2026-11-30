# Replaces Active Storage's default "public, immutable" caching for audio
# blobs with a private, bounded one.
#
# Audio URLs carry a signed id that expires (see Track.audio_url_options), so a
# shared cache must not keep serving a track after its link was copied or has
# expired. Covers and other blobs keep the original long public cache.
class AudioCacheControl
  def initialize(app)
    @app = app
  end

  def call(env)
    status, headers, body = @app.call(env)
    if audio_blob_request?(env, headers)
      headers['Cache-Control'] = "private, max-age=#{Track::AUDIO_URL_EXPIRES_IN.to_i}"
      headers['X-Robots-Tag'] = 'noindex, nofollow'
    end
    [status, headers, body]
  end

  private

  def audio_blob_request?(env, headers)
    env['PATH_INFO'].start_with?("#{ActiveStorage.routes_prefix}/blobs/") &&
      headers['Content-Type'].to_s.start_with?('audio/')
  end
end
