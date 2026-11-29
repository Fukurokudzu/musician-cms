module Admin
  class ReleasesController < ApplicationController
    include AdminAuthorization

    before_action :set_release, only: %i[show edit update destroy add_tracks bulk_update_tracks]

    def index
      respond_to do |format|
        format.turbo_stream { render turbo_stream: turbo_stream.update('admin_body', partial: 'system') }
        format.html { redirect_to admin_path }
      end
    end

    def show
      respond_to do |format|
        format.turbo_stream { render turbo_stream: turbo_stream.update('admin_body', partial: 'show') }
        # Full admin page (used for plain links, e.g. from the statistics tab)
        format.html
      end
    end

    def edit
      render turbo_stream: turbo_stream.update('admin_body', partial: 'edit')
    end

    def new_upload
      @artists = Artist.active.order(:title)
      @release = Release.new
      render turbo_stream: turbo_stream.update('admin_body', partial: 'new_upload')
    end

    def upload
      @artist = Artist.active.find_by(id: params[:artist_id]) || Artist.new(title: params[:artist_title])
      @artist.save! if @artist.new_record?

      @release = @artist.releases.new(
        title: params[:release_title].presence,
        genre: params[:genre],
        publisher: params[:publisher],
        release_date: params[:release_date].presence,
        status: params[:status].presence || :draft
      )
      @release.cover.attach(params[:cover]) if params[:cover].present?

      if @release.save
        added_tracks = @release.add_tracks!(params[:tracks])
        AuditLogger.log(action: 'release.uploaded', target: @release, request:,
                        metadata: { title: @release.title, artist: @artist&.title, tracks: Array(added_tracks).size })
        flash.now[:success] = t('admin.release.flash.uploaded')
        render turbo_stream: turbo_stream.update('admin_body', partial: 'system')
      else
        @artists = Artist.active.order(:title)
        AuditLogger.log(action: 'release.upload_failed', request:,
                        metadata: { title: params[:release_title], error: @release.errors.full_messages.join(', ') })
        flash.now[:error] = @release.errors.full_messages.join(', ')
        render turbo_stream: [
          turbo_stream.update('admin_body', partial: 'new_upload'),
          turbo_stream.update('flash', partial: 'layouts/flash')
        ]
      end
    rescue StandardError => e
      @artists = Artist.active.order(:title)
      AuditLogger.log(action: 'release.upload_failed', request:,
                      metadata: { title: params[:release_title], error: e.message })
      flash.now[:error] = e.message
      render turbo_stream: [
        turbo_stream.update('admin_body', partial: 'new_upload'),
        turbo_stream.update('flash', partial: 'layouts/flash')
      ]
    end

    def add_tracks
      tracks = @release.add_tracks!(params[:tracks], after_pos: @release.tracks.maximum(:pos).to_i)

      if tracks.empty?
        flash.now[:error] = t('admin.release.flash.no_track_file')
      else
        AuditLogger.log(action: 'track.added', target: @release, request:,
                        metadata: { release: @release.title, count: tracks.size })
        flash.now[:success] = t('admin.release.flash.tracks_added', count: tracks.size)
      end

      render_release_show
    rescue StandardError => e
      AuditLogger.log(action: 'track.add_failed', target: @release, request:,
                      metadata: { release: @release&.title, error: e.message })
      flash.now[:error] = e.message
      render_release_show
    end

    def bulk_update_tracks
      ids = Array(params[:track_ids]).map(&:to_s)
      tracks = @release.tracks.where(id: ids)
      attrs = bulk_track_attributes
      if attrs.present?
        tracks.find_each { |track| track.update!(attrs) }
        AuditLogger.log(action: 'track.bulk_updated', target: @release, request:,
                        metadata: { release: @release.title, count: tracks.count, changes: attrs.keys })
        flash.now[:success] = t('admin.release.flash.tracks_published', default: 'Tracks updated')
      else
        flash.now[:error] = t('admin.release.flash.bulk_no_action', default: 'Choose an action')
      end
      render turbo_stream: [
        turbo_stream.update('admin_body', partial: 'edit'),
        turbo_stream.update('flash', partial: 'layouts/flash')
      ]
    rescue StandardError => e
      flash.now[:error] = e.message
      render turbo_stream: [
        turbo_stream.update('admin_body', partial: 'edit'),
        turbo_stream.update('flash', partial: 'layouts/flash')
      ]
    end

    def bulk_update
      ids = Array(params[:release_ids]).map(&:to_s)
      releases = Release.where(id: ids.select { |id| id.match?(/\A\d+\z/) })
      releases = releases.or(Release.where(external_id: ids)) if ids.any? { |id| !id.match?(/\A\d+\z/) }
      attrs = bulk_release_attributes
      if attrs.present?
        releases.find_each { |release| release.update!(attrs) }
        AuditLogger.log(action: 'release.bulk_updated', request:,
                        metadata: { count: releases.count, changes: attrs.keys })
        flash.now[:success] = t('admin.release.flash.releases_updated', default: 'Releases updated')
      else
        flash.now[:error] = t('admin.release.flash.bulk_no_action', default: 'Choose an action')
      end
      render turbo_stream: [
        turbo_stream.update('admin_body', partial: 'system'),
        turbo_stream.update('flash', partial: 'layouts/flash')
      ]
    rescue StandardError => e
      flash.now[:error] = e.message
      render turbo_stream: [
        turbo_stream.update('admin_body', partial: 'system'),
        turbo_stream.update('flash', partial: 'layouts/flash')
      ]
    end

    def update
      attrs = release_params

      if invalid_track_order?(attrs[:tracks_attributes])
        AuditLogger.log(action: 'release.update_failed', target: @release, request:,
                        metadata: { release: @release&.title, error: 'duplicate track positions' })
        flash.now[:error] = t('admin.release.flash.invalid_track_order')
        render turbo_stream: [
          turbo_stream.update('admin_body', partial: 'edit'),
          turbo_stream.update('flash', partial: 'layouts/flash')
        ], status: :unprocessable_entity
        return
      end

      if @release.update(attrs)
        AuditLogger.log(action: 'release.updated', target: @release, request:,
                        metadata: { release: @release.title, changes: attrs.keys,
                                    bulk_apply: params[:bulk_apply].present? })
        if params[:bulk_apply].present?
          bulk_attrs = bulk_track_attributes
          bulk_attrs = { status: params[:bulk_status] } if bulk_attrs.blank? && params[:bulk_status].present?
          if bulk_attrs.present?
            @release.tracks.where(id: Array(params[:track_ids])).find_each { |track| track.update!(bulk_attrs) }
          end
          flash.now[:success] = t('admin.release.flash.updated')
          render turbo_stream: [
            turbo_stream.update('admin_body', partial: 'edit'),
            turbo_stream.update('flash', partial: 'layouts/flash')
          ]
        else
          flash.now[:success] = t('admin.release.flash.updated')
          render_release_show
        end
      else
        AuditLogger.log(action: 'release.update_failed', target: @release, request:,
                        metadata: { release: @release&.title, error: @release.errors.full_messages.join(', ') })
        flash.now[:error] = @release.errors.full_messages.join(', ')
        render turbo_stream: turbo_stream.update('flash', partial: 'layouts/flash'), status: :unprocessable_entity
      end
    end

    def destroy
      if @release.destroy
        AuditLogger.log(action: 'release.deleted', target: @release, request:,
                        metadata: { title: @release.title })
        flash.now[:success] = t('admin.release.flash.deleted')
        render turbo_stream: turbo_stream.update('admin_body', partial: 'system')
      else
        flash.now[:error] = t('admin.release.flash.delete_failed')
        render turbo_stream: turbo_stream.update('flash', partial: 'layouts/flash')
      end
    end

    private

    def bulk_track_attributes
      attrs = {}
      # Only look at the keys we actually use, otherwise permit() logs every
      # other request parameter (_method, release, id, ...) as unpermitted.
      top = params.slice(:title, :pos, :status).permit(:title, :pos, :status)
      attrs.merge!(top.to_h)
      attrs.merge!(params.require(:track).permit(:title, :pos, :status).to_h) if params[:track].present?
      attrs.delete_if { |_, value| value.nil? || (value.is_a?(String) && value.blank?) }
      attrs.transform_values do |value|
        if value == 'true'
          true
        else
          (value == 'false' ? false : value)
        end
      end
    end

    # Duplicate positions make the visible order ambiguous. Track has no
    # pos-uniqueness validation (positions are optional and may be nil), and
    # the edit form only renumbers rows on drag, so a request can still arrive
    # with duplicates (older data, JS disabled, bulk edit). Reject it and let
    # the standard error toast explain what needs fixing.
    def invalid_track_order?(attributes)
      return false if attributes.blank?

      positions = []
      attributes.each_value do |track_attrs|
        next if track_attrs.blank? || ActiveModel::Type::Boolean.new.cast(track_attrs[:_destroy])

        raw = track_attrs[:pos]
        next if raw.blank? # nil is valid: Track.by_position lists it last

        position = Integer(raw, exception: false)
        return true if position.nil?

        positions << position
      end

      positions.uniq.length != positions.length
    end

    def bulk_release_attributes
      attrs = {}
      top = params.permit(:title, :genre, :publisher, :release_date, :status, :allow_zip_download, :description)
      attrs.merge!(top.to_h)
      if params[:release].present? && params[:release].is_a?(ActionController::Parameters)
        attrs.merge!(params.require(:release).permit(:title, :genre, :publisher, :release_date, :status,
                                                     :allow_zip_download, :description).to_h)
      end
      attrs.delete_if { |_, value| value.nil? || (value.is_a?(String) && value.blank?) }
      attrs.transform_values do |value|
        if value == 'true'
          true
        else
          (value == 'false' ? false : value)
        end
      end
    end

    def set_release
      @release = find_short_codeable!(public_scope: Release, param: params[:id])
    end

    def render_release_show
      render turbo_stream: [
        turbo_stream.update('admin_body', partial: 'show'),
        turbo_stream.update('flash', partial: 'layouts/flash')
      ]
    end

    def release_params
      params.require(:release).permit(:title, :genre, :publisher, :release_date, :status, :allow_zip_download,
                                      :description, :cover, tracks_attributes: %i[id title pos status _destroy])
    end
  end
end
