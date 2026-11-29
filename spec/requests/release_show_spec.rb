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
