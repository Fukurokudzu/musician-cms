class Release < ApplicationRecord
  include ShortCodeable

  belongs_to :artist
  has_many :tracks, dependent: :destroy
  # Named variants are preprocessed via Sidekiq (ActiveStorage::TransformJob)
  # on attach; WebP keeps covers small and strips EXIF metadata.
  # :medium is the 1x source (and the smallest file for mobile), :detail is the 2x/retina one.
  WEBP_SAVER = { quality: 90, strip: true }.freeze

  has_one_attached :zip_archive

  # Everything that changes the contents or file names inside the ZIP. The
  # version is embedded in the archive's blob filename, so attaching it does
  # not invalidate itself (ActiveStorage touches the record on attach).
  def zip_version
    parts = [
      id,
      title,
      artist&.title,
      tracks.published.includes(audio_file_attachment: :blob).order(:id).map do |track|
        [track.id, track.title, track.pos, track.audio_file.blob&.id]
      end,
      cover.blob&.id
    ]
    Digest::SHA256.hexdigest(parts.inspect).first(16)
  end

  def zip_archive_fresh?
    return false unless zip_archive.attached?

    zip_archive.blob.filename.to_s.start_with?("#{zip_version}--")
  end

  has_one_attached :cover do |attachable|
    attachable.variant :card, resize_to_limit: [400, 400], format: :webp, saver: WEBP_SAVER, preprocessed: true
    attachable.variant :thumb, resize_to_limit: [200, 200], format: :webp, saver: WEBP_SAVER, preprocessed: true
    attachable.variant :medium, resize_to_limit: [500, 500], format: :webp, saver: WEBP_SAVER, preprocessed: true
    attachable.variant :detail, resize_to_limit: [1000, 1000], format: :webp, saver: WEBP_SAVER, preprocessed: true
    # Messengers (Telegram, WhatsApp, Slack) are conservative about link
    # preview images: JPEG is the safest format, and the preview must stay
    # well below their size limits. Kept square so album art is not cropped.
    attachable.variant :social, resize_to_limit: [1200, 1200], format: :jpeg,
                                saver: { quality: 88, strip: true }, preprocessed: true
  end
  attribute :status, :string
  # published   — listed on the public site and reachable by link;
  # unlisted    — reachable by link only, hidden from every public listing;
  # draft       — admin only; archived — hidden and not reachable.
  enum :status, { draft: 'draft', published: 'published', unlisted: 'unlisted', archived: 'archived' }

  # Everything a visitor may open by URL, whether or not it is advertised.
  scope :publicly_accessible, -> { where(status: %w[published unlisted]) }

  def publicly_accessible?
    published? || unlisted?
  end

  validates :title, presence: true, uniqueness: { scope: :artist_id }

  accepts_nested_attributes_for :tracks, allow_destroy: true

  # Runs before validation so a release created without a title still gets a
  # generated one instead of failing validation (the callback used to be a
  # before_create, i.e. after validation, and therefore never had a chance).
  before_validation :set_default_title, on: :create

  def duration
    tracks.sum(:duration)
  end

  def duration_humanized(published: false)
    track_list = published ? tracks.published : tracks
    format_duration(track_list.sum(:duration))
  end

  def format_duration(duration)
    hours = (duration / 3600).floor
    minutes = ((duration % 3600) / 60).floor
    seconds = duration % 60

    if hours.positive?
      format('%<hours>d:%<minutes>02d:%<seconds>02d', hours: hours, minutes: minutes, seconds: seconds)
    else
      format('%<minutes>d:%<seconds>02d', minutes: minutes, seconds: seconds)
    end
  end
  private :format_duration

  # Builds a track for every uploaded audio file. The title comes from
  # the file name ("<artist> - Song.mp3" becomes "Song") and positions continue
  # after +after_pos+. Tracks inherit the release's status so a release
  # published right away doesn't end up silent (a published release only
  # shows published tracks publicly). Unlisted releases have no matching
  # track status: their tracks are published, because the release itself is
  # what stays hidden from listings. Returns the created tracks,
  # empty when nothing usable was uploaded.
  def add_tracks!(files, after_pos: 0)
    # A failed upload must not leave half the files imported: both callers
    # report the failure to the user, who would otherwise retry and duplicate
    # the tracks that were already created.
    track_status = unlisted? ? 'published' : status
    transaction do
      Array(files).select { |file| file.respond_to?(:original_filename) }.each_with_index.map do |file, index|
        title = Track.title_from_filename(file.original_filename, artist: artist.title)
        tracks.create!(title:, auto_title: title, pos: after_pos + index + 1, status: track_status) do |track|
          track.audio_file.attach(file)
        end
      end
    end
  end

  def artists
    tracks.includes(:artists).flat_map(&:artists).uniq
  end

  def set_default_title
    self.title = "Untitled #{FakerTitle.new.title}" if title.blank?
  end
end
