require 'rails_helper'

RSpec.describe StatsReport do
  describe '#release_page' do
    let(:artist) { create(:artist) }
    let!(:older) { create(:release, artist:, title: 'Older release', created_at: 3.days.ago) }
    let!(:newer) { create(:release, artist:, title: 'Newer release', created_at: 1.day.ago) }

    before do
      create_list(:stat_event, 2, :download, release: older, artist:, created_at: 1.day.ago)
      create_list(:stat_event, 2, :download, release: newer, artist:, created_at: 1.day.ago)
    end

    it 'keeps newest first for equal download totals, like the admin releases list' do
      report = described_class.new(dsort: 'total', ddir: 'desc')

      expect(report.release_page.map(&:id)).to eq([newer.id, older.id])
    end

    it 'still orders unequal download totals by value' do
      create_list(:stat_event, 4, :download, release: older, artist:, created_at: 1.day.ago)
      report = described_class.new(dsort: 'total', ddir: 'desc')

      expect(report.release_page.map(&:id)).to eq([older.id, newer.id])
    end
  end

  describe '#top_releases' do
    let(:artist) { create(:artist) }
    let!(:busy) { create(:release, artist:, title: 'Busy') }
    let!(:quiet) { create(:release, artist:, title: 'Quiet') }

    before do
      create(:stat_event, :play, release: busy, artist:, release_title: busy.title, created_at: 1.day.ago)
      create_list(:stat_event, 2, :play, release: quiet, artist:, release_title: quiet.title, created_at: 1.day.ago)
    end

    it 'respects the limit on every call of the same report' do
      report = described_class.new(range: 'all')

      expect(report.top_releases(limit: 1).map { |row| row[:label] }).to eq(['Quiet'])
      expect(report.top_releases(limit: 2).map { |row| row[:label] }).to eq(%w[Quiet Busy])
    end
  end

  describe '#geo_rows' do
    let(:artist) { create(:artist) }
    let(:release) { create(:release, artist:) }

    it 'counts unique visitors from downloads, not only plays' do
      attrs = { release:, artist:, country_code: 'RS', country_name: 'Serbia' }

      3.times do
        create(:stat_event, :download, **attrs, ip_hash: 'same-visitor', created_at: 1.day.ago)
      end
      create(:stat_event, :download, **attrs, ip_hash: 'another-visitor', created_at: 1.day.ago)

      row = described_class.new(range: 'all').geo_rows(limit: nil).find { |r| r.country_code == 'RS' }

      expect(row.downloads).to eq(4)
      expect(row.unique_listeners).to eq(2)
    end

    it 'includes events without country code as a separate unattributed row' do
      attrs = { release:, artist:, created_at: 1.day.ago }
      create(:stat_event, :download, **attrs, country_code: 'RS', country_name: 'Serbia')
      create(:stat_event, :download, **attrs, country_code: nil, country_name: nil, ip_hash: 'u1')
      create(:stat_event, :play, **attrs, country_code: nil, country_name: nil, ip_hash: 'u1')
      create(:stat_event, :play, **attrs, country_code: nil, country_name: nil, ip_hash: 'u2')

      report = described_class.new(range: 'all')
      rows = report.geo_rows(limit: nil)
      unknown = rows.find { |row| row.country_code.nil? }

      expect(unknown).to have_attributes(downloads: 1, plays: 2, unique_listeners: 2)
      expect(rows.map(&:country_code)).to include('RS', nil)
    end

    it 'keeps the unattributed row separate from the known-country limit' do
      attrs = { release:, artist:, created_at: 1.day.ago }
      create_list(:stat_event, 2, :download, **attrs, country_code: 'RS', country_name: 'Serbia')
      create(:stat_event, :download, **attrs, country_code: 'US', country_name: 'United States')
      create(:stat_event, :download, **attrs, country_code: nil, country_name: nil)

      rows = described_class.new(range: 'all').geo_rows(limit: 1)

      expect(rows.map(&:country_code)).to contain_exactly('RS', nil)
    end
  end

  describe '#summary' do
    let(:artist) { create(:artist) }
    let(:release) { create(:release, artist:) }

    it 'counts countries with downloads even when there are no plays from them' do
      attrs = { release:, artist:, created_at: 1.day.ago }
      create(:stat_event, :download, **attrs, country_code: 'RS', country_name: 'Serbia')
      create(:stat_event, :play, **attrs, country_code: 'US', country_name: 'United States')

      expect(described_class.new(range: 'all').summary[:countries_count]).to eq(2)
    end

    it 'separates human and bot downloads in full scope' do
      create(:stat_event, :download, release:, artist:, created_at: 1.day.ago)
      create(:stat_event, :download, :bot, release:, artist:, created_at: 1.day.ago)
      create(:stat_event, :download, :bot, release:, artist:, created_at: 1.day.ago)

      summary = described_class.new(range: 'all').summary

      expect(summary[:downloads_period]).to eq(3)
      expect(summary[:downloads_period_human]).to eq(1)
      expect(summary[:downloads_period_bots]).to eq(2)
      expect(summary[:downloads_all_time]).to eq(3)
      expect(summary[:downloads_all_time_human]).to eq(1)
      expect(summary[:downloads_all_time_bots]).to eq(2)
    end
  end

  describe 'bot filtering' do
    let(:artist) { create(:artist) }
    let!(:release) { create(:release, artist:, title: 'Bot release') }

    it 'keeps release download totals split by human and bot' do
      create(:stat_event, :download, release:, artist:, created_at: 1.day.ago)
      create_list(:stat_event, 2, :download, :bot, release:, artist:, created_at: 1.day.ago)

      row = described_class.new(range: 'all').release_page.first

      expect(row.period_downloads).to eq(3)
      expect(row.period_downloads_human).to eq(1)
      expect(row.period_downloads_bots).to eq(2)
    end

    it 'reports bot downloads separately in geo rows' do
      attrs = { release:, artist:, country_code: 'RS', country_name: 'Serbia', created_at: 1.day.ago }
      create(:stat_event, :download, **attrs)
      create(:stat_event, :download, :bot, **attrs)

      row = described_class.new(range: 'all').geo_rows(limit: nil).find { |r| r.country_code == 'RS' }

      expect(row.downloads).to eq(2)
      expect(row.downloads_human).to eq(1)
      expect(row.downloads_bots).to eq(1)
    end
  end
end
