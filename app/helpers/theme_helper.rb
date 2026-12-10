module ThemeHelper
  DEFAULT_BACKGROUND = 'korg.webp'.freeze
  # Painted before the wallpaper decodes, so translucent surfaces such as the
  # release panel start dark instead of flashing white over a blank page.
  DEFAULT_BACKGROUND_COLOR = '#1b1b1e'.freeze
  COLOR_PATTERN = /\A#(?:[0-9a-fA-F]{3}|[0-9a-fA-F]{4}|[0-9a-fA-F]{6}|[0-9a-fA-F]{8})\z/
  MAX_BORDER_RADIUS = 50

  THEME_COLOR_KEYS = %i[
    artist_title_color
    text_color
    main_menu_bg_color
    footer_bg_color
    player_bg_color
    accent_color
    a_color
    a_hover_color
  ].freeze

  # Inline theme overrides are part of the HTML page, so they need no separate
  # request and cannot go stale between saves.
  def theme_style_tag
    # Values are sanitized above (allow-listed colors, clamped radius, Rails-built
    # URL), so the generated CSS can be emitted without HTML escaping: quotes
    # inside url("...") must stay literal, otherwise the rule is invalid.
    tag.style(theme_css.html_safe, nonce: content_security_policy_nonce) # rubocop:disable Rails/OutputSafety -- values above are allow-listed; escaping would break url()
  end

  # The wallpaper is painted on <html>, which survives Turbo Drive visits, so
  # it does not have to be decoded again after each navigation. Starting the
  # request early keeps the translucent content panels from flashing against
  # the bare page background while the image loads.
  def theme_background_preload_tag
    tag.link(rel: 'preload', as: 'image', href: theme_background_url, fetchpriority: 'high')
  end

  private

  def theme_css
    variables = THEME_COLOR_KEYS.map do |key|
      "  --#{key.to_s.dasherize}: #{safe_color(Setting.public_send(key))};"
    end
    variables << "  --border-radius: #{theme_border_radius}px;"

    <<~CSS
      :root {
      #{variables.join("\n")}
      }

      html {
        background-color: #{DEFAULT_BACKGROUND_COLOR};
        background-image: url("#{theme_background_url}");
      }
    CSS
  end

  def safe_color(value)
    value.to_s[COLOR_PATTERN] || '#ffffff'
  end

  def theme_border_radius
    [[Setting.border_radius.to_i, 0].max, MAX_BORDER_RADIUS].min
  end

  def theme_background_url
    blob = ActiveStorage::Blob.find_signed(Setting.background_image.presence)

    blob ? url_for(blob) : asset_path(DEFAULT_BACKGROUND)
  rescue ActiveRecord::RecordNotFound, ActiveSupport::MessageVerifier::InvalidSignature
    asset_path(DEFAULT_BACKGROUND)
  end
end
