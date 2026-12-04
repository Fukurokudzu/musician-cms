require 'rails_helper'

RSpec.describe 'Release social meta tags', type: :request do
  let(:artist) { create(:artist, title: 'Fukurokudzu') }
  let(:release) { create(:release, :published, artist:, title: 'Night Drive') }

  def attach_cover(release)
    release.cover.attach(
      io: File.open(Rails.root.join('app/assets/images/korg.webp')),
      filename: 'cover.webp',
      content_type: 'image/webp'
    )
  end

  def create_track(release, title, pos)
    track = create(:track, release:, title:, pos:, status: :published)
    track.audio_file.attach(io: StringIO.new("audio of #{title}"), filename: "#{title}.mp3")
    track
  end

  it 'renders Open Graph and Twitter tags with an absolute cover URL' do
    attach_cover(release)

    get release_path(release)

    expect(response.body).to include('<title>Night Drive — Musician CMS</title>')
    expect(response.body).to include('<meta property="og:type" content="music.album">')
    expect(response.body).to include('<meta property="og:title" content="Night Drive">')
    expect(response.body).to include('<meta property="og:description" content="Fukurokudzu — Night Drive">')
    expect(response.body).to include(%(<meta property="og:url" content="#{release_url(release)}">))
    expect(response.body).to include('<meta name="twitter:card" content="summary_large_image">')
    expect(response.body).to match(
      %r{<meta property="og:image" content="http://www\.example\.com/rails/active_storage/representations/(?:proxy|redirect)/[^"]+">}
    )
  end

  it 'previews the shared track while keeping the release title' do
    attach_cover(release)
    track = create_track(release, 'Midnight', 1)

    get release_path(release, track: track.external_id)

    track_url = release_url(release, track: track.external_id)

    expect(response.body).to include('<meta property="og:title" content="Midnight — Night Drive">')
    expect(response.body).to include(%(<meta property="og:url" content="#{track_url}">))
  end

  it 'falls back to the default cover when the release has no artwork' do
    get release_path(release)

    expect(response.body).to match(%r{<meta property="og:image" content="http://www\.example\.com/assets/default_cover[^"]*">})
  end

  it 'uses the release description as plain text' do
    release.update!(description: "A <strong>long</strong> night &amp; more.\n\nWith <em>no</em> markup.")

    get release_path(release)

    expect(response.body).to include(
      '<meta property="og:description" content="Fukurokudzu — Night Drive. A long night &amp; more. With no markup.">'
    )
  end
end
