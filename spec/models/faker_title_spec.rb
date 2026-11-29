require 'rails_helper'

RSpec.describe FakerTitle do
  it 'builds a title from an adjective and a name' do
    title = described_class.new.title

    expect(title).to match(/\A[A-Z].+ [A-Z].+\z/)
  end

  it 'keeps working when the same adjective is drawn repeatedly' do
    allow(Faker::Adjective).to receive(:positive).and_return('Bright')

    3.times { expect(described_class.new.title).to start_with('Bright ') }
  end
end
