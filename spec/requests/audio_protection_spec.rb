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

    travel_to(Track.audio_url_options[:expires_at] + 1.minute) do
      expect(ActiveStorage::Blob.find_signed(signed_id)).to be_nil
    end
  end

  it 'caches the audio url privately and refuses it after it expires' do
    url_options = Track.audio_url_options
    path = rails_storage_proxy_path(track.audio_file, url_options)
    get path

    expect(response).to have_http_status(:ok)
    expect(response.media_type).to eq('audio/mpeg')
    expect(response.headers['Content-Disposition']).to start_with('inline')
    expect(response.headers['Cache-Control']).to start_with('private')
    expect(response.headers['X-Robots-Tag']).to eq('noindex, nofollow')

    travel_to(url_options[:expires_at] + 1.minute) do
      get path
      expect(response).to have_http_status(:not_found)
    end
  end

  it 'answers a whole-file range request with a cacheable 200 response' do
    path = rails_storage_proxy_path(track.audio_file, Track.audio_url_options)
    get path, headers: { 'Range' => 'bytes=0-' }

    # A 206 response is not stored by browsers as a complete media resource;
    # `bytes=0-` covers the whole file, so it is served as a normal 200.
    expect(response).to have_http_status(:ok)
    expect(response.headers['Content-Range']).to be_nil
    expect(response.headers['Content-Length']).to eq('11')
    expect(response.headers['Accept-Ranges']).to eq('bytes')
    expect(response.body).to eq('audio bytes')
  end

  it 'keeps serving real partial ranges as 206' do
    path = rails_storage_proxy_path(track.audio_file, Track.audio_url_options)
    get path, headers: { 'Range' => 'bytes=0-3' }

    expect(response).to have_http_status(:partial_content)
    expect(response.headers['Content-Range']).to eq('bytes 0-3/11')
    expect(response.headers['Content-Length']).to eq('4')
    expect(response.body).to eq('audi')
  end

  it 'serves a range larger than the Active Storage streaming chunk limit' do
    # Active Storage answers a single range bigger than this with 416. A
    # one-hour track can exceed the default 100 MB limit when a browser seeks
    # with an open-ended `bytes=N-`, so the range must be handled here.
    allow(ActiveStorage).to receive(:streaming_chunk_max_size).and_return(4)

    path = rails_storage_proxy_path(track.audio_file, Track.audio_url_options)
    get path, headers: { 'Range' => 'bytes=0-9' }

    expect(response).to have_http_status(:partial_content)
    expect(response.headers['Content-Range']).to eq('bytes 0-9/11')
    expect(response.body).to eq('audio byte')
  end

  it 'serves an open-ended range from a non-zero offset' do
    path = rails_storage_proxy_path(track.audio_file, Track.audio_url_options)
    get path, headers: { 'Range' => 'bytes=6-' }

    expect(response).to have_http_status(:partial_content)
    expect(response.headers['Content-Range']).to eq('bytes 6-10/11')
    expect(response.body).to eq('bytes')
  end
end
