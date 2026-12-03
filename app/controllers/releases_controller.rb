class ReleasesController < ApplicationController
  before_action :set_release, only: %i[show download]

  def show
    @tracks = @release&.tracks&.published&.by_position
    set_shared_track
    @md_description = MarkdownRenderer.call(@release.description) if @release&.description.present?
    @release_plays_count = StatEvent.plays.human.where(release_id: @release.id).count
    # A link-only release must not be discovered through a search engine even
    # when someone shares the URL.
    response.headers['X-Robots-Tag'] = 'noindex, nofollow' if @release.unlisted?
  end

  def download
    return head :not_found unless @release&.publicly_accessible? && @release.allow_zip_download?
    # Speculative prefetches and HEAD probes must not build the ZIP at all —
    # that wastes CPU/IO and used to record a second download event per click.
    return head :ok if prefetch_request?

    blob = ReleaseZipCache.new(@release).blob
    StatTracker.record_download(release: @release, request: request)
    # Keep crawlers from indexing or following the ZIP itself.
    response.headers['X-Robots-Tag'] = 'noindex, nofollow'
    send_data blob.download,
              filename: blob.filename.to_s.delete_prefix("#{@release.zip_version}--"),
              type: 'application/zip',
              disposition: 'attachment'
  end

  private

  # Turbo 8 sends "X-Sec-Purpose: prefetch" on speculative GETs; browsers and
  # CDNs may use "Purpose"/"Sec-Purpose" instead. None of them is a real click,
  # so they must not build the ZIP or create a download stat_event.
  def prefetch_request?
    request.head? || %w[Purpose Sec-Purpose X-Sec-Purpose].any? do |header|
      request.headers[header].to_s.include?('prefetch')
    end
  end

  def set_release
    @release = find_short_codeable!(public_scope: Release.publicly_accessible, param: params[:id])
  end

  # A track link is the release page with ?track=<short code>. The track is
  # both rendered into the permanent player right away (so the page never
  # shows an unrelated session track) and marked for autoplay in the view.
  # Anything that is not a playable track of this release is ignored: a stale
  # or foreign link should still land on a working release page.
  def set_shared_track
    return if params[:track].blank?

    track = find_short_codeable!(public_scope: Track.playable, param: params[:track])
    return unless track.release_id == @release.id

    @shared_track = track
    @track = track
    update_session_track_id
  rescue ActiveRecord::RecordNotFound
    nil
  end
end
