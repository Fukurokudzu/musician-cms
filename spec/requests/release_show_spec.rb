require 'rails_helper'

RSpec.describe 'Public release page play count', type: :request do
  let(:artist) { create(:artist) }
  let(:release) { create(:release, :published, artist:) }

  def create_plays(count, bot: false)
    create_list(:stat_event, count, :play, release:, artist:, is_bot: bot)
  end

  it 'counts only human plays when the counter is visible' do
    Setting.release_plays_visibility = 'visible'
    create_plays(2)
    create_plays(3, bot: true)

    get release_path(release)

    expect(response.body).to include('plays: 2')
  end

  it 'hides the counter when the setting is hidden' do
    Setting.release_plays_visibility = 'hidden'
    create_plays(1)

    get release_path(release)

    expect(response.body).not_to include('plays:')
  end

  it 'shows the counter only above 1000 plays in the popularity mode' do
    Setting.release_plays_visibility = 'visible_if_gt_1000'
    create_plays(1000)

    get release_path(release)
    expect(response.body).not_to include('plays:')

    create_plays(1)
    get release_path(release)
    expect(response.body).to include('plays: 1001')
  end
end

RSpec.describe 'Release track links', type: :request do
  let(:artist) { create(:artist) }
  let(:release) { create(:release, :published, artist:) }

  def create_track(release, title, pos)
    track = create(:track, release:, title:, pos:, status: :published)
    track.audio_file.attach(io: StringIO.new("audio of #{title}"), filename: "#{title}.mp3")
    track
  end

  it 'renders a share control with an absolute link to the track' do
    track = create_track(release, 'Shareable', 1)

    get release_path(release)

    expect(response.body).to include('class="track-share"')
    expect(response.body).to include(%(data-clipboard-text="#{release_url(release, track: track.external_id)}"))
  end

  it 'marks the linked track for playback in the player' do
    create_track(release, 'First', 1)
    shared = create_track(release, 'Second', 2)

    get release_path(release, track: shared.external_id)

    expect(response.body).to include(%(data-autoplay-track-id="#{shared.external_id}"))
    # The marker carries everything the persistent player needs to switch
    # tracks synchronously after a Turbo navigation, without a JSON round trip.
    expect(response.body).to include(%(data-autoplay-id="#{shared.id}"))
    expect(response.body).to include(%(data-autoplay-title="#{shared.title}"))
    expect(response.body).to include(%(data-autoplay-release-url="#{release_url(release)}"))
    # The player itself already shows the shared track, so the page never
    # flashes an unrelated session track before the JSON arrives.
    expect(response.body).to include(%(id="track-title">#{shared.title.downcase}</span>))
    # Playback is started by the player controller from the marker, never by a
    # native autoplay attribute: a cached or Turbo-restored copy of the page
    # must not be able to start a second, overlapping playback.
    expect(response.body).not_to match(/<audio[^>]*\bautoplay\b/)
  end

  it 'does not autoplay a regular release visit' do
    create_track(release, 'First', 1)

    get release_path(release)

    expect(response.body).not_to match(/<audio[^>]*\bautoplay\b/)
  end

  it 'moves the player session to the shared track' do
    first = create_track(release, 'First', 1)
    shared = create_track(release, 'Second', 2)

    get release_path(release, track: shared.external_id)
    get '/player/next_track', as: :json

    # "next" from the last track wraps around to the first track of the release.
    expect(response.parsed_body.dig('track', 'id')).to eq(first.id)
  end

  it 'marks a shared track of an unlisted release for playback too' do
    unlisted = create(:release, :unlisted, artist:)
    shared = create_track(unlisted, 'Preview', 1)

    get release_path(unlisted, track: shared.external_id)

    expect(response).to have_http_status(:ok)
    expect(response.body).to include(%(data-autoplay-track-id="#{shared.external_id}"))
    expect(response.body).to include(%(data-clipboard-text="#{release_url(unlisted, track: shared.external_id)}"))
  end

  it 'ignores a track that belongs to another release' do
    foreign = create_track(create(:release, :published, artist:), 'Foreign', 1)

    get release_path(release, track: foreign.external_id)

    expect(response).to have_http_status(:ok)
    expect(response.body).not_to include('data-autoplay-track-id')
  end

  it 'ignores a track that is not playable' do
    draft = create(:track, release:, title: 'Draft', pos: 1, status: :draft)
    draft.audio_file.attach(io: StringIO.new('audio'), filename: 'draft.mp3')

    get release_path(release, track: draft.external_id)

    expect(response).to have_http_status(:ok)
    expect(response.body).not_to include('data-autoplay-track-id')
  end
end
