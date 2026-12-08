class Track < ApplicationRecord
  include ShortCodeable

  # Public audio URLs embed a signed blob id. Keep it short-lived so a copied
  # link stops working, but comfortably longer than any track: the player bakes
  # the URL into <audio src> on page load and may need it hours later.
  AUDIO_URL_EXPIRES_IN = 12.hours

  # The signed id is also the browser cache key. Rebuild it only when the
  # 12-hour window changes; otherwise every hour would produce a new URL and
  # force the browser to download a track it already has cached.
  AUDIO_URL_WINDOW = 12.hours

  belongs_to :release, touch: true
  has_many :artists, through: :release
  has_one_attached :audio_file
  attribute :status, :string
  enum :status, { draft: 'draft', published: 'published', archived: 'archived' }

  validates :title, presence: true

  # Runs before validation so a track created without a title still gets a
  # generated one instead of failing validation (see Release#set_default_title).
  before_validation :set_default_title, on: :create

  # A playable track belongs to a publicly accessible (published or unlisted)
  # release and actually has audio: the player builds a URL for the attachment
  # on every page, so a track that lost its file must never be handed out (the
  # library scan can leave one behind when attaching fails).
  scope :published, -> { where(status: 'published') }
  scope :playable, lambda {
    joins(:release).merge(Release.publicly_accessible).where(status: 'published').joins(:audio_file_attachment)
  }
  # Only fully published releases may feed the public "random track" and other
  # listings; an unlisted release must never be discovered by chance.
  scope :listed, -> { playable.merge(Release.published) }

  # All screens list tracks in the same order: by position, tracks without a
  # position come last, ties are broken by creation order. `pos IS NULL` keeps
  # the nulls last for any position value (a COALESCE sentinel could be
  # outgrown by a large pos).
  scope :by_position, -> { order(Arel.sql('pos IS NULL ASC'), :pos, :id) }

  # Options for a public audio URL. The signed id — and with it the browser
  # cache key — is stable inside a 12-hour window. The URL itself still expires
  # at the end of the following window, so a copied link stops working within a
  # day while a listener reloading the page during the window gets the track
  # straight from the browser cache.
  def self.audio_url_options
    now = Time.current
    window_hours = AUDIO_URL_WINDOW.in_hours.to_i
    window_start = now.change(hour: now.hour - (now.hour % window_hours), min: 0, sec: 0)

    { expires_at: window_start + AUDIO_URL_WINDOW + AUDIO_URL_EXPIRES_IN }
  end

  def duration_formatted
    update_duration! unless duration
    return '--:--' unless duration

    minutes = (duration / 60).floor
    seconds = duration % 60
    format('%<minutes>d:%<seconds>02d', minutes: minutes, seconds: seconds)
  end

  def update_duration!
    return unless audio_file.attached?

    # Attached#open works with every Active Storage service (path_for is
    # DiskService-only), and cleans up the temporary file for remote ones.
    audio_file.open do |file|
      self.duration = WahWah.open(file).duration.round
    end
    save
  rescue StandardError => e
    # Lazy duration is only a display cache: a missing blob or corrupt audio
    # must not take down the public release page that calls duration_formatted.
    Rails.logger.warn("[Track##{id}] could not read duration from audio_file: #{e.class}: #{e.message}")
    nil
  end

  def set_default_title
    self.title = "Untitled #{FakerTitle.new.title}" if title.blank?
  end

  # Title for a track stored as "<artist> - <title>.mp3": the redundant
  # leading "<artist> - " part is dropped ("Fukurokudzu - My Bird.mp3"
  # becomes "My Bird"). Anything else is returned untouched.
  def self.title_from_filename(filename, artist: nil)
    base = File.basename(filename.to_s, File.extname(filename.to_s))
    without_artist_prefix(base, artist)
  end

  # Drops a leading "<artist> - " part of +title+ (dash variants and casing
  # are tolerated). The title is returned unchanged when nothing matches or
  # when stripping would leave it empty.
  def self.without_artist_prefix(title, artist)
    return title if title.blank? || artist.blank?

    stripped = title.sub(/\A#{Regexp.escape(artist.to_s.strip)}\s*[-–—]\s*/i, '').squish
    stripped.presence || title
  end

  # True when the title was changed by hand (it no longer matches the last
  # automatically assigned one) and library rescans must leave it alone.
  def manually_edited_title?
    title.present? && title != auto_title
  end
end
