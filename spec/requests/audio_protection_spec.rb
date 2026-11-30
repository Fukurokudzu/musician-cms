require 'rails_helper'

RSpec.describe 'Audio download protection', type: :request do
  include ActiveSupport::Testing::TimeHelpers

  let(:artist) { create(:artist, title: 'Artist') }
  let(:release) { create(:release, :published, artist:, title: 'Album') }
  let!(:track) { create(:track, release:, title: 'Song', pos: 1, status: :published) }

  before do
    track.audio_file.attach(io: StringIO.new('audio bytes'), filename: 'song.mp3')
  end

  it 'does not expose the release tracklist audio urls on the page' do
    get release_path(release)

    expect(response.body).not_to include('data-src')
  end

  it 'serves an expiring audio url from the player' do
    get "/player/#{track.external_id}", as: :json

    data_src = response.parsed_body.dig('track', 'data_src')
    signed_id = data_src[%r{/blobs/(?:proxy|redirect)/([^/]+)}, 1]
    expect(signed_id).to be_present

    travel_to(Track::AUDIO_URL_EXPIRES_IN.from_now + 1.minute) do
      expect(ActiveStorage::Blob.find_signed(signed_id)).to be_nil
    end
  end

  it 'caches the audio url privately and refuses it after it expires' do
    path = rails_storage_proxy_path(track.audio_file, Track.audio_url_options)
    get path

    expect(response).to have_http_status(:ok)
    expect(response.media_type).to eq('audio/mpeg')
    expect(response.headers['Cache-Control']).to start_with('private')
    expect(response.headers['X-Robots-Tag']).to eq('noindex, nofollow')

    travel_to(Track::AUDIO_URL_EXPIRES_IN.from_now + 1.minute) do
      get path
      expect(response).to have_http_status(:not_found)
    end
  end
end
