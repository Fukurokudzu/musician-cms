module ReleasesHelper
  COVER_VARIANT_SIZE = [400, 400].freeze
  NAMED_VARIANTS = {
    [200, 200] => :thumb,
    [400, 400] => :card,
    [500, 500] => :medium,
    [1000, 1000] => :detail
  }.freeze

  # Serves a downscaled variant of the cover to avoid shipping
  # full-sized originals to the page.
  def cover_image_tag(cover, size: COVER_VARIANT_SIZE, fetchpriority: nil, srcset_sizes: nil, sizes: nil, **options)
    image_options = {
      loading: options.delete(:loading) || 'lazy',
      decoding: options.delete(:decoding) || 'async',
      width: options.delete(:width) || size[0],
      height: options.delete(:height) || size[1]
    }
    image_options[:fetchpriority] = fetchpriority if fetchpriority.present?
    image_options[:sizes] = sizes if sizes.present?
    image_options[:srcset] = build_srcset(cover, srcset_sizes) if srcset_sizes.present?
    image_options.merge!(options)

    image_tag variant_for(cover, size), **image_options
  rescue StandardError => e
    Rails.logger.warn "Cover variant failed, serving original: #{e.class}: #{e.message}"
    fallback_options = {
      loading: options[:loading] || 'lazy',
      decoding: options[:decoding] || 'async'
    }.merge(options)
    image_tag cover, **fallback_options
  end

  # Absolute URL of the image messengers should show in a link preview.
  # Telegram/WhatsApp fetch it without cookies, so it must be the public
  # ActiveStorage proxy route and not a signed, expiring URL.
  def release_social_image_url(release)
    if release.cover.attached?
      rails_representation_url(release.cover.variant(:social))
    else
      image_url('default_cover.png')
    end
  rescue StandardError => e
    Rails.logger.warn "Social cover unavailable: #{e.class}: #{e.message}"
    original_cover_url(release)
  end

  # A shared track link (?track=...) previews that track, while a plain release
  # link previews the release itself. The release title is always present.
  def release_social_title(release, track: nil)
    track ? "#{track.title} — #{release.title}" : release.title
  end

  def release_social_description(release, track: nil, html_description: nil)
    parts = ["#{release.artist.title} — #{track ? track.title : release.title}"]
    parts << social_plain_text(html_description) if html_description.present?
    parts.join('. ').truncate(200)
  end

  # The public play counter is optional and can be limited to popular releases.
  def release_plays_visible?(plays_count)
    case Setting.release_plays_visibility
    when 'visible' then true
    when 'visible_if_gt_1000' then plays_count.to_i > 1000
    else false
    end
  end

  private

  # Turns rendered Markdown into one line of readable text for the preview
  # card: block boundaries become spaces and HTML entities are decoded (ERB
  # escapes the result again when it writes the attribute).
  def social_plain_text(html)
    text = html.to_s.gsub(%r{</(?:p|div|li|h[1-6])>|<br\s*/?>}i, ' ')
    CGI.unescapeHTML(strip_tags(text)).squish
  end

  def original_cover_url(release)
    rails_blob_url(release.cover) if release.cover.attached?
  rescue StandardError
    nil
  end

  def variant_for(cover, size)
    named_variant = NAMED_VARIANTS[size]
    return cover.variant(named_variant) if named_variant

    cover.variant(resize_to_limit: size, format: :webp, saver: { quality: 90, strip: true })
  end

  def build_srcset(cover, sizes)
    sizes.map { |width| "#{url_for(variant_for(cover, [width, width]))} #{width}w" }.join(', ')
  end
end
